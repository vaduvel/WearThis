"""Train frozen metadata-only pilot arms and compare on identical candidate pools."""
import argparse
from collections import defaultdict
import hashlib
import json
import math
from pathlib import Path
import time

import numpy as np
import torch
from torch.nn import functional as F

from model import MetadataStylist
from prepare import OCCASIONS, ROLES, SEASONS, STYLES, TECHNIQUES, VOCABULARY


def load(path):
    with np.load(path) as arrays:
        return {key: torch.from_numpy(arrays[key]).long() if key != "conditions" else torch.from_numpy(arrays[key])
                for key in arrays.files}


def merge(a, b):
    offset = len(a["outfits"])
    shift = torch.tensor([offset, 0, 0])
    return {k: torch.cat((a[k], b[k] + shift if k in {"layers", "styles"} else b[k]))
            for k in a}


def members(data):
    ids = torch.unique(data["outfits"])
    return ids[ids.ne(0)]


def role_groups(data, roles):
    ids = members(data)
    return {i: ids[roles[ids] == i] for i in range(len(ROLES))}


def task_rows(outfits, progressive=False, seed=23):
    locations = outfits.ne(0).nonzero()
    indexes, positions = locations.unbind(-1)
    ids = outfits[indexes, positions]
    visible = outfits[indexes].ne(0)
    visible.scatter_(1, positions[:, None], False)
    if progressive:
        rng = torch.Generator().manual_seed(seed)
        # Uniform prefixes of at least one piece, leaving one or more slots unfilled.
        sizes = (torch.rand(len(indexes), generator=rng) * (visible.sum(-1) - 1)).long() + 1
        order = torch.rand(visible.shape, generator=rng).masked_fill(~visible, 2).argsort(-1).argsort(-1)
        visible = visible & (order < sizes[:, None])
    return indexes, ids, visible


def sample_catalog(groups, positives, contents, roles, rng, count=12):
    result = torch.empty((len(positives), count), dtype=torch.long)
    kinds = roles[positives]
    for kind in kinds.unique().tolist():
        mask = kinds == kind
        pool = groups[kind]
        candidates = pool[torch.randint(len(pool), (int(mask.sum()), count), generator=rng)]
        result[mask] = candidates
    # Mask other observed pieces of the same outfit. Sampled distractors express
    # the retrieval objective. They do not label a competing outfit as inferior.
    keep = ~result.unsqueeze(-1).eq(contents.unsqueeze(1)).any(-1)
    return result, keep


def batch_training(model, data, tokens, roles, epochs, batch_size, examples_per_epoch, seed, validation, levels, output):
    rng = torch.Generator().manual_seed(seed)
    groups = role_groups(data, roles)
    optimizer = torch.optim.AdamW(model.parameters(), lr=.002, weight_decay=.003)
    best = -1.0
    history = []
    for epoch in range(1, epochs + 1):
        model.train()
        complete = task_rows(data["outfits"])
        progressive = task_rows(data["outfits"], True, seed + epoch)
        totals = defaultdict(float)
        batches = 0
        order = torch.randperm(len(complete[0]), generator=rng)[:examples_per_epoch]
        started = time.monotonic()
        for low in range(0, len(order), batch_size):
            take = order[low:low + batch_size]
            examples = progressive if batches % 2 else complete
            index, positive, mask = (x[take] for x in examples)
            packed = data["outfits"][index]
            conditions = data["conditions"][index]
            distractors, keep = sample_catalog(groups, positive, packed, roles, rng)
            candidate = torch.cat((positive[:, None], distractors), dim=1)
            embedding = model.products(tokens[packed])
            query = model.retrieval_query(embedding, mask, roles[positive], conditions)
            scores = torch.einsum("bd,bnd->bn", query, F.normalize(model.products(tokens[candidate]), dim=-1)) * 14
            scores[:, 1:] = scores[:, 1:].masked_fill(~keep, -1e4)
            loss_rank = F.cross_entropy(scores, torch.zeros(len(index), dtype=torch.long))

            layer = data["layers"][torch.randint(len(data["layers"]), (96,), generator=rng)]
            first, second = model.products(tokens[layer[:, 1:]]).unbind(1)
            layer_score = model.compare_layers(first, second)
            loss_layer = F.softplus(-layer_score).mean()

            style = data["styles"][torch.randint(len(data["styles"]), (96,), generator=rng)]
            style_index, style_item, style_label = style.unbind(1)
            original = data["outfits"][style_index]
            pooled = model.aggregate(model.products(tokens[original]), original.ne(0))
            styling = model.wearing(torch.cat((model.products(tokens[style_item]), pooled,
                                               data["conditions"][style_index]), dim=-1))
            loss_style = F.cross_entropy(styling, style_label)

            guessed = model.context(model.aggregate(embedding, packed.ne(0)))
            observed = torch.ones_like(conditions)
            observed[:, :len(SEASONS)] = conditions[:, :len(SEASONS)].any(-1, keepdim=True)
            loss_context = (F.binary_cross_entropy_with_logits(guessed, conditions, reduction="none")
                            * observed).sum() / observed.sum()
            loss = loss_rank + .26 * loss_layer + .22 * loss_style + .16 * loss_context

            optimizer.zero_grad(set_to_none=True)
            loss.backward()
            torch.nn.utils.clip_grad_norm_(model.parameters(), 3.)
            optimizer.step()
            for label, value in (("loss", loss), ("retrieval", loss_rank), ("layering", loss_layer),
                                 ("styling", loss_style), ("context", loss_context)):
                totals[label] += value.item()
            batches += 1
        val = assess(model, validation, data, tokens, roles, levels, 23)
        target = .5 * (val["completion"]["recall_at_10"] + val["progressive"]["recall_at_10"])
        history.append({"epoch": epoch, "train_loss": {k: v / batches for k, v in totals.items()},
                        "validation": val, "seconds": time.monotonic() - started, "selection_objective": target,
                        "updates": batches})
        if target > best:
            best = target
            torch.save({"epoch": epoch, "width": 48, "state_dict": model.state_dict()}, output)
        print(f"epoch={epoch} train_loss={totals['loss']/batches:.4f} validation_rank_loss="
              f"{val['completion']['loss']:.4f} completion_R10={val['completion']['recall_at_10']:.4f} "
              f"progressive_R10={val['progressive']['recall_at_10']:.4f} "
              f"layer={val['layering']['accuracy']:.4f} style={val['styling']['accuracy']:.4f}",
              flush=True)
    return history


def rank_metrics(ranks, losses):
    ranks = torch.cat(ranks).float()
    return {"n": len(ranks), "recall_at_1": ranks.le(1).float().mean().item(),
            "recall_at_5": ranks.le(5).float().mean().item(),
            "recall_at_10": ranks.le(10).float().mean().item(),
            "mrr": ranks.reciprocal().mean().item(), "loss": torch.cat(losses).mean().item()}


def frequency_prior(data, tokens):
    outfits, context = data["outfits"], data["conditions"]
    valid = outfits.ne(0)
    context = context[:, None, :].expand(-1, outfits.shape[1], -1)[valid]
    descriptors = tokens[outfits[valid], 1:3]
    counts = []
    for values in descriptors.T:
        count = torch.zeros((VOCABULARY, context.shape[-1]))
        count.index_add_(0, values, context)
        global_freq = values.bincount(minlength=len(count)).float()
        denominator = count.sum(0, keepdim=True)
        expected = global_freq[:, None] / max(1., global_freq.sum().item())
        ratio = (count + 80 * expected + 1e-6) / (denominator + 80)
        lift = (ratio.log() - (expected + 1e-7).log()).clamp(-3, 5)
        counts.append((global_freq.log1p(), lift))
    return counts


def score_frequency(tokens, candidates, prefix, visible, context, prior):
    descriptors = tokens[candidates, 1:3]
    weights = context / context.sum(-1, keepdim=True).clamp_min(1)
    result = torch.zeros((len(prefix), len(candidates)))
    for attr, weight, (counts, lift) in zip(descriptors.T, (.45, 1.), prior, strict=True):
        result += weight * (counts[attr] + weights @ lift[attr].T)
    visible_colors = tokens[prefix, 1]
    repetition = ((visible_colors.unsqueeze(-1) == descriptors[:, 0]) & visible[:, :, None]).any(1)
    return result + .30 * repetition


def evaluate_retrieval(data, projections, model, roles, seed, tokens, prior=None, progressive=False, context=True):
    ids, targets, masks = task_rows(data["outfits"], progressive, seed)
    attributes = data["conditions"]
    candidate_groups = role_groups(data, roles)
    ranks, losses, random_ranks, prior_ranks = [], [], [], []
    accessory_ranks, accessory_random, accessory_loss = [], [], []
    rng = torch.Generator().manual_seed(seed + 11)
    for role, candidates in candidate_groups.items():
        rows = (roles[targets] == role).nonzero().flatten()
        for indexes in rows.split(128):
            if not len(indexes):
                continue
            row = ids[indexes]
            full = data["outfits"][row]
            current = attributes[row]
            if not context:
                current = torch.zeros_like(current)
            query = model.retrieval_query(projections[full], masks[indexes], roles[targets[indexes]], current)
            scores = 14 * query @ F.normalize(projections[candidates], dim=-1).T
            gold = targets[indexes, None] == candidates
            observed = (full.unsqueeze(-1) == candidates).any(1)
            excluded = observed & ~gold
            scores = scores.masked_fill(excluded, -1e4)
            preds = scores[gold]
            rank = 1 + (scores > preds[:, None] + 1e-6).sum(-1) + .5 * (
                (scores - preds[:, None]).abs().lt(1e-6) & ~gold).sum(-1)
            loss = torch.logsumexp(scores, dim=-1) - preds
            distances = torch.rand(scores.shape, generator=rng).masked_fill(excluded, -1.)
            baseline = 1 + (distances > distances[gold][:, None]).sum(-1)
            if prior is not None:
                style_score = score_frequency(tokens, candidates, full, masks[indexes], current, prior)
                style_score = style_score.masked_fill(excluded, -1e4)
                choice = style_score[gold][:, None]
                prior_ranks.append(1 + (style_score > choice + 1e-6).sum(-1)
                                   + .5 * ((style_score - choice).abs().lt(1e-6) & ~gold).sum(-1))
            ranks.append(rank)
            losses.append(loss)
            random_ranks.append(baseline)
            if role in [ROLES.index(value) for value in ("bag", "belt", "scarf", "accessory")]:
                accessory_ranks.append(rank)
                accessory_loss.append(loss)
                accessory_random.append(baseline)
    result = rank_metrics(ranks, losses)
    result["random_reference"] = rank_metrics(random_ranks, [torch.zeros_like(x, dtype=torch.float32) for x in random_ranks])
    result["random_reference"].pop("loss")
    if prior_ranks:
        result["metadata_frequency_reference"] = rank_metrics(prior_ranks, [torch.zeros_like(x) for x in prior_ranks])
        result["metadata_frequency_reference"].pop("loss")
    if accessory_ranks:
        result["accessories"] = rank_metrics(accessory_ranks, accessory_loss)
        result["accessories"]["random_recall_at_10"] = torch.cat(accessory_random).le(10).float().mean().item()
    return result


@torch.inference_mode()
def assess(model, data, train, tokens, roles, levels, seed, check_context=False):
    model.eval()
    projections = torch.cat([model.products(x) for x in tokens.split(2048)])
    prior = frequency_prior(train, tokens) if check_context else None
    result = {"completion": evaluate_retrieval(data, projections, model, roles, seed, tokens, prior),
              "progressive": evaluate_retrieval(data, projections, model, roles, seed, tokens, prior, progressive=True)}
    if check_context:
        result["completion_without_context"] = evaluate_retrieval(data, projections, model, roles, seed, tokens, context=False)
    layer = data["layers"]
    a, b = layer[:, 1], layer[:, 2]
    score = model.compare_layers(projections[a], projections[b])
    category = levels[b] - levels[a]
    layer_hit = score.gt(0).float() + .5 * score.eq(0)
    tie = category.eq(0)
    result["layering"] = {"n": len(layer), "accuracy": layer_hit.mean().item(),
                          "loss": F.softplus(-score).mean().item(),
                          "role_heuristic": (category.gt(0).float() + .5 * tie).mean().item(),
                          "ambiguous_baseline_n": int(tie.sum()),
                          "ambiguous_baseline_model_accuracy": layer_hit[tie].mean().item() if tie.any() else None}
    outfits, garments, labels = data["styles"].unbind(1)
    whole = data["outfits"][outfits]
    embeddings = model.aggregate(projections[whole], whole.ne(0))
    predicted = model.wearing(torch.cat((projections[garments], embeddings, data["conditions"][outfits]), dim=-1))
    top = predicted.argmax(-1)
    mode = train["styles"][:, 2].bincount(minlength=len(TECHNIQUES)).argmax()
    role_actions = torch.zeros(len(ROLES), len(TECHNIQUES), dtype=torch.long)
    role_actions.index_put_((roles[train["styles"][:, 1]], train["styles"][:, 2]),
                            torch.ones(len(train["styles"]), dtype=torch.long), accumulate=True)
    by_role = role_actions.argmax(-1)[roles[garments]]
    result["styling"] = {"n": len(labels), "accuracy": top.eq(labels).float().mean().item(),
                         "loss": F.cross_entropy(predicted, labels).item(), "majority": labels.eq(mode).float().mean().item(),
                         "majority_by_role": labels.eq(by_role).float().mean().item(),
                         "per_action": {label: {"n": int(labels.eq(i).sum()),
                            "accuracy": top[labels.eq(i)].eq(i).float().mean().item() if labels.eq(i).any() else None}
                            for i, label in enumerate(TECHNIQUES)}}
    known = data["outfits"]
    actual = data["conditions"].bool()
    context = model.context(model.aggregate(projections[known], known.ne(0)))
    result["context"] = {}
    start = 0
    for name, labels in (("season", SEASONS), ("style", STYLES), ("occasion", OCCASIONS)):
        end = start + len(labels)
        observed = actual[:, start:end]
        good = observed.any(-1)
        chosen = context[:, start:end].argmax(-1)
        majority = train["conditions"][:, start:end].sum(0).argmax().item()
        result["context"][name] = {
            "n": int(good.sum()), "hit_at_1": observed[good, chosen[good]].float().mean().item(),
            "majority": observed[good, majority].float().mean().item(), "majority_label": labels[majority],
        }
        start = end
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--data", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--arm", choices=("official", "mixed"), required=True)
    parser.add_argument("--epochs", type=int, default=5)
    parser.add_argument("--batch", type=int, default=384)
    parser.add_argument("--seed", type=int, default=23)
    parser.add_argument("--threads", type=int, default=3)
    parser.add_argument("--all-per-epoch", action="store_true", help="Use every example, with unequal budget for mixed")
    args = parser.parse_args()
    args.output.mkdir(mode=0o700, parents=True, exist_ok=True)
    torch.manual_seed(args.seed)
    torch.set_num_threads(args.threads)
    torch.use_deterministic_algorithms(True)
    train = load(args.data / "official.npz")
    official_targets = int(train["outfits"].ne(0).sum())
    if args.arm == "mixed":
        train = merge(train, load(args.data / "synthetic.npz"))
    validation, test = (load(args.data / (key + ".npz")) for key in ("validation", "test"))
    catalog = load(args.data / "catalog.npz")
    tokens, roles, levels = (catalog[key] for key in ("tokens", "roles", "levels"))
    model = MetadataStylist()
    checkpoint = args.output / "model.pt"
    if checkpoint.exists():
        raise FileExistsError(f"Choose a fresh run directory: {args.output}")
    t = time.monotonic()
    budget = int(train["outfits"].ne(0).sum()) if args.all_per_epoch else official_targets
    history = batch_training(model, train, tokens, roles, args.epochs, args.batch, budget, args.seed,
                             validation, levels, checkpoint)
    assert all(row["updates"] == math.ceil(budget / args.batch) for row in history)
    saved = torch.load(checkpoint, weights_only=True)
    model.load_state_dict(saved["state_dict"])
    result = {"arm": args.arm, "seed": args.seed, "epochs": args.epochs, "batch": args.batch,
              "best_epoch": saved["epoch"], "train_outfits": len(train["outfits"]), "examples_per_epoch": budget,
              "updates": sum(row["updates"] for row in history),
              "train_items": len(members(train)), "checkpoint_bytes": checkpoint.stat().st_size,
              "checkpoint_sha256": hashlib.sha256(checkpoint.read_bytes()).hexdigest(),
              "history": history, "test": assess(model, test, train, tokens, roles, levels, 23, check_context=True),
              "seconds": time.monotonic() - t}
    (args.output / "metrics.json").write_text(json.dumps(result, indent=2, allow_nan=False) + "\n")
    print("best", saved["epoch"], "test", json.dumps(result["test"], ensure_ascii=False), flush=True)


if __name__ == "__main__":
    main()
