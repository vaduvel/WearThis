"""Conservative duplicate/conflict audit for training rows only.

Comparisons that become identical after encoding provide no preference gradient.
Keep raw corpora unchanged. Group identical model-visible inputs (not IDs) and
normalize A/B orientation; mask conflicting heads instead of deciding who is right.
"""
from collections import defaultdict
from copy import deepcopy
import hashlib
import json
from train import targets_for


def canon(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False)


def review_training(records, schema, encode, ignored_metadata_indices=()):
    dims = ["overall", *schema["dimensions"]]
    groups = defaultdict(list)
    result = []
    receipt = {"input_train_rows": 0, "duplicates_removed": [], "identical_input_rows": [],
               "conflicting_heads": [], "rows_without_targets": [], "output_train_rows": 0}
    for r in records:
        if r["split"] != "train":
            result.append(r)
            continue
        receipt["input_train_rows"] += 1
        data = encode(r, schema)
        y, mask, weights = targets_for(r, schema["dimensions"])

        def side_key(side):
            # Canonicalize occupied slots so item order alone cannot distinguish outfits.
            s = data[side]
            def model_metadata(values):
                values = list(values)
                for index in ignored_metadata_indices:
                    values[index] = 0.0
                return values
            # IDs are audit/partition identities, not features of OutfitRanker.
            occupied = sorted(canon([model_metadata(s["metadata"][j]), s["visual"][j], s["visual_present"][j]])
                              for j, _ in enumerate(r[side]))
            return hashlib.sha256(canon([occupied, s["context"], s["relation"]]).encode()).hexdigest()

        a, b = side_key("a"), side_key("b")
        if a == b:
            receipt["identical_input_rows"].append(r["id"])
            continue
        # A/B swaps are equivalent after inverting decisive labels.
        reverse = a > b
        if reverse:
            y = [1-v for v in y]
        groups[tuple(sorted((a, b)))].append((r, y, mask, weights, reverse))

    for entries in groups.values():
        conflict = {j for j in range(len(dims))
                    if len({y[j] for _, y, mask, _, _ in entries if mask[j]}) > 1}
        if conflict:
            receipt["conflicting_heads"].append({"ids": [e[0]["id"] for e in entries],
                                                "heads": [dims[j] for j in sorted(conflict)]})
        seen = set()
        for row, y, mask, weights, _ in entries:
            signature = tuple((y[j], weights[j]) if mask[j] and j not in conflict else (None, 0)
                              for j in range(len(dims)))
            if signature in seen:
                receipt["duplicates_removed"].append(row["id"])
                continue
            seen.add(signature)
            if not any(mask[j] and j not in conflict for j in range(len(dims))):
                receipt["rows_without_targets"].append(row["id"])
                continue
            if conflict:
                row = deepcopy(row)
                for j in conflict:
                    if j == 0:
                        row["targets"]["overall"] = None
                    else:
                        row["targets"]["dimensions"][dims[j]] = None
            result.append(row)
    receipt["output_train_rows"] = sum(r["split"] == "train" for r in result)
    return result, receipt
