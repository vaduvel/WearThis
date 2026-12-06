#!/usr/bin/env python3
"""Aggregate blind outfit reviews and held-out comparisons without private photo data."""

import argparse
from collections import defaultdict
import csv
import json
from math import sqrt
from pathlib import Path
from statistics import median, mean

VARIANTS = {"rules", "random_eligible", "color_formality"}


def flag(string):
    if string not in ("0", "1"):
        raise ValueError(f"Expected a binary value, got {string!r}")
    return int(string)


def reviews(path):
    cases = defaultdict(lambda: defaultdict(list))
    with path.open(newline="") as handle:
        for row in csv.DictReader(handle):
            variant = row["variant"]
            if variant not in VARIANTS:
                raise ValueError(f"Unknown strategy {variant!r}")
            key = row["wardrobe"], row["case"], row["occasion"], row["reviewer"]
            outfit = (int(row["rank"]), flag(row["accepted"]), int(row["hard_violations"]),
                      int(row["usefulness"]), float(row["latency_ms"]), row["core_key"])
            cases[key][variant].append(outfit)

    observations = defaultdict(list)
    paired_cases = set()
    wardrobes = set()
    context_set = set()
    for (wardrobe, case, occasion, _reviewer), variants in cases.items():
        if set(variants) != VARIANTS:
            continue
        top = {strategy: sorted(rows)[:3] for strategy, rows in variants.items()}
        if any([row[0] for row in rows] != [1, 2, 3] for rows in top.values()):
            raise ValueError("Each paired case must have exactly ranks 1 to 3 at the top")
        paired_cases.add((wardrobe, case, occasion))
        wardrobes.add(wardrobe)
        context_set.add(occasion)
        for strategy, rows in top.items():
            observations[strategy].append({
                "accepted": any(row[1] for row in rows),
                "violations": sum(row[2] for row in rows),
                "usefulness": mean(row[3] for row in rows),
                "latency": median(row[4] for row in rows),
                "core_variety": len({row[5] for row in rows}),
            })
    if not paired_cases:
        raise ValueError("No paired case has ratings for all three variants")
    summary = {}
    for strategy, rows in observations.items():
        summary[strategy] = {
            "top3_acceptance": mean(row["accepted"] for row in rows),
            "hard_violations": sum(row["violations"] for row in rows),
            "mean_usefulness": mean(row["usefulness"] for row in rows),
            "median_latency_ms": median(row["latency"] for row in rows),
            "mean_distinct_core_sets": mean(row["core_variety"] for row in rows),
        }
    count = len(next(iter(observations.values())))
    return {
        "wardrobes": len(wardrobes),
        "paired_cases": len(paired_cases),
        "reviewer_cases": count,
        "reviewed_outfits": count * 3 * len(VARIANTS),
        "occasions": len(context_set),
        "variants": summary,
        "rules_minus_random_eligible_pp": 100 * (summary["rules"]["top3_acceptance"] - summary["random_eligible"]["top3_acceptance"]),
        "rules_minus_color_formality_pp": 100 * (summary["rules"]["top3_acceptance"] - summary["color_formality"]["top3_acceptance"]),
    }


def held_out(path):
    with path.open(newline="") as handle:
        rows = list(csv.DictReader(handle))
    if not rows:
        raise ValueError("No held-out comparisons")
    metrics = {}
    for strategy in ("quality_only", "personalized"):
        correct = [flag(row[strategy + "_correct"]) for row in rows]
        p = mean(correct)
        n = len(correct)
        z = 1.96
        midpoint = (p + z * z / (2 * n)) / (1 + z * z / n)
        half = z * sqrt(p * (1 - p) / n + z * z / (4 * n * n)) / (1 + z * z / n)
        metrics[strategy] = {"pairwise_accuracy": p, "wilson_95": [max(0, midpoint - half), min(1, midpoint + half)]}
    return {"pairs": len(rows), "metrics": metrics}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reviews", type=Path)
    parser.add_argument("--held-out", type=Path)
    args = parser.parse_args()
    results = reviews(args.reviews)
    if args.held_out:
        results["held_out"] = held_out(args.held_out)
    print(json.dumps(results, indent=2))


if __name__ == "__main__":
    main()
