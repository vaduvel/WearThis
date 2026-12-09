"""Measure real encoded coverage, explicit supervision and rejected source fields."""
from collections import Counter, defaultdict
from features import encode, feature_names


def audit_records(records, schema):
    result = {}
    groups = defaultdict(list)
    for r in records:
        groups[(r.get("audit", {}).get("source", "unknown"), r["split"])].append(r)
    for (source, split), rows in groups.items():
        known = Counter()
        targets = Counter()
        rejected = Counter()
        accepted = Counter()
        conflicts = Counter()
        dimension_groups = defaultdict(set)
        garments = {}
        evidence_groups = set()
        for row in rows:
            packed = encode(row, schema)
            evidence_groups.add(row.get("audit", {}).get("evidence_group_id") or row["group"])
            for side in ("a", "b"):
                data = packed[side]
                for domain, fields, vectors in (
                    ("item", schema["item_fields"], [v for v, m in zip(data["metadata"], data["mask"]) if m]),
                    ("context", schema["context_fields"], [data["context"]]),
                    ("relation", schema["relation_fields"], [data["relation"]])):
                    names = feature_names(fields)
                    for vector in vectors:
                        for index, name in enumerate(names):
                            if name.endswith("@known") and vector[index]:
                                known[domain + ":" + name[:-6]] += 1
                for item in row[side]:
                    garments[item["id"]] = item
                for field in ("context_migration", side + "_evidence_migration"):
                    for issue in row.get("audit", {}).get(field, {}).get("rejected", []):
                        rejected["context_or_evidence:" + str(issue.get("field") if isinstance(issue, dict) else issue)] += 1
            for dim, value in {"overall": row["targets"].get("overall"), **row["targets"].get("dimensions", {})}.items():
                if value is not None:
                    targets[dim] += 1
                    dimension_groups[dim].add(row.get("audit", {}).get("evidence_group_id") or row["group"])
        for item in garments.values():
            receipt = item.get("provenance", {}).get("attribute_migration", {})
            accepted.update(receipt.get("accepted", {}).keys())
            for issue in receipt.get("rejected", []):
                rejected[str(issue["field"]) + ":" + issue["reason"]] += 1
            for issue in receipt.get("conflicts", []):
                conflicts[issue["field"]] += 1
        result[source + "/" + split] = {
            "rows": len(rows), "distinct_garments": len(garments),
            "garments_with_embeddings": sum("embedding" in i for i in garments.values()),
            "evidence_groups": len(evidence_groups),
            "known_encoded_occurrences": dict(known),
            "accepted_attributes_by_distinct_garment": dict(accepted),
            "rejected_source_fields": dict(rejected),
            "conflicting_source_fields": dict(conflicts),
            "target_counts": {d: targets[d] for d in ["overall", *schema["dimensions"]]},
            "target_evidence_groups": {d: len(dimension_groups[d]) for d in ["overall", *schema["dimensions"]]},
        }
    return result


if __name__ == "__main__":
    import argparse
    import json
    from pathlib import Path
    from features import load_schema
    from train import read_rows, check_partitions
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--dataset", type=Path, action="append", required=True)
    p.add_argument("--out", type=Path, required=True)
    a = p.parse_args()
    records = [r for f in a.dataset for r in read_rows(f)]
    check_partitions(records)
    a.out.write_text(json.dumps(audit_records(records, load_schema()), indent=2) + "\n")
