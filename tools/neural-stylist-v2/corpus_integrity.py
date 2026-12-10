"""Identity-only audit for neural training cohorts. No label enters a feature vector."""
import hashlib
import math
import struct

FIT = {"train", "validation"}
GUARDED = FIT | {"test"}
HISTORICAL = {"historical_test", "test_historical", "historical", "regression"}


def vector_digest(vector):
    """Detect exact model-visible normalized FLOAT32 vector reuse across IDs.

    This is not a perceptual-near-duplicate check or proof of image provenance.
    Invalid vectors are left for the feature encoder to reject.
    """
    if not isinstance(vector, list) or len(vector) != 768:
        return None
    if not all(type(v) in (float, int) and math.isfinite(v) for v in vector):
        return None
    try:
        norm = math.sqrt(sum(v * v for v in vector))
        if not math.isfinite(norm) or norm <= 0:
            return None
        data = struct.pack("<768f", *(v / norm for v in vector))
    except (OverflowError, struct.error):
        return None
    return hashlib.sha256(data).hexdigest()


def item_rows(row):
    for side in ("a", "b"):
        data = row.get(side, [])
        yield from data.get("items", []) if isinstance(data, dict) else data


def identities(row, cache):
    if row.get("group"):
        yield "source_group", row["group"]
    audit = row.get("audit") or {}
    if audit.get("evidence_group_id"):
        # Raw lesson IDs are often reused by distinct library authors.
        source = audit.get("source") or row.get("group")
        yield "evidence_group", (source, audit["evidence_group_id"])
    for item in item_rows(row):
        if item.get("id"):
            yield "garment", item["id"]
        for field in ("photo_sha256", "sha256", "embedding_input_sha256"):
            if item.get(field):
                yield "image_hash", item[field]
        vector = item.get("embedding")
        if isinstance(vector, list):
            # Include vector values in the cache key, never trust garment ID alone.
            key = tuple(vector) if all(type(v) in (float, int) for v in vector) else None
            if key is not None:
                if key not in cache:
                    cache[key] = vector_digest(vector)
                if cache[key]:
                    yield "normalized_vector", cache[key]


def assert_partition_integrity(records):
    records = list(records)
    claims, cache = {}, {}
    for row in records:
        split = row["split"]
        if split not in GUARDED:
            continue
        for key in identities(row, cache):
            previous = claims.setdefault(key, split)
            if previous != split:
                raise ValueError(f"{key[0]} crosses {previous} and {split}")
    for row in records:
        if row["split"] in HISTORICAL:
            for key in identities(row, cache):
                if claims.get(key) in FIT:
                    raise ValueError(f"historical {key[0]} overlaps training or validation")
    return {"guarded_normalized_vectors": sum(k[0] == "normalized_vector" for k in claims),
            "guarded_evidence_groups": sum(k[0] == "evidence_group" for k in claims)}


def assert_stage_integrity(pretraining, main):
    cache = {}
    pre = {key for row in pretraining for key in identities(row, cache)}
    for row in main:
        if row["split"] in GUARDED | HISTORICAL:
            for key in identities(row, cache):
                if key in pre:
                    raise ValueError(f"pretraining {key[0]} overlaps the main corpus")
