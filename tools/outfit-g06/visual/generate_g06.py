"""Generate new complete candidates with frozen retrieval before the shared G06 evaluator."""
import argparse
from collections import Counter, defaultdict
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import time

import torch
from torch.nn.functional import normalize

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT), str(ROOT / "synthesis"), str(ROOT / "metadata")]
from compare import changed, selection_stats
from generator import Item, Search, normalized
from learn import Retrieval
from make_pools import read, records, sha, wardrobe_media, write_line
from prepare import ROLES, feature_tokens
from replay import context_features, garment_metadata, learning_role

ARMS = ("Context", "Visual", "Hybrid")
# Proposal-only amplitude, in the same units as Search.prior. It is fixed
# across modes, roles and scenarios, and never enters Search.evaluate.
PROPOSAL_WEIGHT = .10


class GuidedSearch(Search):
    def __init__(self, items, request, context, locks, previous, model, vectors, index):
        super().__init__(items, request, context, locks, previous)
        self.model = model
        self.vectors = vectors
        self.unit = normalize(vectors, dim=-1)
        self.index = index
        self.conditions_vector = context_features(request)
        self.guided_edges = 0

    @torch.inference_mode()
    def expansion_costs(self, candidates):
        costs = super().expansion_costs(candidates)
        if not candidates or len(candidates[0]) < 2:
            return costs
        groups = defaultdict(list)
        for i, row in enumerate(candidates):
            code, role = row[-1]
            prefix = tuple(self.index[p] for p, _ in row[:-1])
            kind = ROLES.index(learning_role(role, self.items[code].data))
            groups[prefix, kind].append((i, self.index[code]))
        comparable = [(prefix, role, choices) for (prefix, role), choices in groups.items() if len(choices) > 1]
        if not comparable:
            return costs
        prefix_vectors = self.vectors[torch.tensor([prefix for prefix, _, _ in comparable])]
        roles = torch.tensor([role for _, role, _ in comparable])
        query = self.model.retrieval_query(prefix_vectors, torch.ones(prefix_vectors.shape[:2], dtype=torch.bool),
                                           roles, self.conditions_vector.expand(len(roles), -1))
        logits = query @ self.unit.T
        for position, (_, _, choices) in enumerate(comparable):
            indices, ids = zip(*choices, strict=True)
            scores = logits[position, list(ids)]
            # Normalize within the actual admissible extensions of each prefix.
            centered = scores - scores.mean()
            signal = torch.tanh(centered / scores.std(unbiased=False).clamp_min(.035))
            for i, bias in zip(indices, signal.tolist(), strict=True):
                costs[i] -= PROPOSAL_WEIGHT * bias
            self.guided_edges += len(choices)
        return costs


def model_bank(projection, media, embeddings_path, checkpoints):
    cache = torch.load(embeddings_path, weights_only=True, map_location="cpu")
    codes, vector = cache["ids"], cache["vectors"]
    if len(codes) != len(media) or set(codes) != media.keys() or projection.keys() != media.keys():
        raise ValueError("The frozen embeddings must match the verified exam wardrobe.")
    if cache["encoder"] != "Marqo/marqo-fashionSigLIP" or vector.shape != (len(codes), 768) or not torch.isfinite(vector).all():
        raise ValueError("Unexpected Marqo embedding cache.")
    key = {code: i for i, code in enumerate(codes)}
    tokens = torch.tensor([feature_tokens(garment_metadata(projection[code])) for code in codes])
    models = {}
    for mode in ("Visual", "Hybrid"):
        path = checkpoints / f"{mode.lower()}-23.pt"
        saved = torch.load(path, weights_only=True, map_location="cpu")
        if saved["mode"] != mode.lower() or saved["seed"] != 23:
            raise ValueError("Mislabeled PR #12 checkpoint")
        model = Retrieval(saved["mode"]).eval()
        model.load_state_dict(saved["state"], strict=True)
        with torch.inference_mode():
            points = model.products(tokens, vector)
        models[mode] = (model, points, key, {"epoch": saved["epoch"], "seed": saved["seed"], "sha256": sha(path)})
    return models


def common_budget(search, candidates, budget):
    if len(candidates) <= budget:
        return candidates
    templates = defaultdict(list)
    for row in candidates:
        templates[tuple(role for _, role in row)].append(row)
    for structure, options in templates.items():
        options.sort(key=search.signature)
        # Spread any quota-induced removals across structures, then prefer the
        # shared contextual cost within a structure. Apply the same rule to all arms.
        options.sort(key=search.prior)
    balanced = []
    while len(balanced) < budget:
        for structure in sorted(templates):
            if templates[structure]:
                balanced.append(templates[structure].pop(0))
                if len(balanced) == budget:
                    break
    return sorted(balanced, key=search.signature)


def select_row(candidates):
    if not candidates:
        raise ValueError("A scenario has no valid complete outfits.")
    return min(candidates, key=lambda row: (row["protected"], -row["baseline"], row["signature"]))


def evaluate(search, candidates, native_rows):
    results, rejected = [], Counter()
    for choices, reply in zip(candidates, native_rows, strict=True):
        if isinstance(reply, str):
            rejected[reply] += 1
            continue
        row = search.evaluate(choices, reply)
        row["signature"] = [[role, list(key)] for role, key in search.signature(choices)]
        results.append(row)
    best = min(row["protected"] for row in results)
    for row in results:
        row["rankable"] = row["protected"] == best
    return results, dict(rejected)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--wardrobe", type=Path, required=True)
    parser.add_argument("--native", type=Path, required=True)
    parser.add_argument("--embeddings", type=Path, required=True)
    parser.add_argument("--checkpoints", type=Path, required=True)
    parser.add_argument("--reference", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--width", type=int, default=28)
    args = parser.parse_args()
    args.output.mkdir(mode=0o700, parents=True, exist_ok=False)
    torch.set_num_threads(3)
    study = read(args.wardrobe / "protocol/frozen_study.json")
    docs = {row["id"]: row for row in records(args.wardrobe / "protocol/scenarios.jsonl")}
    media = wardrobe_media(args.wardrobe)
    aliases = {row["garment"]["id"]: row["id"] for row in study["wardrobe"]}
    native_input = args.output / "host_input.json"
    native_input.write_text(json.dumps(study))
    refs = {scene["scenario"]: scene for scene in records(args.reference)}
    statistics = {key: Counter() for key in ARMS}
    selected = []
    started = time.monotonic()
    with (args.output / "candidates.private.jsonl").open("x") as stream, subprocess.Popen(
        [str(args.native), str(native_input)], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1
    ) as host:
        projection = json.loads(host.stdout.readline())
        bank = model_bank(projection["catalog"], media, args.embeddings, args.checkpoints)
        items = {alias: Item(alias, media[alias]["sha256"], row) for alias, row in projection["catalog"].items()}
        for number, request in enumerate(study["scenarios"], 1):
            sid = request["id"]
            locks = [aliases[i] for i in request["required"]]
            previous = [aliases[i] for i in request["previous"]]
            brief = normalized(docs[sid]["cerinta"])
            requires_mid = bool(request["layering"] and re.search(r"\bstrat\w*\s+(?:\w+\s+){0,2}sub\b", brief))
            shared = (items, request | {"requiresMidLayer": requires_mid}, projection["contexts"][sid], locks, previous)
            search = {"Context": Search(*shared)}
            search.update({arm: GuidedSearch(*shared, *bank[arm][:3]) for arm in ("Visual", "Hybrid")})
            generated = {key: tool.generate(width=args.width) for key, tool in search.items()}
            budget = min(len(rows) for rows, _ in generated.values())
            chosen, receipts = {}, {}
            base = {search["Context"].signature(row) for row in generated["Context"][0]}
            base_sets = {frozenset(code for code, _ in row) for row in generated["Context"][0]}
            for arm, (rows, trace) in generated.items():
                capped = common_budget(search[arm], rows, budget)
                write_line(host.stdin, {"scenario": sid, "candidates": capped})
                evaluated = json.loads(host.stdout.readline())
                if evaluated["scenario"] != sid:
                    raise ValueError("Native response did not match scenario.")
                valid, rejected = evaluate(search[arm], capped, evaluated["rows"])
                chosen[arm] = select_row(valid)
                if not set(locks) <= set(chosen[arm]["items"]):
                    raise ValueError("A locked article was lost.")
                new = [r for r in valid if frozenset(r["items"]) not in base_sets]
                stats = statistics[arm]
                stats.update({"generated": len(rows), "evaluated": len(capped), "native_valid": len(valid),
                              "protected": sum(r["rankable"] for r in valid), "new_item_sets": len(new),
                              "new_arrangements": sum(search[arm].signature(r["placements"]) not in base for r in valid),
                              "scenarios_with_new_item_sets": int(bool(new)),
                              "new_selected": int(frozenset(chosen[arm]["items"]) not in base_sets),
                              "expanded_edges": sum(trace["expanded"].values()),
                              "guided_edges": getattr(search[arm], "guided_edges", 0)})
                receipts[arm] = {"candidates": valid, "native_rejections": rejected, "trace": trace,
                                 "generated": len(rows), "evaluated": len(capped)}
            selected.append(({"scenario": sid, "theme": docs[sid]["tema"]}, chosen))
            contextual = receipts["Context"]["candidates"]
            reference = refs[sid]["candidates"]
            reference_signatures = {json.dumps(row["signature"], sort_keys=True) for row in reference}
            if not all(json.dumps(row["signature"], sort_keys=True) in reference_signatures for row in contextual):
                raise ValueError("The contextual search changed versus the frozen benchmark.")
            record = {"scenario": sid, "theme": docs[sid]["tema"], "required": locks, "budget": budget,
                      "arms": receipts, "selected": chosen}
            write_line(stream, record)
            if number % 12 == 0:
                print(number, sid, budget, round(time.monotonic() - started, 1), flush=True)
        host.stdin.close()
        if host.wait():
            raise ValueError("Native evaluator failed.")
    summary = {"scenarios": len(selected), "width_per_role": args.width, "proposal_weight": PROPOSAL_WEIGHT,
               "embeddings_sha256": sha(args.embeddings), "native_sha256": sha(args.native),
               "checkpoints": {arm: model[3] for arm, model in bank.items()},
               "arms": {arm: dict(statistics[arm]) | selection_stats(selected, arm, "EW082") |
                        {"versus_context": changed(selected, "Context", arm)} for arm in ARMS},
               "seconds": time.monotonic() - started}
    (args.output / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")


if __name__ == "__main__":
    main()
