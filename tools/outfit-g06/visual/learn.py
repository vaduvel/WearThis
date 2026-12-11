"""Train three comparable cold-catalog retrieval models on one visual-audited cohort."""
import argparse
from collections import defaultdict
import hashlib
import json
from pathlib import Path
import random
import sys

import numpy as np
import torch
from torch import nn
from torch.nn import functional as F

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "metadata"))
from model import CONTEXT_WIDTH
from prepare import ROLES, VOCABULARY
from rollout import ROLE_ORDER, beam_search
from train import load, rank_metrics, role_groups, sample_catalog, task_rows

ARMS = ("metadata", "visual", "hybrid")
WIDTH = 64
TEMPERATURE = 14


class Retrieval(nn.Module):
    def __init__(self, mode):
        super().__init__()
        self.mode = mode
        if mode in ("metadata", "hybrid"):
            self.words = nn.Embedding(VOCABULARY, 24, padding_idx=0)
            self.metadata = projection(24, WIDTH)
        if mode in ("visual", "hybrid"):
            self.visual = projection(768, WIDTH)
        self.roles = nn.Embedding(len(ROLES), 12)
        self.query = projection(WIDTH + 12 + CONTEXT_WIDTH, WIDTH)

    def products(self, tokens, visual):
        if self.mode == "visual":
            return self.visual(visual)
        words = self.words(tokens)
        meta = self.metadata(words.sum(-2) / tokens.ne(0).sum(-1, keepdim=True).clamp_min(1))
        if self.mode == "metadata":
            return meta
        return (meta + self.visual(visual)) * .5

    def retrieval_query(self, packed, visible, role, context):
        pooled = (packed * visible[..., None]).sum(1) / visible.sum(1, keepdim=True).clamp_min(1)
        return F.normalize(self.query(torch.cat((pooled, self.roles(role), context), dim=-1)), dim=-1)


def projection(input_width, width):
    return nn.Sequential(nn.Linear(input_width, width), nn.LayerNorm(width), nn.GELU(), nn.Linear(width, width))


def encode(model, catalog, ids):
    return model.products(catalog["tokens"][ids], catalog["visual"][ids].float())


@torch.inference_mode()
def project_catalog(model, catalog):
    return torch.cat([encode(model, catalog, ids) for ids in torch.arange(len(catalog["roles"])).split(1024)])


@torch.inference_mode()
def evaluate(model, data, catalog, seed, progressive):
    items = project_catalog(model, catalog)
    indexes, target, visible = task_rows(data["outfits"], progressive, seed)
    roles, groups = catalog["roles"], catalog["groups"]
    ranks, losses = [], []
    for rid, candidates in role_groups(data, roles).items():
        tasks = (roles[target] == rid).nonzero().flatten()
        for subset in tasks.split(192):
            if not len(subset):
                continue
            rows = indexes[subset]
            outfits, gold = data["outfits"][rows], target[subset]
            query = model.retrieval_query(items[outfits], visible[subset], roles[gold], data["conditions"][rows])
            scores = TEMPERATURE * query @ F.normalize(items[candidates], dim=-1).T
            gold_location = gold[:, None].eq(candidates)
            known_groups = groups[outfits][:, :, None].eq(groups[candidates]).any(1)
            scores.masked_fill_(known_groups & ~gold_location, -1e4)
            match = scores[gold_location]
            ranks.append(1 + (scores > match[:, None] + 1e-6).sum(-1)
                         + .5 * (((scores - match[:, None]).abs() <= 1e-6) & ~gold_location).sum(-1))
            losses.append(torch.logsumexp(scores, dim=-1) - match)
    return rank_metrics(ranks, losses)


def fit(mode, seeds, train, validation, catalog, epochs, output):
    roles, groups = catalog["roles"], catalog["groups"]
    candidates = role_groups(train, roles)
    receipts = []
    for seed in seeds:
        torch.manual_seed(seed)
        rng = torch.Generator().manual_seed(seed)
        model = Retrieval(mode)
        optimizer = torch.optim.AdamW(model.parameters(), lr=.0015, weight_decay=.003)
        history, best = [], -1.
        checkpoint = output / f"{mode}-{seed}.pt"
        for epoch in range(1, epochs + 1):
            model.train()
            full = task_rows(train["outfits"])
            progressive = task_rows(train["outfits"], progressive=True, seed=seed + epoch)
            order = torch.randperm(len(full[0]), generator=rng)
            average = 0.
            for batch_no, batch in enumerate(order.split(256)):
                rows, target, visible = ((full, progressive)[batch_no % 2][i][batch] for i in range(3))
                outfits = train["outfits"][rows]
                negative, mask = sample_catalog(candidates, target, outfits, roles, rng, count=24)
                mask &= ~groups[negative][:, :, None].eq(groups[outfits][:, None, :]).any(-1)
                picks = torch.cat((target[:, None], negative), dim=1)
                inputs = torch.cat((outfits, picks), dim=1)
                unique, inverse = torch.unique(inputs, return_inverse=True)
                encoded = encode(model, catalog, unique)[inverse]
                prefix, choice = encoded.split((outfits.shape[1], picks.shape[1]), dim=1)
                query = model.retrieval_query(prefix, visible, roles[target], train["conditions"][rows])
                scores = TEMPERATURE * torch.einsum("bd,bnd->bn", query, F.normalize(choice, dim=-1))
                scores[:, 1:] = scores[:, 1:].masked_fill(~mask, -1e4)
                loss = F.cross_entropy(scores, torch.zeros(len(rows), dtype=torch.long))
                optimizer.zero_grad(set_to_none=True)
                loss.backward()
                optimizer.step()
                average += loss.item() * len(rows)
            model.eval()
            val = {name: evaluate(model, validation, catalog, 23, prefix)
                   for name, prefix in (("completion", False), ("progressive", True))}
            objective = sum(v["recall_at_10"] for v in val.values()) / 2
            row = {"epoch": epoch, "train_sampled_loss": average / len(order), "validation": val, "objective": objective}
            history.append(row)
            if objective > best:
                best = objective
                torch.save({"mode": mode, "seed": seed, "epoch": epoch, "state": model.state_dict()}, checkpoint)
            print(mode, seed, epoch, round(row["train_sampled_loss"], 4), round(objective, 4), flush=True)
        receipts.append({"mode": mode, "seed": seed, "history": history,
                         "parameters": sum(p.numel() for p in model.parameters()), "checkpoint_bytes": checkpoint.stat().st_size})
    return receipts


@torch.inference_mode()
def rollout(model, data, catalog):
    projections = project_catalog(model, catalog)
    normalized = F.normalize(projections, dim=-1)
    roles, groups = catalog["roles"], catalog["groups"]
    # One representative per photograph group in each requested role.
    candidates = {}
    for kind, choices in role_groups(data, roles).items():
        seen = set()
        picked = []
        for i in choices.tolist():
            group = int(groups[i])
            if group not in seen:
                picked.append(i)
                seen.add(group)
        candidates[kind] = torch.tensor(picked, dtype=torch.long)
    rng = random.Random(23)
    outcomes = defaultdict(float)
    for row, conditions in zip(data["outfits"], data["conditions"], strict=True):
        present = row[row.ne(0)].tolist()
        rng.shuffle(present)
        missing = min(3, len(present) - 1)
        observed = present[missing:]
        observed_groups = {int(groups[i]) for i in observed}
        targets = {int(groups[i]) for i in present[:missing]}
        missing_roles = sorted([int(roles[i]) for i in present[:missing]], key=lambda r: ROLE_ORDER[ROLES[r]])
        pools = {r: torch.tensor([i for i in candidates[r].tolist() if int(groups[i]) not in observed_groups])
                 for r in set(missing_roles)}

        def score(prefix, pool, kind):
            query = model.retrieval_query(projections[prefix], prefix.ne(0), torch.full((len(prefix),), kind),
                                          conditions.expand(len(prefix), -1))
            return TEMPERATURE * query @ normalized[pool].T

        beam = beam_search(observed, missing_roles, pools, score, width=8)
        retrieved = [set(groups[list(option[len(observed):])].tolist()) for option in beam]
        first = retrieved[0] if retrieved else set()
        outcomes["n"] += 1
        outcomes["any_at_1"] += int(bool(first & targets))
        outcomes["fraction_recovered_at_1"] += len(first & targets) / missing
        outcomes["exact_at_1"] += int(first == targets)
        outcomes["exact_in_beam"] += int(targets in retrieved)
    n = int(outcomes.pop("n"))
    return {"n": n, **{k: v / n for k, v in outcomes.items()}}


def read_catalog(path):
    with np.load(path) as arrays:
        return {key: torch.from_numpy(value).float() if key == "visual" else torch.from_numpy(value).long()
                for key, value in arrays.items()}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--data", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--epochs", type=int, default=6)
    parser.add_argument("--seeds", default="23,71")
    args = parser.parse_args()
    args.output.mkdir(mode=0o700, parents=True, exist_ok=False)
    torch.set_num_threads(4)
    torch.use_deterministic_algorithms(True)
    manifest = json.loads((args.data / "manifest.json").read_text())
    if manifest["checked_cross_split_visual_overlap"] != 0:
        raise ValueError("Visual split audit required")
    train, validation = (load(args.data / f"{name}.npz") for name in ("train", "validation"))
    catalog = read_catalog(args.data / "catalog.npz")
    seeds = [int(s) for s in args.seeds.split(",")]
    trials = []
    for arm in ARMS:
        trials.extend(fit(arm, seeds, train, validation, catalog, args.epochs, args.output))
        (args.output / "validation.json").write_text(json.dumps(trials, indent=2) + "\n")

    test = load(args.data / "test.npz")
    for trial in trials:
        path = args.output / f"{trial['mode']}-{trial['seed']}.pt"
        saved = torch.load(path, weights_only=True, map_location="cpu")
        model = Retrieval(saved["mode"]).eval()
        model.load_state_dict(saved["state"])
        trial["selected_epoch"] = saved["epoch"]
        trial["test"] = {name: evaluate(model, test, catalog, 23, prefix)
                         for name, prefix in (("completion", False), ("progressive", True))}
        trial["rollout"] = rollout(model, test, catalog)
        print(trial["mode"], trial["seed"], trial["test"]["completion"]["recall_at_10"], trial["rollout"], flush=True)
    fingerprints = {p.stem: hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(args.data.glob("*.npz"))}
    (args.output / "metrics.json").write_text(json.dumps({"protocol": {"epochs": args.epochs, "seeds": seeds,
                                                                        "split_checksums": fingerprints},
                                                          "trials": trials}, indent=2) + "\n")


if __name__ == "__main__":
    main()
