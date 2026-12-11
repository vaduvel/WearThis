"""Audit visual duplicate groups and freeze shared, photograph-complete splits."""
import argparse
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import sys

import numpy as np
from PIL import Image, ImageOps
import torch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "metadata"))
from prepare import ROLES, feature_tokens, normalize, pack, role
from embed import cached, receipts

DCT = np.cos(np.pi / 32 * (np.arange(32) + .5)[None, :] * np.arange(8)[:, None])
BANDS = ((0, 11), (11, 11), (22, 11), (33, 11), (44, 10), (54, 10))


def bits(values):
    return int.from_bytes(np.packbits(values.flatten()).tobytes(), "big")


def fingerprint(path):
    with Image.open(path) as original:
        image = ImageOps.exif_transpose(original).convert("RGB")
        image.thumbnail((256, 256), Image.Resampling.LANCZOS)
        aligned = ImageOps.fit(image, (64, 64), Image.Resampling.LANCZOS)
        pixels = np.asarray(aligned, dtype=np.int16)
        small = image.resize((32, 32), Image.Resampling.LANCZOS)
        gray = small.convert("L")
        luma = np.asarray(gray, dtype=np.float64)
        coefficients = DCT @ luma @ DCT.T
        perceptual = bits(coefficients > np.median(coefficients.flat[1:]))
        detail = np.asarray(gray.resize((9, 8), Image.Resampling.LANCZOS))
        difference = bits(detail[:, 1:] > detail[:, :-1])
        color = np.asarray(small, dtype=np.float64).mean(axis=(0, 1))
        pixel = hashlib.sha256(image.size[0].to_bytes(4, "big") + image.tobytes()).hexdigest()
    return perceptual, difference, color, pixel, pixels


class Groups:
    def __init__(self, names):
        self.parents = {key: key for key in names}

    def root(self, key):
        while self.parents[key] != key:
            self.parents[key] = self.parents[self.parents[key]]
            key = self.parents[key]
        return key

    def join(self, a, b):
        a, b = sorted((self.root(a), self.root(b)))
        self.parents[b] = a


def agrees_in_foreground(first, second):
    foreground = (first.min(-1) < 213) | (second.min(-1) < 213)
    return bool(foreground.any() and np.abs(first - second)[foreground].mean() <= 16)


def visual_groups(data, rows, audit_path, embeddings):
    inventory = {row["id"]: row for row in rows}
    keys = sorted(inventory)
    groups = Groups(keys)
    index, content = defaultdict(list), {}
    exact, near = 0, 0
    with ThreadPoolExecutor(5) as pool, audit_path.open("x") as stream:
        hashes = {}
        sources = (data / "photos" / inventory[key]["photo"] for key in keys)
        for key, (phash, dhash, color, pixel, pixels) in zip(keys, pool.map(fingerprint, sources), strict=True):
            for digest in (inventory[key]["sha256"], pixel):
                if digest in content and groups.root(key) != groups.root(content[digest]):
                    other = content[digest]
                    groups.join(key, other)
                    stream.write(json.dumps({"a": key, "b": other, "check": "exact"}) + "\n")
                    exact += 1
                content.setdefault(digest, key)
            bands = [(n, (phash >> shift) & ((1 << width) - 1)) for n, (shift, width) in enumerate(BANDS)]
            adjacent = {previous for band in bands for previous in index[band]}
            for other in sorted(adjacent):
                old_p, old_d, old_color, old_pixels = hashes[other]
                distance = (phash ^ old_p).bit_count()
                if distance > 5 or (dhash ^ old_d).bit_count() > 7 or np.max(np.abs(color - old_color)) > 9:
                    continue
                similarity = float(embeddings[key] @ embeddings[other])
                if similarity < .975 or not agrees_in_foreground(pixels, old_pixels):
                    continue
                if groups.root(key) != groups.root(other):
                    groups.join(key, other)
                    stream.write(json.dumps({"a": key, "b": other, "check": "near", "phash_distance": distance,
                                             "cosine": similarity}) + "\n")
                    near += 1
            hashes[key] = phash, dhash, color, pixels
            for band in bands:
                index[band].append(key)
    return {code: groups.root(code) for code in keys}, {"exact_group_links": exact, "near_group_links": near}


def metadata_key(row):
    return tuple(normalize(row[k]) for k in ("type", "name", "color"))


def audit_rows(data, output, plan, primary, extra, cache):
    inventory = {row["id"]: row for row in primary + extra if row["status"] == "ok"}
    images = plan["products"] | plan.get("wardrobe", {})
    embeddings = {k: cache[k, row["sha256"]].numpy() for k, row in inventory.items()}
    groups, stats = visual_groups(data, list(inventory.values()), output / "duplicates.private.jsonl", embeddings)
    banned_metadata = {metadata_key(images[i]) for i in plan["upstream_test_products"]}
    reserved_test = {groups[i] for i in plan["upstream_test_products"] if i in groups}
    selected = {}
    split_stats = {}
    blocked = set()
    for part in ("test", "validation", "train"):
        closure = set()
        rejected = Counter()
        seen = set()
        kept = []
        forbidden = reserved_test | blocked if part != "test" else set()
        for row in plan["outfits"][part]:
            codes = row["items"]
            if any(code not in inventory for code in codes):
                rejected["missing_photo"] += 1
                continue
            signature = frozenset(groups[i] for i in codes)
            if signature & forbidden:
                rejected["photo_overlap_with_reserved_split"] += 1
                continue
            if len(signature) != len(codes):
                rejected["repeated_photo_in_outfit"] += 1
                continue
            if signature in seen:
                rejected["repeated_outfit_visual_signature"] += 1
                continue
            kept.append(row)
            seen.add(signature)
            closure.update(signature)
        picked = {code for row in kept for code in row["items"]}
        if part != "test":
            assert not ({metadata_key(images[i]) for i in picked} & banned_metadata)
            banned_metadata.update(metadata_key(images[i]) for i in picked)
        assert not closure & forbidden
        blocked.update(closure)
        selected[part] = kept
        split_stats[part] = {"planned": len(plan["outfits"][part]), "usable": len(kept), "products": len(picked),
                             "excluded": dict(rejected)}
    wardrobe = {}
    groups_used = set()
    for code, row in plan.get("wardrobe", {}).items():
        if code in groups and groups[code] not in blocked | reserved_test | groups_used and metadata_key(row) not in banned_metadata:
            wardrobe[code] = row
            groups_used.add(groups[code])
    return selected, wardrobe, inventory, groups, stats | {"splits": split_stats, "wardrobe_products": len(wardrobe),
                                                           "photos_checked": len(inventory)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--data", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    args.output.mkdir(mode=0o700, parents=True, exist_ok=False)
    plan = json.loads((args.data / "plan.private.json").read_text())
    wardrobe_path = args.data / "wardrobe.private.json"
    if wardrobe_path.exists():
        plan["wardrobe"] = json.loads(wardrobe_path.read_text())
    primary = receipts(args.data / "photos.private.jsonl")
    if len(primary) != len(plan["products"]) or {r["id"] for r in primary} != plan["products"].keys():
        raise ValueError("The complete photo inventory is required before freezing the partitions.")
    extras = receipts(args.data / "wardrobe_photos.private.jsonl")
    embeddings = cached(args.data / "marqo")
    splits, wardrobe, inventory, groups, stats = audit_rows(args.data, args.output, plan, primary, extras, embeddings)
    images = plan["products"] | wardrobe
    codes = sorted({i for rows in splits.values() for row in rows for i in row["items"]} | wardrobe.keys())
    ids = {code: index for index, code in enumerate(codes, 1)}
    visual = torch.stack([torch.zeros(768)] + [embeddings[k, inventory[k]["sha256"]] for k in codes]).numpy()
    tokens = np.array([[0] * len(feature_tokens(images[codes[0]]))] + [feature_tokens(images[k]) for k in codes],
                      dtype=np.int16)
    roles = np.array([0] + [ROLES.index(role(images[k])) for k in codes], dtype=np.int8)
    canonical = {key: n for n, key in enumerate(sorted(set(groups.values())), 1)}
    group_ids = np.array([0] + [canonical[groups[code]] for code in codes], dtype=np.int32)
    np.savez_compressed(args.output / "catalog.npz", tokens=tokens, visual=visual, roles=roles, groups=group_ids)
    packed = {key: pack(rows, ids, args.output, key) for key, rows in splits.items()}
    manifest = stats | {"training_inputs": packed, "photo_statuses": dict(Counter(r["status"] for r in primary)),
                        "photo_bytes": sum(x.get("bytes", 0) for x in primary),
                        "photo_manifest_sha256": hashlib.file_digest((args.data / "photos.private.jsonl").open("rb"), "sha256").hexdigest(),
                        "checked_cross_split_visual_overlap": 0}
    (args.output / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    private = {"product_index": ids, "outfits": splits, "photos": {k: inventory[k] for k in codes},
               "wardrobe": wardrobe, "visual_groups": groups}
    (args.output / "identities.private.json").write_text(json.dumps(private, separators=(",", ":")) + "\n")
    print(json.dumps(manifest, indent=2), flush=True)


if __name__ == "__main__":
    main()
