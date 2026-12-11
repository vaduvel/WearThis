"""Measure multi-step beam completion on cold-catalog outfits using fixed roles."""
import argparse
from collections import Counter
import json
from pathlib import Path
import random

import torch
from torch.nn import functional as F

from model import MetadataStylist
from prepare import ROLES
from train import frequency_prior, load, merge, role_groups, score_frequency

ROLE_ORDER = {role: i for i, role in enumerate(
    ("top", "onePiece", "bottom", "footwear", "midLayer", "outerwear", "bag", "belt", "scarf", "accessory")
)}


def beam_search(known, missing_roles, candidates, score, width):
    beam = [tuple(known)]
    sums = torch.zeros(1)
    for role in missing_roles:
        prefix = torch.tensor(beam)
        pool = candidates[role]
        raw = score(prefix, pool, role)
        banned = prefix.unsqueeze(-1).eq(pool).any(1)
        available = raw.masked_fill(banned, -1e4)
        matrix = F.log_softmax(available, dim=-1).masked_fill(banned, -float("inf")) + sums[:, None]
        sorted_indices = matrix.flatten().argsort(descending=True, stable=True).tolist()
        seen = set()
        next_beam, values = [], []
        for index in sorted_indices:
            row, col = divmod(index, len(pool))
            if not torch.isfinite(matrix[row, col]):
                break
            route = beam[row] + (int(pool[col]),)
            signature = frozenset(route)
            if signature in seen:
                continue
            seen.add(signature)
            next_beam.append(route)
            values.append(matrix[row, col])
            if len(next_beam) == width:
                break
        if not values:
            return []
        beam = next_beam
        sums = torch.stack(values)
    return beam


def metrics(values):
    rows = len(values)
    return {"outfits": rows, "exact_at_1": sum(x["exact_at_1"] for x in values) / rows,
            "exact_in_beam": sum(x["exact_in_beam"] for x in values) / rows,
            "fraction_recovered_at_1": sum(x["fraction_recovered_at_1"] for x in values) / rows,
            "any_recovered_at_1": sum(x["any_recovered_at_1"] for x in values) / rows,
            "first_pick_unique_products": len({i for x in values for i in x["chosen"]})}


@torch.inference_mode()
def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--data", type=Path, required=True)
    parser.add_argument("--checkpoint", type=Path, required=True)
    parser.add_argument("--mixed", action="store_true")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    torch.set_num_threads(2)
    torch.use_deterministic_algorithms(True)
    train = load(args.data / "official.npz")
    if args.mixed:
        train = merge(train, load(args.data / "synthetic.npz"))
    test = load(args.data / "test.npz")
    catalog = load(args.data / "catalog.npz")
    tokens, roles = catalog["tokens"], catalog["roles"]
    checkpoint = torch.load(args.checkpoint, weights_only=True)
    model = MetadataStylist(width=checkpoint["width"]).eval()
    model.load_state_dict(checkpoint["state_dict"])
    projected = torch.cat([model.products(x) for x in tokens.split(2048)])
    normalized = F.normalize(projected, dim=-1)
    prior = frequency_prior(train, tokens)
    candidates = role_groups(test, roles)
    rng = random.Random(23)
    outcomes = {"model": [], "frequency": []}
    removed = Counter()
    for outfit, conditions in zip(test["outfits"], test["conditions"], strict=True):
        present = [i for i in outfit.tolist() if i]
        rng.shuffle(present)
        missing_count = min(3, len(present) - 1)
        missing, visible = present[:missing_count], present[missing_count:]
        order = sorted((int(roles[i]) for i in missing), key=lambda r: ROLE_ORDER[ROLES[r]])
        removed[missing_count] += 1
        gold, known = set(missing), set(visible)

        def score_model(prefix, pool, role):
            ctx = conditions.expand(len(prefix), -1)
            query = model.retrieval_query(projected[prefix], prefix.ne(0), torch.full((len(prefix),), role), ctx)
            return 14 * query @ normalized[pool].T

        def score_reference(prefix, pool, role):
            return score_frequency(tokens, pool, prefix, prefix.ne(0), conditions.expand(len(prefix), -1), prior)

        for name, score in (("model", score_model), ("frequency", score_reference)):
            beam = beam_search(visible, order, candidates, score, width=8)
            picks = set(beam[0]) - known if beam else set()
            outcomes[name].append({"exact_at_1": picks == gold,
                                   "exact_in_beam": any(set(row) - known == gold for row in beam),
                                   "fraction_recovered_at_1": len(gold & picks) / missing_count,
                                   "any_recovered_at_1": bool(gold & picks), "chosen": sorted(picks)})
    result = {"checkpoint": str(args.checkpoint), "beam": 8, "provided_missing_roles": True,
              "hidden_items_per_outfit": removed, "result": {k: metrics(v) for k, v in outcomes.items()}}
    args.output.write_text(json.dumps(result, indent=2) + "\n")
    print(json.dumps(result, indent=2), flush=True)


if __name__ == "__main__":
    main()
