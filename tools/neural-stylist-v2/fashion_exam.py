"""Score a sealed WearThis exam against frozen margins. No answers enter inference or fitting."""
from __future__ import annotations

import argparse
from collections import defaultdict
import hashlib
import json
import math
from pathlib import Path
import re

from corpus_integrity import identities
from features import load_schema

SHA = re.compile(r"[0-9a-f]{64}")
EVIDENCE = {"synthetic", "real_photo", "human_preference"}
LABELS = {"A", "B", "tie"}


def read_jsonl(path):
    with path.open(encoding="utf-8") as file:
        return [json.loads(line) for line in file if line.strip()]


def keys(row, vector_cache):
    yield "example", row["id"]
    for key in ("source_image_id", "source_original_sha256", "source_media_sha256", "source_id"):
        for record in (row, row.get("audit") or {}, (row.get("audit") or {}).get("original") or {}):
            if record.get(key):
                category = "image_hash" if key.endswith("sha256") else "source"
                yield category, record[key]
    for record in [row, row.get("evidence_origin") or {}, *row.get("sources", [])]:
        if record.get("sha256"):
            yield "image_hash", record["sha256"]
        if record.get("source_sha256"):
            yield "image_hash", record["source_sha256"]
        if record.get("image") or record.get("imageID"):
            yield "source", record.get("image") or record["imageID"]
    if row.get("group"):
        yield "related_group", row["group"]
    for group in row.get("related_groups", []):
        yield "related_group", group
        if group.startswith("board_sha:"):
            yield "image_hash", group.removeprefix("board_sha:")
    for key in ("source_hashes", "parent_hashes"):
        for digest in row.get(key, []):
            yield "image_hash", digest
    for side in ("a_panel", "b_panel"):
        for key in ("sha256", "original_sha256"):
            digest = (row.get(side) or {}).get(key)
            if digest:
                yield "image_hash", digest
    yield from identities(row, vector_cache)


def assert_independent(exam, consumed):
    cache = {}
    seen = set()
    for row in consumed:
        seen.update(keys(row, cache))
    ids = set()
    for row in exam:
        if row.get("split") != "exam" or row.get("evidence_kind") not in EVIDENCE:
            raise ValueError("Exam requires a separate exam partition and an evidence kind.")
        if not row.get("id") or not row.get("group") or row["id"] in ids:
            raise ValueError("An exam example has a missing or non-unique identity.")
        if not isinstance(row.get("source_hashes"), list) or not row["source_hashes"] or not all(
            isinstance(value, str) and SHA.fullmatch(value) for value in row["source_hashes"]
        ):
            raise ValueError("Exam requires verified source hashes.")
        ids.add(row["id"])
        overlaps = {kind for kind, key in keys(row, cache) if (kind, key) in seen}
        if overlaps:
            raise ValueError(f"Exam overlaps previously consumed material by {', '.join(sorted(overlaps))}.")


def score(exam, predictions, names, tie_tolerance):
    if not math.isfinite(tie_tolerance) or tie_tolerance < 0:
        raise ValueError("Tie tolerance must be nonnegative and finite.")
    predictions_by_id = {row["id"]: row["margins"] for row in predictions}
    if len(predictions_by_id) != len(predictions) or set(predictions_by_id) - {row["id"] for row in exam}:
        raise ValueError("Unknown or duplicate prediction identity.")
    groups = defaultdict(lambda: {name: dict(labeled=0, abstained=0, correct=0) for name in names})
    for row in exam:
        targets = row["labels"]
        margins = predictions_by_id.get(row["id"], {})
        if not targets or set(targets) - names or set(margins) - names:
            raise ValueError("Empty labels or unknown scoring dimensions.")
        if any(value not in LABELS for value in targets.values()) or any(
            value is not None and (type(value) not in (int, float) or not math.isfinite(value))
            for value in margins.values()
        ):
            raise ValueError("Invalid preference label or nonfinite model margin.")
        context = row.get("context", {})
        facets = [f"evidence:{row['evidence_kind']}"] + [
            f"evidence:{row['evidence_kind']}/{key}:{value}"
            for key, value in context.items() if isinstance(value, (str, bool, int))
        ]
        for facet in facets:
            for name, label in targets.items():
                entry = groups[facet][name]
                entry["labeled"] += 1
                margin = margins.get(name)
                if margin is None:
                    entry["abstained"] += 1
                    continue
                actual = "tie" if abs(margin) <= tie_tolerance else ("A" if margin > 0 else "B")
                entry["correct"] += actual == label
    return dict(groups)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exam", required=True, type=Path)
    parser.add_argument("--consumed", required=True, action="append", type=Path,
                        help="Every fit, validation and inference-knowledge provenance manifest.")
    parser.add_argument("--predictions", required=True, type=Path, help="Frozen A-minus-B margins by example ID.")
    parser.add_argument("--checkpoint", required=True, type=Path, help="Frozen checkpoint used for the predictions.")
    parser.add_argument("--tie-tolerance", required=True, type=float, help="Predeclared tolerance for decoded margin ties.")
    parser.add_argument("--out", required=True, type=Path)
    args = parser.parse_args()
    protected = {path.resolve() for path in [args.exam, args.predictions, args.checkpoint, *args.consumed]}
    if args.out.resolve() in protected:
        parser.error("The result must be written to a separate file.")
    exam = read_jsonl(args.exam)
    if not exam:
        parser.error("The independent exam has no examples.")
    assert_independent(exam, (row for path in args.consumed for row in read_jsonl(path)))
    names = {"overall", *load_schema()["dimensions"]}
    report = {
        "version": 1, "examples": len(exam), "tie_tolerance": args.tie_tolerance,
        "checkpoint_sha256": hashlib.sha256(args.checkpoint.read_bytes()).hexdigest(),
        "predictions_sha256": hashlib.sha256(args.predictions.read_bytes()).hexdigest(),
        "exam_sha256": hashlib.sha256(args.exam.read_bytes()).hexdigest(),
        "consumed_manifest_sha256": [hashlib.sha256(path.read_bytes()).hexdigest() for path in args.consumed],
        "results": score(exam, read_jsonl(args.predictions), names, args.tie_tolerance),
    }
    # Aggregate counts only. No raw judgments or identities in the report.
    with args.out.open("x", encoding="utf-8") as file:
        json.dump(report, file, indent=2, sort_keys=True)
        file.write("\n")


if __name__ == "__main__":
    main()
