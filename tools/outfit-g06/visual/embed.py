"""Extract and cache frozen Marqo features for an explicit photo inventory."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import time

from PIL import Image, ImageOps
import torch
from torch.nn.functional import normalize


def load_marqo(folder, device):
    import open_clip
    from safetensors.torch import load_file

    cfg = json.loads((folder / "open_clip_config.json").read_text())
    parameters = dict(cfg["model_cfg"])
    parameters.pop("custom_text")
    model = open_clip.CustomTextCLIP(**parameters).eval()
    checkpoint = load_file(str(folder / "model.safetensors"))
    model.load_state_dict({k.removeprefix("model."): v for k, v in checkpoint.items()}, strict=True)
    preprocess = open_clip.transform.image_transform_v2(
        open_clip.transform.PreprocessCfg(size=224, **cfg["preprocess_cfg"]), is_train=False)
    return model.visual.to(device).eval(), preprocess


def receipts(path):
    if not path.is_file():
        return []
    with path.open() as stream:
        return [json.loads(line) for line in stream if line.endswith("\n")]


@torch.inference_mode()
def encode_rows(rows, images, destination, weights, batch, device, model=None):
    if model is None:
        model = load_marqo(weights, device)
    vision, preprocess = model

    def load(row):
        with Image.open(images / row["photo"]) as original:
            return preprocess(ImageOps.exif_transpose(original).convert("RGB"))

    destination.mkdir(mode=0o700, exist_ok=True)
    with ThreadPoolExecutor(4) as pool:
        for i in range(0, len(rows), batch):
            chunk = rows[i:i + batch]
            data = torch.stack(list(pool.map(load, chunk))).to(device)
            vectors = normalize(vision(data).float(), dim=-1).cpu()
            if vectors.shape != (len(chunk), 768) or not torch.isfinite(vectors).all():
                raise ValueError("Invalid Marqo embedding")
            saved = {"ids": [x["id"] for x in chunk], "sha256": [x["sha256"] for x in chunk], "vectors": vectors}
            signature = hashlib.sha256(json.dumps(list(zip(saved["ids"], saved["sha256"]))).encode()).hexdigest()
            final = destination / (signature + ".pt")
            temporary = final.with_suffix(".tmp")
            torch.save(saved, temporary)
            temporary.replace(final)


def cached(cache):
    lookup = {}
    for path in sorted(cache.glob("*.pt")):
        row = torch.load(path, weights_only=True, map_location="cpu")
        for code, sha, vector in zip(row["ids"], row["sha256"], row["vectors"], strict=True):
            lookup[code, sha] = vector
    return lookup


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--data", type=Path, required=True)
    parser.add_argument("--weights", type=Path, required=True)
    parser.add_argument("--manifest", type=Path)
    parser.add_argument("--batch", type=int, default=32)
    parser.add_argument("--device", default="mps" if torch.backends.mps.is_available() else "cpu")
    args = parser.parse_args()
    torch.set_num_threads(3)
    cache = args.data / "marqo"
    inputs = args.manifest or args.data / "photos.private.jsonl"
    expected = len(json.loads((args.data / "plan.private.json").read_text())["products"]) if not args.manifest else None
    model = load_marqo(args.weights, args.device)
    current = set(cached(cache))
    while True:
        rows = receipts(inputs)
        pending = [x for x in rows if x["status"] == "ok" and (x["id"], x["sha256"]) not in current]
        finished = expected is None or len(rows) == expected
        if pending and (len(pending) >= args.batch or finished):
            encode_rows(pending, args.data / "photos", cache, args.weights, args.batch, args.device, model)
            current.update((x["id"], x["sha256"]) for x in pending)
            print("embedded", len(current), "receipts", len(rows), flush=True)
        if finished:
            break
        time.sleep(8)


if __name__ == "__main__":
    main()
