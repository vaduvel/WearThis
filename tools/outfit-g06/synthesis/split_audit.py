"""Measure possible official-train recovery without writing a new corpus."""
import argparse
from collections import Counter
import json
from pathlib import Path
import re
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "metadata"))
from prepare import FILES, create_look, deduplicate, group_ids, normalize, read_checked, role


def coverage(rows, item_roles):
    items = {item for row in rows for item in row["items"]}
    return {"products": len(items),
            "garment_roles": dict(sorted(Counter(item_roles[item] for item in items).items())),
            "outfits_with_layer_pairs": sum(bool(row["layers"]) for row in rows),
            "layer_pairs": sum(len(row["layers"]) for row in rows),
            "outfits_with_wearing_actions": sum(bool(row["techniques"]) for row in rows),
            "wearing_actions": sum(len(row["techniques"]) for row in rows),
            "context_label_counts": [sum(row["context"][i] for row in rows)
                                     for i in range(len(rows[0]["context"]))]}


def partitions(looks, upstream_test, fixed_validation, groups, rebalance=False):
    reserved = set().union(*(group_ids(row, groups) for row in upstream_test))
    test_anchors = {row["anchor"] for row in upstream_test if row["anchor"]}
    target = [row for row in looks if row["section"] == "train"]
    clean = [row for row in target if reserved.isdisjoint(group_ids(row, groups)) and row["anchor"] not in test_anchors]
    counts = Counter(key for row in clean for key in group_ids(row, groups))
    validation = fixed_validation
    if rebalance:
        # Keep the original validation size and coverage across coarse
        # context labels while choosing lower-overlap garments from train.
        bucket = lambda row: (tuple(row["context"][:4]), tuple(row["context"][4:14]).index(1))
        quota = Counter(bucket(row) for row in validation)
        candidates = sorted(clean, key=lambda row: (
            sum(counts[g] for g in group_ids(row, groups)), row["id"]))
        validation = []
        seen = set()
        for row in candidates:
            key = bucket(row)
            sig = frozenset(group_ids(row, groups))
            if quota[key] and sig not in seen:
                validation.append(row)
                quota[key] -= 1
                seen.add(sig)
        if sum(quota.values()):
            raise ValueError(f"Unable to preserve stratum counts: {sum(quota.values())}")
    val_items = set().union(*(group_ids(row, groups) for row in validation))
    val_anchors = {row["anchor"] for row in validation if row["anchor"]}
    candidates = [row for row in clean if val_items.isdisjoint(group_ids(row, groups)) and row["anchor"] not in val_anchors]
    final = deduplicate(candidates, groups)
    assert all(reserved.isdisjoint(group_ids(row, groups)) and val_items.isdisjoint(group_ids(row, groups)) for row in final)
    assert len(validation) == len(fixed_validation)
    assert val_items.isdisjoint(reserved) and val_anchors.isdisjoint(test_anchors)
    return final, validation, (len(target), len(clean), len(candidates))


def compute(looks, upstream_test, fixed_validation, groups, item_roles, rebalance=False):
    final, validation, (initial, after_test, after_validation) = partitions(
        looks, upstream_test, fixed_validation, groups, rebalance)
    reserved = set().union(*(group_ids(row, groups) for row in upstream_test))
    val_items = set().union(*(group_ids(row, groups) for row in validation))
    return {"initial": initial, "after_test_quarantine": after_test,
            "after_validation_quarantine": after_validation, "after_dedup": len(final),
            "validation": len(validation), "validation_metadata_groups": len(val_items),
            "validation_with_source_test_metadata_overlap": sum(not reserved.isdisjoint(group_ids(row, groups))
                                                                 for row in validation),
            "train_coverage": coverage(final, item_roles),
            "validation_coverage": coverage(validation, item_roles)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, required=True)
    parser.add_argument("--pilot", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    images, source = (read_checked(args.source, name) for name in FILES)
    catalog = {k: row for k, row in images.items() if row["gender"] == "women"}
    item_roles = {code: role(row) for code, row in catalog.items()}
    names = {code: (normalize(row["type"]), normalize(row["name"]), normalize(row["color"]))
             for code, row in catalog.items()}
    detailed = {code: names[code] + (tuple(sorted(normalize(x) for x in row["features"])),)
                for code, row in catalog.items()}
    official = {}
    test = []
    for key, row in source.items():
        if row["gender"] != "women":
            continue
        if row["section"] == "test":
            match = re.match(r"^(P\d+)_", key)
            test.append({"items": [code for code in row["outfit"] if code in catalog],
                         "anchor": match[1] if match else None})
        if row["is_official_outfit"] and row["is_official_look"] and (look := create_look(key, row, catalog)):
            official[key] = look
    frozen = json.loads((args.pilot / "identities.json").read_text())["outfits"]
    validation = [official[key] for key in frozen["validation"]]
    result = {
        "original": compute(official.values(), test, validation, names, item_roles),
        "preserve_sku_guard_only_upper_bound": compute(official.values(), test, validation, {k: k for k in catalog}, item_roles),
        "finer_full_metadata_guard_frozen_validation": compute(official.values(), test, validation, detailed, item_roles),
        "original_metadata_guard_balanced_validation": compute(official.values(), test, validation, names, item_roles, rebalance=True),
    }
    assert result["original"]["after_dedup"] == len(frozen["official"])
    args.output.write_text(json.dumps(result, indent=2) + "\n")
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
