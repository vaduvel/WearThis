#!/usr/bin/env python3
"""Project reviewed lessons into ExpertKnowledgePack without altering the corpus."""

import argparse
from collections import Counter, defaultdict
import hashlib
import json
from pathlib import Path


SECTIONS = {
    "fashion_principles": "critic",
    "garment_relationships": "relationship_knowledge",
    "outfit_compositions": "recipes",
    "pairwise_comparisons": "neural_or_comparison_knowledge",
    "styling_actions": "actions",
    "fashion_corrections": "corrections",
    "contextual_suitability": "contextual_knowledge",
    "exceptions": "exception_knowledge",
    "comparative_observations": "comparative_knowledge",
}


def rows(path):
    with path.open(encoding="utf-8") as file:
        return [json.loads(line) for line in file if line.strip()]


def emit(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2, sort_keys=True) + "\n", encoding="utf-8")


def partition(roots, manifests, reserved):
    held_images = set()
    held_hashes = set()
    held_groups = set()
    accepted = set()
    links = []
    for path in manifests:
        for row in rows(path):
            audit = row.get("audit") or {}
            original = audit.get("original") or audit
            image = original.get("source_image_id")
            digest = original.get("source_media_sha256") or original.get("source_original_sha256")
            groups = {item for item in [row.get("group"), *row.get("related_groups", [])] if item}
            split = row["split"]
            links.append((image, digest, groups))
            if split == "train":
                accepted.add(row["id"])
            elif split in ("validation", "test"):
                held_images.update([image] if image else [])
                held_hashes.update([digest] if digest else [])
                held_groups.update(groups)
            else:
                raise ValueError(f"{path}: unsupported split {split}")
    for path in reserved:
        # Owner-marked exams require a provenance identifier or hash for every row.
        for row in rows(path):
            image = row.get("source_image_id")
            digest = row.get("source_sha256")
            group = row.get("source_group")
            if not (image or digest or group):
                raise ValueError(f"{path}: reserved source missing identity")
            if image:
                held_images.add(image)
            if digest:
                held_hashes.add(digest)
            if group:
                held_groups.add(group)
    for root in roots:
        split_file = root / "split_manifest.jsonl"
        if split_file.exists():
            for row in rows(split_file):
                image, digest = row["source_image_id"], row["source_sha256"]
                group = row.get("source_group")
                links.append((image, digest, {group} if group else set()))
                if row["partition"] in ("validation", "test", "exam"):
                    held_images.add(image)
                    held_hashes.add(digest)
                    if group:
                        held_groups.add(group)
    for root in roots:
        originals = root / "consolidated" / "originals_manifest.jsonl"
        if not originals.exists():
            originals = root / "originals_manifest.jsonl"
        if originals.exists():
            for row in rows(originals):
                alias = row.get("duplicate_of")
                groups = set(row.get("related_groups") or [])
                if alias:
                    groups.add("duplicate:" + alias)
                    links.append((alias, None, {"duplicate:" + alias}))
                if row.get("source_url"):
                    groups.add("source_url:" + row["source_url"])
                links.append((row["source_image_id"], row.get("sha256"), groups))
    # Related source groups and content aliases are blocked as a cluster.
    changed = True
    while changed:
        before = (len(held_images), len(held_hashes), len(held_groups))
        for image, digest, groups in links:
            if image in held_images or digest in held_hashes or groups & held_groups:
                if image:
                    held_images.add(image)
                if digest:
                    held_hashes.add(digest)
                held_groups.update(groups)
        changed = before != (len(held_images), len(held_hashes), len(held_groups))
    return held_images, held_hashes, held_groups, accepted


def corpus(roots):
    entries = {}
    loaded = set()
    for root in roots:
        directory = root / "consolidated" if (root / "consolidated").exists() else root
        for file in SECTIONS:
            path = directory / (file + ".jsonl")
            if not path.exists():
                continue
            loaded.add(path)
            for row in rows(path):
                key = row["id"]
                if key in entries:
                    raise ValueError(f"{key}: duplicate educational identifier")
                entries[key] = (file, row)
    if not loaded:
        raise ValueError("No educational JSONL found")
    return entries


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--corpus", action="append", type=Path, required=True)
    parser.add_argument("--experiment", action="append", type=Path, default=[])
    parser.add_argument("--reserved", action="append", type=Path, default=[])
    parser.add_argument("--review", action="append", type=Path, required=True,
                        help="Reviewed typed mappings. Source IDs must exist in the supplied corpora.")
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--audit", type=Path, required=True)
    args = parser.parse_args()
    roots = args.corpus
    held_images, held_hashes, held_groups, train = partition(roots, args.experiment, args.reserved)
    entries = corpus(roots)
    pack = {"version": 1, "selectors": {}, "recipes": [], "critic": [], "actions": [], "corrections": []}
    accepted = defaultdict(list)
    excluded_mappings = []
    used_output_ids = set()

    def status(row):
        group = row.get("source_group") or row.get("source_group_id")
        related = set(row.get("related_groups") or [])
        if (row["source_image_id"] in held_images or row["source_original_sha256"] in held_hashes
                or group in held_groups or related & held_groups
                or row.get("split") in ("validation", "test", "exam")):
            return "held_out"
        if (row.get("use_in_knowledge") is not True
                or row.get("confidence") not in {"high", "moderate", "medium"}
                or row.get("review_status") in {"rejected", "contradictory", "unverified"}):
            return "insufficient_support"
        return None

    for path in args.review:
        review = json.loads(path.read_text(encoding="utf-8"))
        if set(review) - set(pack) or review.get("version") != pack["version"]:
            raise ValueError(f"{path}: incompatible review structure")
        for key, value in review.get("selectors", {}).items():
            if key in pack["selectors"] and pack["selectors"][key] != value:
                raise ValueError(f"Conflicting selector {key}")
            pack["selectors"][key] = value
        for section in ("recipes", "critic", "actions", "corrections"):
            for item in review.get(section, []):
                output_id = item["id"]
                if output_id in used_output_ids:
                    raise ValueError(f"Duplicate runtime identifier {output_id}")
                used_output_ids.add(output_id)
                refs = item["refs"]
                if not refs or len(refs) != len(set(refs)) or any(ref not in entries for ref in refs):
                    raise ValueError(f"{output_id}: invalid references {refs}")
                blocked = {ref: status(entries[ref][1]) for ref in refs if status(entries[ref][1])}
                if blocked:
                    excluded_mappings.append({"runtime_id": output_id, "blocked_sources": blocked})
                    continue
                sources = []
                for ref in refs:
                    row = entries[ref][1]
                    origin = row["evidence_origin"]
                    digest = row["source_original_sha256"]
                    if len(digest) != 64 or any(c not in "0123456789abcdef" for c in digest):
                        raise ValueError(f"{ref}: invalid source digest")
                    if origin.get("source_sha256") and origin["source_sha256"] != digest:
                        raise ValueError(f"{ref}: contradictory hashes")
                    sources.append({
                        "lessonID": ref, "imageID": row["source_image_id"], "sha256": digest,
                        "presentation": origin["presentation"],
                        "confidence": "medium" if row["confidence"] == "moderate" else row["confidence"],
                    })
                    accepted[ref].append(output_id)
                pack[section].append({k: v for k, v in item.items() if k != "refs"} | {"sources": sources})

    audit_rows = []
    for key, (kind, row) in sorted(entries.items()):
        blocked = status(row)
        destinations = accepted.get(key, [])
        neural = key in train and kind == "pairwise_comparisons" and row.get("preferred") in ("A", "B")
        if blocked:
            disposition = blocked
        elif destinations:
            disposition = "runtime_mapping"
        elif neural:
            disposition = "existing_neural_manifest"
        elif kind in ("fashion_corrections", "pairwise_comparisons", "styling_actions", "comparative_observations"):
            disposition = "requires_evidence_or_representation"
        else:
            disposition = "reviewed_knowledge_without_typed_mapping"
        audit_rows.append({
            "id": key, "image": row["source_image_id"], "sha256": row["source_original_sha256"],
            "kind": kind, "eligible_route": SECTIONS[kind], "disposition": disposition,
            "runtime_ids": destinations, "neural_manifest_train": neural and blocked is None,
            "dimensions": row["dimensions"],
            "existing_review": {field: row[field] for field in ("native_status", "native_edit_candidate",
                "derived_from_pair", "trainer_status", "trainer_reason", "issue", "review_status")
                if row.get(field) is not None},
        })
    # Bundle only selectors referenced by eligible mappings.
    used = {key for row in pack["recipes"] for key in row["required"] + row["optional"]}
    used.update(key for row in pack["corrections"]
                for key in row["anchors"] + [row.get("from"), row.get("to")] if key)
    if not used.issubset(pack["selectors"]):
        raise ValueError("Runtime mapping references an undeclared selector")
    pack["selectors"] = {key: value for key, value in pack["selectors"].items() if key in used}
    emit(args.out, pack)
    emit(args.audit, {
        "runtime_sha256": hashlib.sha256(args.out.read_bytes()).hexdigest(),
        "counts": dict(Counter(row["disposition"] for row in audit_rows)),
        "runtime_counts": {key: len(pack[key]) for key in ("recipes", "critic", "actions", "corrections")},
        "excluded_mappings": excluded_mappings, "records": audit_rows,
        "runtime_by_kind": dict(Counter(row["kind"] for row in audit_rows if row["runtime_ids"])),
        "corrections": {
            "source_records": sum(row["kind"] == "fashion_corrections" for row in audit_rows),
            "legacy_native_candidates": sum(kind == "fashion_corrections" and bool(row.get("native_edit_candidate"))
                                            for kind, row in entries.values()),
            "legacy_native_mapped": sum(kind == "fashion_corrections" and bool(row.get("native_edit_candidate"))
                                        and bool(accepted.get(key)) for key, (kind, row) in entries.items()),
            "unmapped_native_candidates": [
                key for key, (kind, row) in sorted(entries.items())
                if kind == "fashion_corrections" and row.get("native_edit_candidate") and not accepted.get(key)
            ],
        },
    })


if __name__ == "__main__":
    main()
