"""Train a tiny visual attribute suggestion bank on pinned Marqo embeddings.

Input JSONL: garment_id, source_group, photo_sha256, split (train/validation/test),
image_origin, encoder_contract, embedding, attributes={field:{value,source}}.
Validation/test labels must be explicitly human-reviewed real photos. Synthetic
teacher labels are training only. No garment ID, source or label enters a vector.
"""
import argparse
import hashlib
import json
from pathlib import Path
import numpy as np

CONTRACT = "c56244cc94f92419e8369fa71efdaf403b124ce8|bb462328dbeaf8d162fb62b7ced120548ada28e2e3ee34269d7e0376280e1d6c|preparedOpaqueJPEG|marqo-squash-bicubic-normalized-r1"
FIELDS = ("neckline", "collar", "sleeve_length", "sleeve_construction", "closure", "button_configuration",
          "hem_shape", "opening", "shoulder_construction", "length", "silhouette", "leg_cut", "fabric",
          "surface_texture", "material_appearance", "pattern", "heel_shape", "toe_shape", "shaft_height")
HUMAN = {"user_confirmed", "verified_manual", "verified_measurement"}
TEACHER = HUMAN | {"synthetic_ai_teacher"}


def load_rows(paths, allowed):
    seen_ids, seen_hashes, groups = set(), set(), {}
    result = []
    for path in paths:
        for line in Path(path).read_text().splitlines():
            if not line.strip():
                continue
            row = json.loads(line)
            ident, photo, group, split = (row[k] for k in ("garment_id", "photo_sha256", "source_group", "split"))
            if not all(isinstance(s, str) and s.strip() for s in (ident, photo, group)) or len(photo) != 64 or any(c not in "0123456789abcdef" for c in photo):
                raise ValueError("Invalid garment identity/photo hash")
            if ident in seen_ids or photo in seen_hashes:
                raise ValueError("Repeated garment or image; deduplicate before training")
            if split not in ("train", "validation", "test") or groups.setdefault(group, split) != split:
                raise ValueError("Source groups must remain in one partition")
            if row.get("encoder_contract") != CONTRACT:
                raise ValueError("Unverified or incompatible encoder contract")
            x = np.asarray(row["embedding"], dtype=np.float64)
            if x.shape != (768,) or not np.isfinite(x).all() or abs(np.linalg.norm(x) - 1) > .02:
                raise ValueError("Invalid pinned embedding")
            seen_ids.add(ident); seen_hashes.add(photo)
            if split != "train" and row.get("image_origin") != "real_photo":
                raise ValueError("Evaluation requires real photos, not synthetic data")
            labels = {}
            for field, evidence in row.get("attributes", {}).items():
                if field not in allowed or not isinstance(evidence, dict):
                    continue
                if evidence.get("source") not in (TEACHER if split == "train" else HUMAN):
                    continue
                if evidence.get("value") in allowed[field]:
                    labels[field] = evidence["value"]
            result.append((split, x / np.linalg.norm(x), labels))
    return result


def train(rows, allowed, min_train=12, min_validation=8, precision=.85):
    heads, report = [], {}
    for field in sorted(allowed):
        samples = {split: [(x, labels[field]) for s, x, labels in rows if s == split and field in labels]
                   for split in ("train", "validation", "test")}
        classes = sorted({label for _, label in samples["train"]})
        if len(classes) < 2 or any(sum(y == c for _, y in samples["train"]) < min_train for c in classes):
            report[field] = {"status": "insufficient_training", "classes": classes}; continue
        # All observed classes in held-out validation must have support. No silent dropping of negative classes.
        if set(y for _, y in samples["validation"]) != set(classes) or any(sum(y == c for _, y in samples["validation"]) < min_validation for c in classes):
            report[field] = {"status": "insufficient_real_validation", "classes": classes}; continue
        vectors = np.stack([np.mean([x for x, y in samples["train"] if y == c], axis=0) for c in classes])
        norms = np.linalg.norm(vectors, axis=1)
        if not np.isfinite(norms).all() or (norms <= 1e-8).any():
            report[field] = {"status": "degenerate_centroid"}; continue
        vectors /= norms[:, None]
        def predictions(data):
            out = []
            for x, truth in data:
                scores = vectors @ x
                order = np.argsort(-scores, kind="stable")
                out.append((classes[order[0]], truth, float(scores[order[0]] - scores[order[1]])))
            return out
        val = predictions(samples["validation"])
        thresholds = {}
        for label in classes:
            predicted = [(truth, margin) for pred, truth, margin in val if pred == label]
            for threshold in sorted({max(.001, m) for _, m in predicted}):
                chosen = [truth for truth, margin in predicted if margin >= threshold]
                if len(chosen) >= min_validation and sum(y == label for y in chosen) / len(chosen) >= precision:
                    thresholds[label] = threshold; break
        def metrics(data):
            candidates = predictions(data)
            selected = [(p, y) for p, y, m in candidates if p in thresholds and m >= thresholds[p]]
            return {"total": len(candidates), "accepted": len(selected), "correct": sum(p == y for p, y in selected)}
        report[field] = {"status": "candidate" if thresholds else "abstains", "classes": classes,
                         "validation": metrics(samples["validation"]), "test": metrics(samples["test"]),
                         "thresholds": thresholds}
        if thresholds:
            heads.append({"field": field, "classes": [{"label": c, "vector": vectors[i].tolist(),
                          "margin": thresholds.get(c)} for i, c in enumerate(classes)]})
    return heads, report


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--data", type=Path, action="append", required=True)
    p.add_argument("--ontology", type=Path, required=True)
    p.add_argument("--out", type=Path, required=True)
    a = p.parse_args()
    ontology = a.ontology.read_bytes()
    allowed = {x["id"]: set(x["values"]) for x in json.loads(ontology)["attributes"] if x["id"] in FIELDS and x["kind"] == "choice"}
    rows = load_rows(a.data, allowed)
    heads, report = train(rows, allowed)
    a.out.mkdir(parents=True, exist_ok=True)
    (a.out / "attribute_metrics.json").write_text(json.dumps({"fields": report, "rows": len(rows), "heads": len(heads)}, indent=2) + "\n")
    # No stale bank left behind when a subsequent evaluation fails.
    bank = a.out / "MarqoAttributeHeads.json"
    receipt = a.out / "MarqoAttributeHeads.sha256"
    for file in (bank, receipt):
        file.unlink(missing_ok=True)
    if heads:
        data = json.dumps({"schema": "wearthis-attribute-heads-v1", "encoderContract": CONTRACT,
                           "ontologySHA256": hashlib.sha256(ontology).hexdigest(), "heads": heads}, separators=(",", ":"), allow_nan=False).encode()
        bank.write_bytes(data); receipt.write_text(hashlib.sha256(data).hexdigest() + "\n")
    print(json.dumps({"rows": len(rows), "candidate_heads": len(heads), "production_ready": False}))


if __name__ == "__main__":
    main()
