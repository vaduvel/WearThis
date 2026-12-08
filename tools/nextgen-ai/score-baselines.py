#!/usr/bin/env python3
"""Compute development-only recognition outcomes from private sealed metadata."""
import argparse
import collections
import csv
import hashlib
import json
import math
import statistics
from pathlib import Path

def stats(values):
    xs = sorted(values)
    return {"n": len(xs), "median": round(statistics.median(xs), 4),
            "p95_nearest_rank": round(xs[math.ceil(0.95 * len(xs))-1],4)} if xs else {}

def compare(rows, truth, key, label):
    outcome = collections.Counter()
    exceptions = []
    per_label = collections.defaultdict(collections.Counter)
    for row in rows:
        wanted = truth[row["id"]][label]
        value = row[key]
        if not wanted:
            outcome["unscored"] += 1
            continue
        if key == "secondary":
            # The standard draft serializes empty secondaries as no proposal,
            # so match the prior development replay's empty-set convention.
            expected = set() if wanted == "none" else set(wanted.split(","))
            predicted = set(value.split(",")) if value else set()
            status = "correct" if expected == predicted else "wrong" if predicted else "abstained"
        else:
            status = "abstained" if not value else "correct" if wanted == value else "wrong"
        outcome[status] += 1
        per_label[wanted][status] += 1
        if status != "correct":
            exceptions.append({"id":row["id"],"expected":wanted,"observed":value,"status":status})
    return {"counts":dict(outcome),"by_expected_label":dict(per_label),"exceptions":exceptions}

def score(args):
    with args.labels.open(newline="") as stream:
        truth = {r["id"]:r for r in csv.DictReader(stream)}
    if len(truth) != 27:
        raise ValueError("unexpected label count")
    inputs = json.loads(args.measurements.read_text())
    output = {"labels_sha256":hashlib.sha256(args.labels.read_bytes()).hexdigest(),
              "environment":inputs["operatingSystem"],"thermal":[inputs["thermalStart"],inputs["thermalEnd"]],
              "controls":inputs["controlsByVersion"],"process_high_water_bytes":inputs["memoryHighWaterBytes"],"versions":{}}
    for v in [2,3]:
        rows = [r for r in inputs["rows"] if r["version"] == v]
        if set(truth) != {r["id"] for r in rows} or len(rows) != len(truth):
            raise ValueError("one result per fixture and prototype version required")
        axes = [("category","category"),("subtype","subtype"),("primary","primaryColor"),("secondary","secondaryColors")]
        d = {k:compare(rows,truth,k,ref) for k,ref in axes}
        d["warm_end_to_end_ms"] = stats([r["warmEndToEndMs"] for r in rows])
        d["cutout_count"] = sum(r["cutout"] for r in rows)
        d["review_count"] = sum(r["cutoutNeedsReview"] for r in rows)
        d["largest_observed_footprint_bytes"] = max(r["footprintBytes"] for r in rows)
        # Sparse descriptive bins; similarity is not a calibrated probability.
        bins = {}
        for r in rows:
            if not truth[r["id"]]["category"] or not r["categoryScores"]:
                continue
            top = r["categoryScores"][0]
            key = math.floor(top["score"] * 10) / 10
            a = bins.setdefault(str(key), {"rows":0,"top1_correct":0,"accepted":0})
            a["rows"] += 1
            a["top1_correct"] += top["label"] == truth[r["id"]]["category"]
            a["accepted"] += bool(r["category"])
        d["uncalibrated_top_1_similarity_tenths"] = bins
        output["versions"][str(v)] = d
    output["unique_encoder"] = {"load_single_observation_ms":inputs["recognitionModelLoadMs"],
                                **{k:stats([r[k] for r in inputs["recognitionUniqueEncoderRuns"][1:]]) for k in ["preprocessMs","inferenceMs"]}}
    output["vision"] = {"instances_histogram": dict(collections.Counter(r["instances"] for r in inputs["vision"])),
                        **{k:stats([r[k] for r in inputs["vision"][1:]]) for k in ["decodeMs","inferenceMs","decodeInferenceAndMaskMs"]}}
    return output

if __name__ == "__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("measurements",type=Path)
    p.add_argument("labels",type=Path)
    p.add_argument("output",type=Path)
    a=p.parse_args()
    a.output.write_text(json.dumps(score(a),indent=2,sort_keys=True)+"\n")
