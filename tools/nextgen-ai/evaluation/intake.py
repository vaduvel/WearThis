#!/usr/bin/env python3
"""Custodian-only Phase 2 manifest verification. Python 3 stdlib; no network."""
import argparse
import hashlib
import json
import re
import sys
from pathlib import Path
from collections import Counter

DOMAINS = {"household", "bedding", "footwear_pair", "translucent"}
ID = re.compile(r"[A-Za-z0-9._-]{1,80}\Z")
SHA = re.compile(r"[a-f0-9]{64}\Z")
ASSET_FIELDS = {"path", "bytes", "sha256"}
MASKS = {"dense_binary", "tri_state", "alpha"}
RIGHTS = {"owner_consent_verified", "public_terms_verified"}
SPLITS = {"calibration", "holdout"}

def need(ok, message):
    if not ok:
        raise ValueError(message)

def sha_ok(value):
    return isinstance(value, str) and SHA.fullmatch(value) is not None

def identifier(value, message):
    need(isinstance(value, str) and ID.fullmatch(value) is not None, message)

def sha_file(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()

def verify_asset(asset, root):
    need(isinstance(asset, dict) and set(asset) == ASSET_FIELDS, "invalid asset fields")
    need(isinstance(asset["path"], str), "asset path must be a string")
    path = Path(asset["path"])
    need(not path.is_absolute() and ".." not in path.parts and path.parts, "absolute/escaping asset path")
    full = root / path
    for part in path.parts:
        root = root / part
        need(not root.is_symlink(), "symlinked asset")
    need(full.is_file(), "missing asset file")
    need(type(asset["bytes"]) is int and asset["bytes"] > 0 and asset["bytes"] == full.stat().st_size, "asset byte-count mismatch")
    need(sha_ok(asset["sha256"]) and sha_file(full) == asset["sha256"], "asset SHA-256 mismatch")
    return full

def verify_mask(path, row):
    # Canonical grayscale PGM P5, exactly 3 header lines; no comments/trailing bytes.
    # This normalizes reference interchange without changing original photo bytes.
    with path.open("rb") as stream:
        need(stream.readline(8) == b"P5\n", "expected canonical P5 mask")
        expected = f'{row["width"]} {row["height"]}\n'.encode()
        need(stream.readline(64) == expected, "mask/frame dimension mismatch")
        need(stream.readline(8) == b"255\n", "mask must have 8-bit values")
        pixels = stream.read(row["width"] * row["height"] + 1)
    need(len(pixels) == row["width"] * row["height"], "mask raster length mismatch")
    codes = set(pixels)
    need(min(codes) != max(codes), "empty or constant mask")
    if row["mask_kind"] == "dense_binary":
        need(codes <= {0, 255}, "binary mask contains nonbinary pixels")
    if row["mask_kind"] == "tri_state":
        need({0, 255} <= codes <= {0, 128, 255}, "invalid tri-state mask pixels")
    if row["mask_kind"] == "alpha":
        need(any(0 < v < 255 for v in codes), "alpha mask lacks fractional pixels")

def sealed_partition(rows, salt):
    # Deterministic two-fold grouping. Connected groups span any shared item,
    # household, session or manually recorded near-duplicate cluster.
    # Planner never auto-shuffles after candidate evaluation.
    identifier(salt, "invalid precommitted split salt ID")
    parents = list(range(len(rows)))
    seen = {}
    def find(i):
        while parents[i] != i:
            parents[i] = parents[parents[i]]
            i = parents[i]
        return i
    for i, row in enumerate(rows):
        keys = [("household", row["household_id"]), ("session", row["session_id"]),
                ("duplicate", row["duplicate_cluster"]), ("source_item", row["source_item_id"])]
        keys += [("garment", g) for g in row["garment_ids"]]
        for key in keys:
            if key in seen:
                parents[find(i)] = find(seen[key])
            else:
                seen[key] = i
    groups = {}
    for i, row in enumerate(rows):
        groups.setdefault(find(i), []).append(row["sample_id"])
    out = {}
    for ids in groups.values():
        key = "\x00".join([salt] + sorted(ids))
        fold = "holdout" if int.from_bytes(hashlib.sha256(key.encode()).digest()[:8], "big") % 100 < 60 else "calibration"
        out.update((sid, fold) for sid in ids)
    return out

def validate(data, root, deny, enforce_targets=False):
    need(isinstance(data, dict) and data.get("schema_version") == 1, "unsupported manifest schema")
    need(data.get("purpose") in {"synthetic_format_test", "product_evaluation"}, "invalid purpose")
    product = data["purpose"] == "product_evaluation"
    need(not enforce_targets or product, "synthetic inputs cannot satisfy product targets")
    identifier(data.get("corpus_id"), "missing corpus ID")
    identifier(data.get("split_salt_id"), "missing precommitted split salt")
    custody = data.get("custody")
    need(isinstance(custody, dict), "missing custody declaration")
    for role in ("custodian_role_id", "candidate_operator_role_id", "evaluator_role_id"):
        identifier(custody.get(role), f"missing {role}")
    need(len({custody[x] for x in ("custodian_role_id", "candidate_operator_role_id", "evaluator_role_id")}) == 3, "custody roles must be distinct")
    need(custody.get("holdout_locations_withheld") is True and custody.get("holdout_labels_withheld") is True, "holdout segregation not declared")
    if product:
        need(len(deny) >= 27 and all(sha_ok(h) for h in deny), "require 27 verified development hashes in denylist")
    rows = data.get("samples")
    need(isinstance(rows, list) and rows, "empty corpus")
    ids, original_hashes, split_index = set(), set(), {}
    counts = {split: Counter() for split in SPLITS}
    household_sets = {split: set() for split in SPLITS}
    for row in rows:
        need(isinstance(row, dict), "non-object sample")
        split = row.get("split")
        need(split in SPLITS, "unknown split")
        for key in ("sample_id", "household_id", "session_id", "duplicate_cluster", "source_item_id",
                    "rights_evidence_id", "annotator_1_id", "annotator_2_id", "adjudicator_id"):
            identifier(row.get(key), f"missing/invalid {key}")
        sid = row["sample_id"]
        need(sid not in ids, "duplicate sample ID")
        ids.add(sid)
        need(len({row[x] for x in ("annotator_1_id","annotator_2_id","adjudicator_id")}) == 3, "label roles are not independent")
        need(custody["candidate_operator_role_id"] not in {row[x] for x in ("annotator_1_id","annotator_2_id","adjudicator_id")}, "candidate operator assigned to reference labels")
        need(row.get("annotation_blind") is True, "reference not declared blind")
        need(row.get("rights_status") in RIGHTS, "rights unresolved")
        source = row.get("source_type")
        need(source in {"consented_household", "public_proxy", "synthetic"}, "invalid source")
        need(source != "synthetic" or not product, "synthetic example cannot enter product evaluation")
        if source == "consented_household":
            need(row["rights_status"] == "owner_consent_verified", "missing participant consent")
        if source == "public_proxy":
            need(row["rights_status"] == "public_terms_verified", "missing public license review")
            need(isinstance(row.get("source_url"), str) and row["source_url"].startswith("https://"), "public proxy source URL missing")
        domains = row.get("domains")
        need(isinstance(domains, list) and domains and len(domains) == len(set(domains)) and set(domains) <= DOMAINS | {"proxy"}, "invalid domains")
        need((source == "public_proxy") == (domains == ["proxy"]), "proxy must not enter household strata")
        need(source != "consented_household" or "household" in domains, "household source missing household label")
        garments = row.get("garment_ids")
        need(isinstance(garments, list) and garments and len(garments) == len(set(garments)), "invalid garment IDs")
        for garment in garments:
            identifier(garment, "invalid garment ID")
        if "footwear_pair" in domains:
            need(len(garments) == 2 and row.get("pair_truth") == "confirmed_matching_pair", "a footwear pair needs two distinct verified pieces")
        if "footwear_pair" not in domains:
            need(row.get("pair_truth") in {"not_applicable", "confirmed_not_matching"}, "single or negative cannot claim pair truth")
        need(row.get("mask_kind") in MASKS, "unsupported reference mask kind")
        if "translucent" in domains:
            need(row["mask_kind"] in {"tri_state", "alpha"}, "translucent data needs unknown edges or measured alpha")
        for key in ("width", "height"):
            need(type(row.get(key)) is int and 0 < row[key] <= 16000, "invalid reference frame dimension")
        need(row["width"] * row["height"] <= 50_000_000, "reference raster too large")
        need(row.get("photo_orientation") in range(1, 9) and type(row["photo_orientation"]) is int, "invalid EXIF orientation")
        need(row.get("reference_frame") == "upright_full_image", "reference is not full-image aligned")
        for key in ("category", "subtype", "primary_color"):
            identifier(row.get(key), f"invalid {key}")
        secondary = row.get("secondary_colors")
        need(secondary is None or (isinstance(secondary, list) and not any(not isinstance(x,str) or not ID.fullmatch(x) for x in secondary) and len(secondary) == len(set(secondary))), "invalid secondary set")
        verify_asset(row["original"], root)
        h = row["original"]["sha256"]
        need(h not in original_hashes and h not in deny, "duplicate original or known development photo")
        original_hashes.add(h)
        mask = verify_asset(row["mask"], root)
        need(row["mask"]["sha256"] != h, "reference is identical to photo")
        verify_mask(mask, row)
        keys = [("household", row["household_id"]), ("session", row["session_id"]),
                ("duplicate", row["duplicate_cluster"]), ("source_item", row["source_item_id"])]
        keys += [("garment", garment) for garment in garments]
        for key in keys:
            need(split_index.get(key, split) == split, f"{key[0]} leakage across splits")
            split_index[key] = split
        if source == "consented_household":
            counts[split].update(domains)
            household_sets[split].add(row["household_id"])
    calculated = sealed_partition(rows, data["split_salt_id"])
    need(all(row["split"] == calculated[row["sample_id"]] for row in rows), "split differs from deterministic committed partition")
    if enforce_targets:
        minimums = {"calibration": {"household": 40, "bedding": 10, "footwear_pair": 10, "translucent": 10},
                    "holdout": {"household": 60, "bedding": 15, "footwear_pair": 15, "translucent": 15}}
        for split, values in minimums.items():
            need(len(household_sets[split]) >= 5, f"{split}: fewer than five distinct households")
            for domain, minimum in values.items():
                need(counts[split][domain] >= minimum, f"{split}: quota not met for {domain}")
    return {"purpose": data["purpose"],
            "counts": {split: dict(counts[split]) for split in sorted(SPLITS)},
            "households": {split: len(household_sets[split]) for split in sorted(SPLITS)},
            "quota_checked": enforce_targets}

def write_commitment(data, manifest, denylist, summary):
    canonical = json.dumps(data, sort_keys=True, ensure_ascii=False, separators=(",", ":"), allow_nan=False).encode()
    return {"corpus_id": data["corpus_id"], "canonical_manifest_sha256": hashlib.sha256(canonical).hexdigest(),
            "intake_file_sha256": sha_file(manifest), "denylist_sha256": sha_file(denylist) if denylist else None,
            **summary}

def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("--asset-root", required=True, type=Path)
    parser.add_argument("--dev-denylist", type=Path, help="One SHA-256 per line for the sealed development fixture originals.")
    parser.add_argument("--enforce-targets", action="store_true", help="Enforce proposed WearThis product quotas; never accepts synthetic inputs.")
    args = parser.parse_args(argv)
    try:
        with args.manifest.open(encoding="utf-8") as file:
            data = json.load(file)
        deny = set(args.dev_denylist.read_text().split()) if args.dev_denylist else set()
        result = validate(data, args.asset_root.resolve(strict=True), deny, args.enforce_targets)
        print(json.dumps(write_commitment(data, args.manifest, args.dev_denylist, result), sort_keys=True))
    except (OSError, ValueError, KeyError, TypeError) as err:
        print("INTAKE_REJECTED:", err, file=sys.stderr)
        return 2
    return 0

if __name__ == "__main__":
    sys.exit(main())
