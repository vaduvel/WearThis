#!/usr/bin/env python3
"""Replay a pinned 99+14 cached measured Marqo image bank; no model/network I/O."""
import argparse
import collections
import csv
import hashlib
import json
import statistics
import time
from pathlib import Path

import numpy as np

EMBEDDINGS = "6192064f1143110039f8b7e26f9ef09d9d5df8e0cd5f2b386a76979d21c34532"
TRUTH = "9222bc36a3acf94693c42ad936059056073b5ed82dc5d68c860f5ef6ddc63672"
RECOGNITION = "1471fbba213c3d6d073e749b5220de272cdad36b72578f348bc390da99766776"
COLORS = "2e29e1eae2476c59a6607e4359e96dad6305bb35f589ffe0c0bac3b791a4a610"
MARGIN = 0.015  # descriptive review threshold, not calibrated for new IDs


def sha(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def read(path, expected=None):
    if expected is not None and sha(path) != expected:
        raise ValueError(f"Unverified {path.name}")
    return json.loads(path.read_bytes())


def replay(args):
    legacy = read(args.recognition, RECOGNITION)["entries"]
    legacy_color = [e|{"group": "color"} for e in read(args.color_bank, COLORS)["entries"] if e["group"] == "garment"]
    truth = read(args.truth, TRUTH)["truths"]
    overlay_lock = read(args.lock)
    doc = read(args.shadow, overlay_lock["files"][args.shadow.name]["sha256"])
    if (doc["taxonomySHA256"], doc["colorOntologySHA256"]) != (sha(args.taxonomy), sha(args.ontology_colors)):
        raise ValueError("Taxonomy revision is not the measured overlay revision")
    types = {x["id"]: x for x in read(args.taxonomy)["types"]}
    families = {x["id"]: x for x in read(args.ontology_colors)["families"]}
    garment_families = read(args.taxonomy)["families"]
    grouped = collections.defaultdict(list)
    for entry in doc["entries"]:
        if entry["group"] == "taxonomy_type" and not types[entry["label"]]["restricted"]:
            grouped[(entry["scope"], types[entry["label"]]["familyID"])].append(entry["vector"])
    centroids = []
    for (scope, label), members in sorted(grouped.items()):
        v = np.sum(members, axis=0, dtype=np.float32)
        centroids.append(dict(group="taxonomy_garment_family", label=label, scope=scope,
                              vector=v / np.linalg.norm(v)))
    exact = read(args.migration)["exact"]
    subtype_scopes = {key: {x["label"] for x in entries}
                      for key, entries in read(args.legacy_scope)["rows"][0]["subtypeRanksByCategory"].items()}
    assert len(subtype_scopes) == 8
    if sha(args.embeddings) != EMBEDDINGS:
        raise ValueError("Unverified cached measured image vectors")
    with np.load(args.embeddings, allow_pickle=False) as archive:
        vectors = archive["v"].astype(np.float32)
        ids = archive["ids"].tolist()
    assert len(ids) == len(set(ids)) == 113 and vectors.shape == (113, 768)
    assert sum(i.startswith("VT") for i in ids) == 99 and np.all(np.isfinite(vectors))
    vectors /= np.linalg.norm(vectors, axis=1, keepdims=True)
    by_cohort = {k: collections.defaultdict(collections.Counter) for k in truth}
    confusions = collections.defaultdict(lambda: collections.defaultdict(collections.Counter))
    time_base, time_shadow, cases = [], [], []
    entries = [e for e in legacy if e["group"] in {"category","subtype"}] + legacy_color
    shadow = doc["entries"]
    mat = lambda e: np.array([x["vector"] for x in e], dtype=np.float32)
    baseline_matrix, overlay_matrix, centroid_matrix = mat(entries), mat(shadow), mat(centroids)

    def ranking(score, bank, group, scope=None):
        rg = [(x["label"], float(s)) for x, s in zip(bank, score)
              if x["group"] == group and (scope is None or scope(x))]
        return sorted(rg, key=lambda x: (-x[1],x[0]))[:3]

    def by_truth(i, cohort, field, target, original, proposed):
        if target is None:
            return
        stats = by_cohort[cohort][field]
        stats["n"] += 1
        stats["legacy_top1"] += int(bool(original) and original[0] == target)
        stats["legacy_top3"] += int(target in original[:3])
        stats["candidate_top1"] += int(bool(proposed) and proposed[0] == target)
        stats["candidate_top3"] += int(target in proposed[:3])
        stats["recovered_top1"] += int(bool(proposed) and proposed[0] == target and (not original or original[0] != target))
        stats["regressed_top1"] += int(bool(original) and original[0] == target and (not proposed or proposed[0] != target))
        confusions[cohort][field][f"{target} -> {proposed[0] if proposed else 'abstain'}"] += 1

    def labels(ranks):
        return [r[0] for r in ranks]

    def winner(ranks):
        return ranks[0][0] if ranks and ranks[0][1] > 0 and (len(ranks) == 1 or ranks[0][1]-ranks[1][1] > 1e-6) else None

    for fixture, v in zip(ids, vectors):
        cohort = "vinted" if fixture.startswith("VT") else "guided"
        t = time.perf_counter_ns()
        bs = baseline_matrix@v
        cat = ranking(bs, entries, "category")
        current_category = cat[0][0]
        subtype = ranking(bs, entries, "subtype", lambda e: e["label"] in subtype_scopes[current_category])
        primary = ranking(bs, entries, "color")
        time_base.append((time.perf_counter_ns()-t)/1e6)
        t = time.perf_counter_ns()
        cs = overlay_matrix@v
        canonical = ranking(cs, shadow, "taxonomy_type", lambda e:e["scope"]==current_category)
        family = ranking(cs, shadow, "taxonomy_family")
        garment_family = ranking(centroid_matrix@v, centroids, "taxonomy_garment_family",
                                 lambda e:e["scope"]==winner(cat))
        route = winner(garment_family)
        routed_type = ranking(cs, shadow, "taxonomy_type",
                              lambda e:e["scope"]==current_category and route is not None
                              and types[e["label"]]["familyID"]==route and not types[e["label"]]["restricted"])
        shade = ranking(cs, shadow, "taxonomy_shade", lambda e:e["scope"]==primary[0][0])
        time_shadow.append((time.perf_counter_ns()-t)/1e6)
        original_ca, original_ty, original_colour = map(labels,(cat, subtype, primary))
        actual_ty, actual_family, actual_shade = map(labels,(canonical, family, shade))
        tc, tt, tp = [truth[cohort][field].get(fixture) for field in ("category","subtype","primary")]
        valid_canonical_target = exact.get(tt)
        expected_family = tp if tp in families and families[tp]["legacyColor"] == tp else None
        by_truth(fixture, cohort, "legacy_display_category_unchanged", tc, original_ca, original_ca)
        by_truth(fixture, cohort, "legacy_subtype_unchanged", tt, original_ty, original_ty)
        by_truth(fixture, cohort, "legacy_primary_unchanged", tp, original_colour, original_colour)
        by_truth(fixture, cohort, "canonical_type_exact_projection", valid_canonical_target,
                 [exact.get(x, "__unmapped__") for x in original_ty], actual_ty)
        by_truth(fixture, cohort, "candidate_family_raw", expected_family, original_colour, actual_family)
        flag = lambda ranks: len(ranks)<2 or ranks[0][1] <= 0 or ranks[0][1]-ranks[1][1] < MARGIN
        legacy_id = exact.get(winner(subtype))
        legacy_garment_family = types[legacy_id]["familyID"] if legacy_id else None
        target_family = types[valid_canonical_target]["familyID"] if valid_canonical_target else None
        exact_legacy_family = legacy_garment_family if not flag(subtype) else None
        single_family = sum(x["displayCategory"]==current_category for x in garment_families)==1
        accepted_family = route if route and not flag(cat) and (
            route == exact_legacy_family or (single_family and exact_legacy_family is None)
        ) else None
        accepted_type = legacy_id if accepted_family and exact_legacy_family and (
            winner(routed_type) == legacy_id and not types[legacy_id]["restricted"]
        ) else None
        by_truth(fixture, cohort, "garment_family_raw", target_family,
                 [legacy_garment_family], labels(garment_family))
        by_truth(fixture, cohort, "type_family_routed_raw", valid_canonical_target, actual_ty, labels(routed_type))
        by_truth(fixture, cohort, "garment_family_auto_vs_legacy_raw", target_family,
                 [legacy_garment_family], [accepted_family] if accepted_family else [])
        by_truth(fixture, cohort, "canonical_type_auto_vs_legacy_raw", valid_canonical_target,
                 [legacy_id], [accepted_type] if accepted_type else [])
        cases.append({"fixture":fixture,"cohort":cohort,"category_truth":tc,"legacy_category_top3":"|".join(original_ca),
                      "subtype_truth":tt,"legacy_subtype_top3":"|".join(original_ty),"canonical_truth_exact_projection":valid_canonical_target,
                      "candidate_type_top3":"|".join(actual_ty),"candidate_type_review_flag":flag(canonical),
                      "legacy_primary_truth":tp,"legacy_primary_top3":"|".join(original_colour),
                      "candidate_family_top3":"|".join(actual_family),"candidate_family_review_flag":flag(family),
                      "candidate_shade_top3":"|".join(actual_shade),
                      "garment_family_truth_from_exact_type":target_family,"garment_family_top3":"|".join(labels(garment_family)),
                      "routed_type_top3":"|".join(labels(routed_type)), "auto_garment_family":accepted_family,
                      "auto_canonical_type":accepted_type,"shade_truth":"", "new_attribute_truth":""})
    if args.csv.exists() or args.summary.exists():
        raise ValueError("Output exists; preserve evidence and run in a new directory")
    with args.csv.open("x", encoding="utf-8", newline="") as f:
        writer=csv.DictWriter(f, fieldnames=list(cases[0]), lineterminator="\n");writer.writeheader();writer.writerows(cases)
    report = {"scope":"cached measured original Marqo embeddings on Mac, raw rank replay only",
              "counts":{"historical_vinted":99,"guided_existing":14,"independent_new_guided":0},
              "accuracy":by_cohort,"candidate_confusions":confusions,
              "score_only_median_ms":{"legacy":statistics.median(time_base),"incremental_overlay":statistics.median(time_shadow)},
              "candidate_review_flags":{"type":sum(x["candidate_type_review_flag"] for x in cases),
                                        "family":sum(x["candidate_family_review_flag"] for x in cases),"cutoff":MARGIN},
              "routed_auto_coverage":{cohort: {k:sum(bool(x[k]) for x in cases if x["cohort"]==cohort)
                for k in ("auto_garment_family","auto_canonical_type")} for cohort in by_cohort},
              "verified_shade_labels":0,"verified_new_attribute_labels":0,"live_cloud_calls":0,"candidate_bank_bytes":args.shadow.stat().st_size,
              "input_sha256":{"embeddings":EMBEDDINGS,"truth":TRUTH,"legacy_scopes":sha(args.legacy_scope),"candidate":sha(args.shadow)},
              "limits":["Not independently collected photos or native inference latency",
                        "Legacy subtype projections restricted to exact unambiguous records; no added class accuracy claim",
                        "Auto coverage replays fixed local corroboration, not observed app saves or user corrections"]}
    with args.summary.open("x") as f:
        f.write(json.dumps(report,indent=2)+"\n")
    for cohort, counters in by_cohort.items():
        print(cohort, {k:dict(v) for k,v in counters.items()})
    print(report["score_only_median_ms"])


if __name__ == "__main__":
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("embeddings","truth","legacy-scope","recognition","color-bank","taxonomy","ontology-colors",
                 "migration","shadow","lock","csv","summary"):
        p.add_argument("--"+name, required=True,type=Path)
    replay(p.parse_args())
