"""Plan the fixed official cohort and fetch only annotated product photos."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import hashlib
from io import BytesIO
import json
from pathlib import Path
import re
import sys
import threading
import time

from PIL import Image, ImageOps
import requests

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / "metadata"), str(ROOT / "synthesis")]
from prepare import FILES, create_look, normalize, read_checked
from split_audit import partitions

PRODUCT_PHOTO = re.compile(r"(P\d+)(?:_[a-z0-9]+)?\.jpg", re.IGNORECASE)
CDN = "https://img.mytheresa.com/512/512/66/jpeg/catalog/product"
LOCAL = threading.local()


def select(source_root, pilot, output):
    images, source = (read_checked(source_root, name) for name in FILES)
    catalog = {code: row for code, row in images.items() if row["gender"] == "women"}
    groups = {code: tuple(normalize(row[k]) for k in ("type", "name", "color")) for code, row in catalog.items()}
    official, source_test = {}, []
    for code, row in source.items():
        if row["gender"] != "women":
            continue
        if row["section"] == "test":
            match = re.match(r"^(P\d+)_", code)
            source_test.append({"items": [p for p in row["outfit"] if p in catalog],
                                "anchor": match[1] if match else None})
        if row["is_official_outfit"] and row["is_official_look"] and (look := create_look(code, row, catalog)):
            official[code] = look
    frozen = json.loads((pilot / "identities.json").read_text())["outfits"]
    train, val, _ = partitions(official.values(), source_test, [official[k] for k in frozen["validation"]],
                               groups, rebalance=True)
    test = [official[k] for k in frozen["test"]]
    splits = {"train": train, "validation": val, "test": test}
    assert [len(x) for x in splits.values()] == [8384, 400, 375]
    use = {k: sorted({i for x in rows for i in x["items"]}) for k, rows in splits.items()}
    reserved = {p for x in source_test for p in x["items"]}
    codes = sorted(set.union(*(set(v) for v in use.values()), reserved))
    plan = {"outfits": splits, "products": {k: catalog[k] for k in codes},
            "upstream_test_products": sorted(reserved), "source_checksums": FILES}
    with (output / "plan.private.json").open("x") as stream:
        json.dump(plan, stream, ensure_ascii=False, separators=(",", ":"))
    print(json.dumps({"outfits": {k: len(v) for k, v in splits.items()}, "products": {k: len(v) for k, v in use.items()},
                      "reservations": len(reserved), "unique_requested": len(codes),
                      "annotated_full_product": sum(bool(catalog[k]["images"]["product"]["full"]) for k in codes)}))


def photo_url(code, filename):
    m = PRODUCT_PHOTO.fullmatch(filename)
    if not m or m[1] != code:
        raise ValueError(f"Unexpected photo identity for {code}")
    bucket = hashlib.md5(code.encode(), usedforsecurity=False).hexdigest()[:2]
    return f"{CDN}/{bucket}/{filename}"


def photo_info(path):
    data = path.read_bytes()
    with Image.open(BytesIO(data)) as original:
        image = ImageOps.exif_transpose(original).convert("RGB")
        image.load()
        w, h = image.size
        if min(w, h) < 112 or image.getbbox() is None:
            raise ValueError("Invalid product photo")
    return {"sha256": hashlib.sha256(data).hexdigest(), "width": w, "height": h, "bytes": len(data)}


def download(item, photos):
    code, meta = item
    candidates = sorted(meta["images"]["product"]["full"], key=lambda n: (n != code + ".jpg", n))
    if not candidates:
        return {"id": code, "status": "no_product_photo"}
    if not hasattr(LOCAL, "session"):
        LOCAL.session = requests.Session()
    status = "missing"
    for filename in candidates:
        try:
            url = photo_url(code, filename)
        except ValueError:
            status = "annotation_filename_mismatch"
            continue
        final = photos / filename
        if not final.exists():
            response = None
            try:
                for attempt in range(3):
                    response = LOCAL.session.get(url, timeout=(6, 12))
                    if response.status_code not in (429, 500, 502, 503, 504):
                        break
                    delay = response.headers.get("Retry-After", "")
                    time.sleep(max(2 ** attempt, min(60, int(delay))) if delay.isdecimal() else 2 ** attempt)
                status = str(response.status_code)
                if response.status_code != 200 or not response.headers.get("Content-Type", "").startswith("image/"):
                    if status in {"401", "403", "429"}:
                        return {"id": code, "status": status}
                    continue
                staged = final.with_suffix(".tmp")
                staged.write_bytes(response.content)
                try:
                    photo_info(staged)
                    staged.replace(final)
                except (OSError, ValueError):
                    staged.unlink(missing_ok=True)
                    status = "invalid_image"
                    continue
            except requests.RequestException:
                status = "network_error"
                continue
        return {"id": code, "status": "ok", "photo": filename, "url": url, **photo_info(final)}
    return {"id": code, "status": status}


def fetch(output, workers):
    plan = json.loads((output / "plan.private.json").read_text())
    photos = output / "photos"
    photos.mkdir(mode=0o700, exist_ok=True)
    manifest = output / "photos.private.jsonl"
    counts = Counter()
    done = set()
    if manifest.exists():
        with manifest.open() as stream:
            for line in stream:
                row = json.loads(line)
                if row["id"] in done:
                    raise ValueError("Repeated photo receipt")
                done.add(row["id"])
                counts[row["status"]] += 1
        if not done <= plan["products"].keys():
            raise ValueError("Photo receipts do not match the cohort")
    pending = [(code, item) for code, item in plan["products"].items() if code not in done]
    with manifest.open("a") as stream, ThreadPoolExecutor(workers) as pool:
        i = len(done)
        for i, record in enumerate(pool.map(lambda item: download(item, photos), pending), len(done) + 1):
            counts[record["status"]] += 1
            stream.write(json.dumps(record) + "\n")
            if i % 500 == 0:
                stream.flush()
                print(i, dict(counts), flush=True)
        print(i, dict(counts), flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path)
    parser.add_argument("--pilot", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--workers", type=int, default=8)
    parser.add_argument("--fetch", action="store_true")
    args = parser.parse_args()
    args.output.mkdir(mode=0o700, parents=True, exist_ok=True)
    if args.source and args.pilot:
        select(args.source, args.pilot, args.output)
    if args.fetch:
        fetch(args.output, args.workers)


if __name__ == "__main__":
    main()
