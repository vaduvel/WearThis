"""Import original Academy/Visual Library records without inventing image evidence."""
from pathlib import Path
import math
import hashlib

from data_contract import normalize_attrs, normalize_state, normalize_evidence


def safe_path(root, relative):
    path = (root / relative).resolve()
    if not path.is_relative_to(root.resolve()) or not path.is_file():
        raise ValueError(f"Missing or unsafe asset path: {relative}")
    return path


def unique(rows, field):
    result = {}
    for row in rows:
        ident = row[field]
        if not isinstance(ident, str) or not ident or ident in result:
            raise ValueError(f"Invalid or duplicate {field}: {ident}")
        result[ident] = row
    return result


def import_library(root, cache_paths=()):
    # Import lazily to avoid a circular import when used by migrate.py.
    from migrate import SCHEMA, FIELDS, TYPES, COLORS, DIMS, rows, asset, pair, item, vote, digest, caches
    root = Path(root)
    garments = unique(rows(root / "garments.jsonl"), "garment_id")
    outfits = unique(rows(root / "outfits.jsonl"), "outfit_id")
    comparisons = unique(rows(root / "comparisons.jsonl"), "comparison_id")
    vectors = caches(*cache_paths) if cache_paths else {}
    group = "library:" + hashlib.sha256("\n".join(sorted(garments)).encode()).hexdigest()[:20]
    assets = {}
    for ident, g in garments.items():
        features, receipt = normalize_attrs(g, FIELDS, TYPES, COLORS)
        # Source identities and raw attributes are retained in audit only.
        x = asset(ident, features, group, origin={"source_manifest": g})
        x["provenance"]["attribute_migration"] = receipt
        if str(g.get("image_origin") or "").startswith("synthetic") or g.get("origin") == "synthetic_ai_teacher":
            x["provenance_kind"] = "declared_synthetic"
        elif not g.get("image_path"):
            x.pop("provenance_kind", None)
        if g.get("image_path"):
            path = safe_path(root, g["image_path"])
            sha = digest(path)
            if g.get("image_sha256") and g["image_sha256"] != sha:
                raise ValueError(f"Image hash mismatch: {ident}")
            x["photo_sha256"] = sha
            x["provenance"]["image_path"] = str(path)
        if ident in vectors:
            v = vectors[ident]
            # Require the actual encoder input, pinned extraction receipt and matching image.
            # The cache contract is documented; old generic caches are NOT silently accepted.
            if not g.get("image_path") or v.get("source_photo_sha256") != x.get("photo_sha256"):
                raise ValueError(f"Cache source identity mismatch: {ident}")
            if (v.get("encoder_revision") != SCHEMA["marqo"]["revision"]
                    or v.get("preprocessing_revision") != SCHEMA["marqo"]["preproc_contract"]
                    or v.get("coreml_weight_sha256") != SCHEMA["marqo"]["coreml_weight_sha256"]):
                raise ValueError(f"Cache model or preprocessing revision mismatch: {ident}")
            inp = safe_path(root, v["encoder_input_path"])
            if digest(inp) != v.get("sha256"):
                raise ValueError(f"Encoder input hash mismatch: {ident}")
            x["embedding_input_sha256"] = v["sha256"]
            x["embedding"] = v["values"]
            x["provenance"]["encoder_revision"] = v["encoder_revision"]
            x["provenance"]["preprocessing_revision"] = v["preprocessing_revision"]
        assets[ident] = x

    def side(o):
        result = []
        for g in o["items"]:
            state, receipt = normalize_state(g, FIELDS)
            x = item(assets, g["garment_id"], g["role"], state)
            x["provenance"]["state_migration"] = receipt
            result.append(x)
        if not 1 <= len(result) <= SCHEMA["slots"] or len({i["id"] for i in result}) != len(result):
            raise ValueError(f"Invalid outfit slots or duplicate garments: {o['outfit_id']}")
        return result

    # Whole library is a conservative source cohort; never randomly split related outfits.
    for ident, r in comparisons.items():
        oa, ob = outfits[r["outfit_a_id"]], outfits[r["outfit_b_id"]]
        a, b = side(oa), side(ob)
        locked = (r.get("context") or {}).get("locked_garment_ids") or []
        if not all(set(locked).issubset({i["id"] for i in s}) for s in (a, b)):
            raise ValueError(f"Locked garment missing: {ident}")
        known = sum("embedding" in i for i in a + b)
        modality = "metadata_only" if not known else ("synthetic_garment_composite" if known == len(a+b) else "partial_visual")
        same = {i["id"] for i in a} == {i["id"] for i in b}
        if same and known == len(a+b):
            modality = "hypothetical_styling_state"
        labels = {k: vote(v) for k, v in (r.get("dimension_labels") or {}).items() if k in DIMS}
        origin = r.get("label_origin")
        # No human provenance inferred. Unlabeled or uncertain comparisons remain masked.
        audit = {"source": group, "original": r, "label_origin": origin,
                 "evidence_group_id": r.get("evidence_group_id"),
                 "source_outfit_ids": [oa["outfit_id"], ob["outfit_id"]],
                 "styling_state_only": same,
                 "pending_visual_assets": sum("photo_sha256" in i and "embedding" not in i for i in a+b)}
        record = pair(ident, group, "train", modality, a, b, r["context"], vote(r.get("preferred")), labels, audit)
        for tag, outfit in (("a", oa), ("b", ob)):
            if tag + "_evidence" not in r and "relation_evidence" in outfit:
                ev, receipt = normalize_evidence(outfit["relation_evidence"], SCHEMA["relation_fields"])
                record[tag + "_evidence"] = ev
                record["audit"][tag + "_evidence_migration"] = receipt
        yield record
