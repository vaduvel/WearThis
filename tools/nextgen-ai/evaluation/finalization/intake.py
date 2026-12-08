#!/usr/bin/env python3
"""Custodian-only Phase 2 manifest verification. Python 3 stdlib; no network."""
import argparse
import hashlib
import json
import re
import sys
from pathlib import Path
from collections import Counter

PRIMARY_STRATA = {
    # All rows are real household photographs. Primary strata are exclusive;
    # supplemental domain tags overlap and carry independent positivity.
    "clean_control": (8, 12),
    "clutter": (8, 12),
    "textured_bedding": (6, 9),
    "matching_footwear": (6, 9),
    "translucent_fabric": (6, 9),
    "poor_light_or_partial": (6, 9),
}
DOMAINS = {"household", "bedding", "footwear_pair", "translucent", "clean_control",
           "clutter", "poor_light", "partial", "patterned", "shoe_negative"}
TOTALS = {"calibration": 40, "holdout": 60}
DENSE_TOTALS = {"calibration": 16, "holdout": 24}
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
    return pixels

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
    need(isinstance(data, dict) and data.get("schema_version") == 2, "unsupported manifest schema")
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
        need(len(deny) == 27 and all(sha_ok(h) for h in deny), "require exactly 27 distinct verified development-original hashes")
        need(custody.get("operator_access_tested") is True, "holdout access denial must be checked")
        need(custody.get("near_duplicate_review_complete") is True, "development similarity review missing")
        for key in ("access_review_id", "near_duplicate_review_id", "consent_ledger_id"):
            identifier(custody.get(key), f"missing {key}")
        for key in ("policy_sha256", "split_plan_sha256"):
            need(sha_ok(data.get(key)), f"missing {key}")
    rows = data.get("samples")
    need(isinstance(rows, list) and rows, "empty corpus")
    ids, original_hashes, split_index = set(), set(), {}
    counts = {split: Counter() for split in SPLITS}
    household_sets = {split: set() for split in SPLITS}
    primary_counts = {split: Counter() for split in SPLITS}
    dense_counts = {split: Counter() for split in SPLITS}
    category_sets = {split: set() for split in SPLITS}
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
        if product:
            need(row.get("annotation_resolution") in {"independent_agreement", "blind_third_party_adjudication"},
                 "expected agreement or independent adjudication")
            for key in ("annotator_1_record_sha256", "annotator_2_record_sha256", "consensus_record_sha256"):
                need(sha_ok(row.get(key)), f"missing {key}")
            if row["annotation_resolution"] == "blind_third_party_adjudication":
                need(sha_ok(row.get("adjudication_record_sha256")), "missing adjudication record hash")
        need(row.get("annotation_blind") is True, "reference not declared blind")
        need(row.get("rights_status") in RIGHTS, "rights unresolved")
        source = row.get("source_type")
        need(source in {"consented_household", "public_proxy", "synthetic"}, "invalid source")
        need(not product or source == "consented_household", "proxy/synthetic cannot enter the 100-photo product manifest")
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
        for key in ("width", "height"):
            need(type(row.get(key)) is int and 0 < row[key] <= 16000, "invalid reference frame dimension")
        need(row["width"] * row["height"] <= 50_000_000, "reference raster too large")
        need(row.get("photo_orientation") in range(1, 9) and type(row["photo_orientation"]) is int, "invalid EXIF orientation")
        need(row.get("reference_frame") == "upright_full_image", "reference is not full-image aligned")
        for key in ("category", "subtype", "primary_color"):
            identifier(row.get(key), f"invalid {key}")
            need(not product or row[key] not in {"unknown","unresolved","unscorable","not_applicable"}, f"missing scored ground truth for {key}")
        secondary = row.get("secondary_colors")
        need(secondary is None or (isinstance(secondary, list) and not any(not isinstance(x,str) or not ID.fullmatch(x) for x in secondary) and len(secondary) == len(set(secondary))), "invalid secondary set")
        need(not product or secondary is not None, "secondary set needs verified labels; [] means confirmed none")
        verify_asset(row["original"], root)
        h = row["original"]["sha256"]
        need(h not in original_hashes and h not in deny, "duplicate original or known development photo")
        original_hashes.add(h)
        mask_declared = row.get("mask") is not None
        if product:
            need(type(row.get("dense_subset")) is bool and row["dense_subset"] == mask_declared, "dense subset declaration/mask mismatch")
            stratum = row.get("primary_stratum")
            need(stratum in PRIMARY_STRATA, "unknown primary capture stratum")
            evidence = {
                "clean_control": {"clean_control"}, "clutter": {"clutter"},
                "textured_bedding": {"bedding"}, "matching_footwear": {"footwear_pair"},
                "translucent_fabric": {"translucent"}, "poor_light_or_partial": {"poor_light", "partial"},
            }
            need(bool(set(domains) & evidence[stratum]), "primary stratum missing corresponding positive domain")
            if "clean_control" in domains:
                need(not set(domains) & {"clutter", "bedding", "poor_light", "partial"}, "clean control has a confounding capture tag")
            if "shoe_negative" in domains:
                need(row["pair_truth"] == "confirmed_not_matching", "negative pair must be independently verified")
            primary_counts[split].update([stratum])
            if mask_declared:
                dense_counts[split].update([stratum])
            category_sets[split].add(row["category"])
        if mask_declared:
            need(row.get("mask_kind") in MASKS, "unsupported reference mask kind")
            if "translucent" in domains:
                need(row["mask_kind"] in {"tri_state", "alpha"}, "translucent data needs unknown edges or measured alpha")
            mask = verify_asset(row["mask"], root)
            need(row["mask"]["sha256"] != h, "reference is identical to photo")
            verify_mask(mask, row)
            if product and "footwear_pair" in domains:
                components = row.get("component_masks")
                need(isinstance(components,list) and len(components) == 2, "dense pair needs two instance masks")
                component_bytes = []
                for item in components:
                    need(item.get("garment_id") in garments, "pair mask garment not linked")
                    component_path = verify_asset(item.get("asset"), root)
                    component_bytes.append(verify_mask(component_path, {**row,"mask_kind":"dense_binary"}))
                need({item["garment_id"] for item in components} == set(garments), "left/right instance IDs must be different")
                need(not any(a and b for a,b in zip(*component_bytes)), "visible pair instance masks cannot overlap")
                union = verify_mask(mask, row)
                need(row["mask_kind"] == "dense_binary" and all(c == (a | b) for c,a,b in zip(union,*component_bytes)), "pair union does not match component masks")
        else:
            need(row.get("mask_kind") is None, "mask kind supplied without a mask")
        keys = [("household", row["household_id"]), ("session", row["session_id"]),
                ("duplicate", row["duplicate_cluster"]), ("source_item", row["source_item_id"])]
        keys += [("garment", garment) for garment in garments]
        for key in keys:
            need(split_index.get(key, split) == split, f"{key[0]} leakage across splits")
            split_index[key] = split
        if source == "consented_household":
            counts[split].update(domains)
            household_sets[split].add(row["household_id"])
    if product:
        split_plan = [[household, split] for split in sorted(SPLITS) for household in sorted(household_sets[split])]
        need(hashlib.sha256(json.dumps(split_plan,separators=(",",":")).encode()).hexdigest() == data["split_plan_sha256"],
            "household allocation differs from frozen split plan")
    elif not enforce_targets:
        calculated = sealed_partition(rows, data["split_salt_id"])
        need(all(row["split"] == calculated[row["sample_id"]] for row in rows), "split differs from deterministic committed synthetic partition")
    if enforce_targets:
        for index, split in enumerate(("calibration","holdout")):
            need(counts[split]["household"] == TOTALS[split], f"{split}: must contain exactly {TOTALS[split]} independently labeled household photos")
            need(len(household_sets[split]) >= 5, f"{split}: fewer than five distinct households")
            need(len(category_sets[split]) >= 5, f"{split}: fewer than five distinct product categories")
            for stratum, quotas in PRIMARY_STRATA.items():
                need(primary_counts[split][stratum] == quotas[index], f"{split}: capture plan mismatch for {stratum}")
                min_dense = (2 if index == 0 else 3)
                need(dense_counts[split][stratum] >= min_dense, f"{split}: dense subset lacks {stratum}")
            need(sum(dense_counts[split].values()) == DENSE_TOTALS[split], f"{split}: wrong dense subset denominator")
            for domain in ("shoe_negative","patterned","poor_light","partial"):
                need(counts[split][domain] >= (2 if index == 0 else 3), f"{split}: insufficient positive coverage for {domain}")
    return {"purpose": data["purpose"],
            "counts": {split: dict(counts[split]) for split in sorted(SPLITS)},
            "households": {split: len(household_sets[split]) for split in sorted(SPLITS)},
            "primary_strata": {split: dict(primary_counts[split]) for split in sorted(SPLITS)},
            "dense_strata": {split: dict(dense_counts[split]) for split in sorted(SPLITS)},
            "policy_sha256": data.get("policy_sha256"), "quota_checked": enforce_targets}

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
