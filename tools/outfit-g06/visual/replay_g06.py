"""Replay frozen Garments2Look retrieval heads inside the protected G06 ranking pool."""
import argparse
from collections import Counter, defaultdict
import hashlib
import json
from pathlib import Path
import sys
import time

import torch
from torch.nn.functional import normalize

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT), str(ROOT / "synthesis"), str(ROOT / "metadata")]
from compare import changed, selection_stats
from learn import ARMS, Retrieval
from make_pools import read, records, sha, wardrobe_media, write_line
from prepare import ROLES, feature_tokens
from replay import context_features, garment_metadata
import review

# Distinct from the 12 cases in the prior G06 review. The wardrobe itself is a
# development benchmark and has already been used in several earlier rounds.
CASES = ("EP006", "EP008", "EP016", "EP025", "EP031", "EP040",
         "EP050", "EP064", "EP071", "EP079", "EP088", "EP105")
WEIGHT = .14
LABELS = ("Context", "G06", "Context+Visual", "G06+Metadata", "G06+Visual", "G06+Hybrid")


def assigned_role(item, role):
    if role == "accessory":
        slot = item.get("accessory_slot")
        return ROLES.index(slot if slot in ("bag", "belt", "scarf") else "accessory")
    return ROLES.index(role)


def pack(options, catalog, index, locks):
    width = max(len(row["placements"]) for row in options)
    items = torch.zeros((len(options), width), dtype=torch.long)
    positions = defaultdict(list)
    alternatives = defaultdict(set)
    for row, option in enumerate(options):
        for slot, (code, role) in enumerate(option["placements"]):
            piece = index[code]
            items[row, slot] = piece
            if code not in locks:
                kind = assigned_role(catalog[code], role)
                positions[kind].append((row, slot))
                alternatives[kind].add(piece)
    return items, positions, alternatives


def score_combinations(model, items, positions, alternatives, vectors, context):
    """Average each free item's centered rank among feasible same-role candidates."""
    unit = normalize(vectors, dim=-1)
    scores = torch.zeros(len(items))
    counts = torch.zeros(len(items))
    for role, locations in positions.items():
        pool = torch.tensor(sorted(alternatives[role]))
        if len(pool) < 2:
            continue
        owners, slots = torch.tensor(locations).T
        prefixes = items[owners]
        gold = prefixes[torch.arange(len(slots)), slots]
        present = prefixes.ne(0)
        present.scatter_(1, slots[:, None], False)
        query = model.retrieval_query(vectors[prefixes], present,
                                      torch.full((len(owners),), role), context.expand(len(owners), -1))
        logits = query @ unit[pool].T
        observed = ((prefixes.unsqueeze(-1) == pool) & present.unsqueeze(-1)).any(1)
        usable = ~observed & (gold[:, None] != pool)
        target = (query * unit[gold]).sum(-1, keepdim=True)
        other_count = usable.sum(-1)
        advantage = (((target > logits + 1e-6).float() - (target < logits - 1e-6).float()) * usable).sum(-1)
        advantage = .5 * advantage / other_count.clamp_min(1)
        scores.index_add_(0, owners, advantage)
        counts.index_add_(0, owners, other_count.gt(0).float())
    return scores / counts.clamp_min(1)


def top(options, scores):
    index = min(range(len(options)), key=lambda i: (-round(float(scores[i]), 8), options[i]["signature"]))
    return options[index] | {"ranking_score": float(scores[index])}


@torch.inference_mode()
def run(args):
    torch.set_num_threads(3)
    args.output.mkdir(mode=0o700, parents=True, exist_ok=False)
    media = wardrobe_media(args.wardrobe)
    catalog = read(args.run / "projection.json")["catalog"]
    context = {row["id"]: context_features(row) for row in read(args.run / "host_input.json")["scenarios"]}
    photos = torch.load(args.embeddings, weights_only=True, map_location="cpu")
    if len(photos["ids"]) != len(media) or set(photos["ids"]) != media.keys() or catalog.keys() != media.keys():
        raise ValueError("The frozen embedding cache must match the verified exam wardrobe.")
    if photos["encoder"] != "Marqo/marqo-fashionSigLIP":
        raise ValueError("Wrong embedding encoder")
    if photos["vectors"].shape != (len(media), 768) or not torch.isfinite(photos["vectors"]).all():
        raise ValueError("Invalid cached embeddings")
    ordered = photos["ids"]
    ids = {code: i for i, code in enumerate(ordered, 1)}
    photo_hashes = {row["id"]: row["sha256"] for row in media.values()}
    tokens = torch.tensor([feature_tokens(garment_metadata(catalog[code])) for code in ordered])
    tokens = torch.nn.functional.pad(tokens, (0, 0, 1, 0))
    visual = torch.nn.functional.pad(photos["vectors"], (0, 0, 1, 0))
    models, checkpoint_receipts = {}, {}
    for mode in ARMS:
        path = args.checkpoints / f"{mode}-{args.seed}.pt"
        state = torch.load(path, weights_only=True, map_location="cpu")
        if state["mode"] != mode or state["seed"] != args.seed:
            raise ValueError("The checkpoint is mislabeled.")
        model = Retrieval(mode).eval()
        model.load_state_dict(state["state"], strict=True)
        models[mode] = model, model.products(tokens, visual)
        checkpoint_receipts[mode] = {"sha256": sha(path), "seed": args.seed, "epoch": state["epoch"]}
    runs = []
    archetypes = Counter()
    timings = defaultdict(float)
    distractor = {}
    with (args.output / "selections.jsonl").open("x") as stream:
        for scene, transformer, old in zip(records(args.run / "pools.jsonl"), records(args.run / "transformer.jsonl"),
                                           records(args.reference), strict=True):
            sid = scene["scenario"]
            if not (sid == transformer["scenario"] == old["scenario"] and
                    scene["candidate_signature"] == transformer["candidate_signature"] == old["candidate_signature"]):
                raise ValueError("Candidate receipts do not match.")
            options = [row for row in scene["candidates"] if row["rankable"]]
            locks = set(scene["required"])
            base = torch.tensor([row["baseline"] for row in options], dtype=torch.float64)
            g06 = base + torch.tensor([row["delta"] for row in transformer["scores"]], dtype=torch.float64)
            items, positions, alternatives = pack(options, catalog, ids, locks)
            delta = {}
            for mode, (model, vectors) in models.items():
                started = time.monotonic()
                delta[mode] = WEIGHT * score_combinations(model, items, positions, alternatives, vectors, context[sid])
                timings[mode] += time.monotonic() - started
                if not torch.isfinite(delta[mode]).all() or delta[mode].abs().max() > WEIGHT / 2 + 1e-6:
                    raise ValueError("Invalid model contribution.")
            columns = (base, g06, base + delta["visual"], g06 + delta["metadata"],
                       g06 + delta["visual"], g06 + delta["hybrid"])
            chosen = {name: top(options, score) for name, score in zip(LABELS, columns, strict=True)}
            if any(chosen[key]["signature"] != old["selections"][key]["signature"] for key in ("Context", "G06")):
                raise ValueError("A baseline selection changed.")
            best = options[0]["protected"]
            if any(not locks <= set(row["items"]) or row["protected"] != best for row in chosen.values()):
                raise ValueError("A learned score violated a protected constraint.")
            archetypes["all"] += len(scene["candidates"])
            archetypes["rankable"] += len(options)
            runs.append((scene, chosen))
            if sid in CASES:
                distractor[sid] = len({review.signature(row) for row in chosen.values()})
            write_line(stream, {"scenario": sid, "theme": scene["theme"],
                                "candidate_signature": scene["candidate_signature"], "selections": chosen})
    report = {"scenarios": len(runs), "candidate_counts": dict(archetypes), "seed": args.seed, "weight": WEIGHT,
              "checkpoints": checkpoint_receipts, "embedding_sha256": sha(args.embeddings),
              "wardrobe_hash_inventory_sha256": hashlib.sha256(json.dumps(photo_hashes, sort_keys=True).encode()).hexdigest(),
              "blind_cases": list(CASES), "blind_alternatives": distractor,
              "ranking_seconds_total_cpu": dict(timings),
              "arms": {label: selection_stats(runs, label, "EW082") |
                         {"versus_G06": changed(runs, "G06", label),
                          "versus_Context": changed(runs, "Context", label)}
                       for label in LABELS}}
    (args.output / "summary.json").write_text(json.dumps(report, indent=2) + "\n")
    print("verified shared candidates", dict(archetypes), "scenarios", len(runs), flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--run", type=Path, required=True)
    parser.add_argument("--reference", type=Path, required=True)
    parser.add_argument("--wardrobe", type=Path, required=True)
    parser.add_argument("--embeddings", type=Path, required=True)
    parser.add_argument("--checkpoints", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--seed", type=int, default=23)
    parser.add_argument("--gallery", type=Path)
    args = parser.parse_args()
    run(args)
    if args.gallery:
        review.render(args.output / "selections.jsonl", args.wardrobe, args.gallery,
                      proxy_only=False, scenario_ids=CASES)


if __name__ == "__main__":
    main()
