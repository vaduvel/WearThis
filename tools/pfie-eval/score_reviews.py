#!/usr/bin/env python3
"""Aggregate blind outfit reviews and held-out comparisons without private photo data."""

import argparse
from collections import defaultdict
import csv
import json
from math import sqrt
from pathlib import Path
from statistics import median, mean

LEGACY_VARIANTS = {"rules", "random_eligible", "color_formality"}
VARIANTS = {"pfie_v1", "pfie_v1_1", "random_eligible", "color_formality"}
DIMENSIONS = ("usefulness", "context_fit", "color", "style")


def flag(string):
    if string not in ("0", "1"):
        raise ValueError(f"Expected a binary value, got {string!r}")
    return int(string)


def rating(value):
    number = int(value)
    if not 1 <= number <= 5:
        raise ValueError("Ratings must be between 1 and 5")
    return number


def paired_results(reviews, variants):
    cases = defaultdict(lambda: defaultdict(list))
    for row in reviews:
        if row["variant"] not in variants:
            raise ValueError(f"Unknown strategy {row['variant']!r}")
        key = row["wardrobe"], row["case"], row["occasion"], row["reviewer"]
        cases[key][row["variant"]].append(row)

    observations = defaultdict(list)
    paired_cases = set()
    wardrobes = set()
    context_set = set()
    reviewed = set()
    for (wardrobe, case, occasion, reviewer), arms in cases.items():
        if set(arms) != variants:
            continue
        top = {strategy: sorted(rows, key=lambda row: int(row["rank"])) for strategy, rows in arms.items()}
        if any([int(row["rank"]) for row in rows] != [1, 2, 3] for rows in top.values()):
            continue
        paired_cases.add((wardrobe, case, occasion))
        wardrobes.add(wardrobe)
        context_set.add(occasion)
        for strategy, rows in top.items():
            reviewed.update((reviewer, row.get("card") or (wardrobe, case, row["core_key"])) for row in rows)
            dimensions = {dimension: [rating(row[dimension]) for row in rows if row.get(dimension)] for dimension in DIMENSIONS}
            observations[strategy].append({
                "accepted": any(flag(row["accepted"]) for row in rows),
                "violations": sum(int(row["hard_violations"]) for row in rows),
                "dimensions": {key: mean(values) for key, values in dimensions.items() if values},
                "latency": median(float(row["latency_ms"]) for row in rows),
                "core_variety": len({row["core_key"] for row in rows}),
            })
    if not paired_cases:
        raise ValueError("No reviewer rated all three outfits for every variant in a case")
    summary = {}
    for strategy, rows in observations.items():
        summary[strategy] = {
            "top3_acceptance": mean(row["accepted"] for row in rows),
            "hard_violations": sum(row["violations"] for row in rows),
            "median_latency_ms": median(row["latency"] for row in rows),
            "mean_distinct_core_sets": mean(row["core_variety"] for row in rows),
            "mean_repeated_core_sets": mean(3 - row["core_variety"] for row in rows),
        }
        for dimension in DIMENSIONS:
            values = [row["dimensions"][dimension] for row in rows if dimension in row["dimensions"]]
            if values:
                summary[strategy]["mean_" + dimension] = mean(values)
    count = len(next(iter(observations.values())))
    improved = "pfie_v1_1" if "pfie_v1_1" in summary else "rules"
    differences = {variant: 100 * (summary[improved]["top3_acceptance"] - result["top3_acceptance"])
                   for variant, result in summary.items() if variant != improved}
    result = {
        "wardrobes": len(wardrobes),
        "paired_cases": len(paired_cases),
        "reviewer_cases": count,
        "reviewed_outfits": len(reviewed),
        "variant_rank_observations": count * 3 * len(variants),
        "occasions": len(context_set),
        "variants": summary,
        "improved_minus_variant_pp": differences,
        "initial_outfit_review_targets": {
            "five_wardrobes": len(wardrobes) >= 5,
            "one_hundred_independent_outfit_ratings": len(reviewed) >= 100,
            "zero_hard_violations": summary[improved]["hard_violations"] == 0,
            "ten_points_over_random": differences["random_eligible"] >= 10,
            "no_degradation_against_simple_baseline": differences["color_formality"] >= 0,
            "higher_acceptance_than_v1": differences.get("pfie_v1", 0) > 0,
        },
    }
    return result


def reviews(path):
    with path.open(newline="") as handle:
        rows = list(csv.DictReader(handle))
    variants = LEGACY_VARIANTS if any(row["variant"] == "rules" for row in rows) else VARIANTS
    return paired_results(rows, variants)


def score_packet(reviews_path, private_key):
    key = json.loads(private_key.read_text())
    observed = {}
    with reviews_path.open(newline="") as handle:
        for row in csv.DictReader(handle):
            if not row["would_wear"]:
                continue
            reviewer = row["reviewer"].strip()
            identifier = row["card"]
            if not reviewer or identifier not in key["cards"] or (reviewer, identifier) in observed:
                raise ValueError("Use one rating per known card and anonymous reviewer")
            hard_violations = int(row["hard_violations"])
            if hard_violations < 0:
                raise ValueError("Hard violations must be a nonnegative count")
            observed[reviewer, identifier] = {
                **{dimension: rating(row[dimension]) for dimension in DIMENSIONS},
                "accepted": row["would_wear"], "reported_violations": hard_violations,
            }
    rows = []
    for (reviewer, card), observation in observed.items():
        for variant in key["cards"][card]["variants"]:
            rows.append({**variant, **observation, "card": card, "reviewer": reviewer, "case": variant["scenario"],
                         "hard_violations": max(observation["reported_violations"], variant["hardViolations"]),
                         "latency_ms": variant["latencyMS"], "core_key": variant["coreKey"]})
    result = paired_results(rows, VARIANTS)
    result["approved_photo_ids_in_study"] = key["approved_photo_ids_in_study"]
    result["initial_outfit_review_targets"]["one_hundred_approved_photos"] = key["approved_photo_ids_in_study"] >= 100
    result["excluded_cases"] = key["excluded_cases"]
    result["chronological_holdout"] = summarize_holdout(key.get("holdout", []))
    return result


def summarize_holdout(examples):
    if not examples:
        return {"pairs": 0}
    metrics = {}
    for key in ("qualityOnly", "personalized"):
        values = [row[key] for row in examples]
        metrics[key] = {"pairwise_accuracy_half_credit_for_ties": mean(values), "ties": values.count(0.5)}
    return {"pairs": len(examples), "metrics": metrics}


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
    parser.add_argument("--private-key", type=Path, help="Reveal variant IDs from the local review packet")
    args = parser.parse_args()
    results = score_packet(args.reviews, args.private_key) if args.private_key else reviews(args.reviews)
    if args.held_out:
        results["held_out"] = held_out(args.held_out)
    print(json.dumps(results, indent=2))


if __name__ == "__main__":
    main()
