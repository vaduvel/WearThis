#!/usr/bin/env python3
"""Build a research-only yellow overlay without modifying v1 or staging runtime assets."""
import argparse
import hashlib
import json
import os
import platform
import tempfile
from pathlib import Path

os.environ["HF_HUB_OFFLINE"] = "1"
os.environ["TRANSFORMERS_OFFLINE"] = "1"
os.environ["TOKENIZERS_PARALLELISM"] = "false"

REFERENCE_SHA = "54e87cc3764ac391bdcd8c1ceca9823f324c6480edafe7620f5f20328f7815c8"
REVISION = "c56244cc94f92419e8369fa71efdaf403b124ce8"
CHECKS = {
    "open_clip_config.json": "bf024fad1091ed3280e48f8ff2dcdf68785abaa56dad02588c0feed1a6529c42",
    "open_clip_model.safetensors": "88908200434959fa3154ef79d408aac33341e8797fe5ca8ca6f0463aab32e6b3",
    "tokenizer/special_tokens_map.json": "3a60d3bb0808e7e629845031c2d720d33c2aceee1a6c535255de15d45b9f1ac7",
    "tokenizer/tokenizer.json": "83051c8005acc696637fe0c62c711ecee4b59083b4cf07ff9ad5f637eb2a3d2a",
    "tokenizer/tokenizer_config.json": "8571e0cf70f7ae095c5c544ab94b7967e94c79262202d61604da10cbe426cecb",
}
ITEMS = {
    "garment": "a garment", "shirts": "a shirt", "sweaters": "a sweater",
    "trousers": "a pair of trousers", "skirts": "a skirt", "dress": "a dress",
    "outerwear": "a jacket or coat", "shoes": "a pair of shoes",
    "accessory": "a fashion accessory", "jeans": "a pair of denim jeans",
}
TEMPLATES = (
    "a product photograph of {item} with a predominantly {color} main material",
    "a photo of {item}. the clothing itself is {color}",
    "{item} whose dominant color is {color}",
    "a product view of {item} in {color}",
)
YELLOW = ("yellow", "true yellow")
ANCHOR = ("black", "deep black")

def sha(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()

def verified_reference(path):
    if sha(path) != REFERENCE_SHA:
        raise ValueError("Pinned v1 reference mismatch")
    data = json.loads(path.read_bytes())
    if (data["schema"] != "wearthis-marqo-color-v1" or data["sourceRevision"] != REVISION
        or data["sourceSHA256"] != CHECKS["open_clip_model.safetensors"]
        or data["categories"] != list(ITEMS) or "yellow" in data["labels"]
        or data["dimension"] != 768 or len(data["entries"]) != 100):
        raise ValueError("Unexpected v1 contract")
    return data

def build(args):
    import open_clip
    import safetensors
    import torch
    import transformers
    from open_clip.tokenizer import HFTokenizer
    from safetensors.torch import load_file

    v1 = verified_reference(args.reference)
    for name, digest in CHECKS.items():
        if sha(args.assets / name) != digest:
            raise ValueError(f"Unverified dependency: {name}")
    if args.output.exists() or args.receipt.exists() or args.output == args.receipt:
        raise ValueError("Refusing to overwrite an existing catalog or receipt")
    cfg = json.loads((args.assets / "open_clip_config.json").read_text())["model_cfg"]
    tokenizer = HFTokenizer(str(args.assets / "tokenizer"), context_length=64, clean="canonicalize",
                            local_files_only=True, trust_remote_code=False)
    torch.set_num_threads(3)
    with tempfile.TemporaryDirectory(prefix="wearthis-yellow-proto-") as tmp:
        spec = Path(tmp) / "Marqo-FashionSigLIP-Frozen-Color.json"
        spec.write_text(json.dumps(cfg))
        open_clip.add_model_config(spec)
        model = open_clip.create_model("Marqo-FashionSigLIP-Frozen-Color").eval()
        model.load_state_dict(load_file(args.assets / "open_clip_model.safetensors"), strict=True)
        def entries(label, terms):
            prompts = {}
            centers = {}
            with torch.inference_mode():
                for group, item in ITEMS.items():
                    prompt = [template.format(color=term, item=item) for term in terms for template in TEMPLATES]
                    value = model.encode_text(tokenizer(prompt), normalize=True)
                    vector = torch.nn.functional.normalize(value.mean(0), dim=0)
                    if vector.shape != (768,) or not torch.isfinite(vector).all():
                        raise ValueError("Invalid text encoder vector")
                    centers[group] = vector
                    prompts[group] = prompt
                return [{
                    "group": group, "label": label,
                    "vector": torch.nn.functional.normalize(value * 0.5 + centers["garment"] * 0.5, dim=0).tolist(),
                    "prompts": prompts[group],
                } for group, value in centers.items()]
        anchors = entries("black", ANCHOR)
        existing = {(entry["group"], entry["label"]): entry for entry in v1["entries"]}
        cosines = []
        for new in anchors:
            old = existing[(new["group"], "black")]
            if new["prompts"] != old["prompts"]:
                raise ValueError("Reference anchor prompts differ")
            score = torch.nn.functional.cosine_similarity(
                torch.tensor(new["vector"], dtype=torch.float64), torch.tensor(old["vector"], dtype=torch.float64), dim=0
            )
            cosines.append(float(score))
        if min(cosines) < 0.99999:
            raise ValueError("Reference anchor vector parity failed")
        added = entries("yellow", YELLOW)

    v2 = dict(v1, schema="wearthis-marqo-color-v2-candidate",
              referenceSchema=v1["schema"], referenceSHA256=REFERENCE_SHA,
              labels=[*v1["labels"], "yellow"], entries=[*v1["entries"], *added],
              candidateScope="Research only, adds a single color family. No calibrated thresholds, release fallback, or semantic secondary support.")
    serialized = json.dumps(v2, separators=(",", ":"), allow_nan=False) + "\n"
    if json.loads(serialized)["entries"][:100] != v1["entries"] or sha(args.reference) != REFERENCE_SHA:
        raise ValueError("Preexisting v1 outputs changed")
    with args.output.open("x") as f:
        f.write(serialized)
    receipt = {
        "schema": v2["schema"], "runtimeBundled": False, "thresholds": None,
        "referenceSHA256": REFERENCE_SHA, "sourceRevision": REVISION, "assetSHA256": CHECKS,
        "outputBytes": args.output.stat().st_size, "outputSHA256": sha(args.output),
        "preservedEntries": 100, "yellowEntries": len(added), "yellowTerms": list(YELLOW),
        "dimension": 768, "blackAnchorMinimumCosine": min(cosines),
        "dependencies": {"python": platform.python_version(), "arch": platform.machine(), "torch": str(torch.__version__),
                         "open_clip": open_clip.__version__, "transformers": transformers.__version__,
                         "safetensors": safetensors.__version__},
    }
    with args.receipt.open("x") as f:
        f.write(json.dumps(receipt, indent=2) + "\n")
    print(json.dumps(receipt, indent=2))

if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("assets", "reference", "output", "receipt"):
        p.add_argument("--" + name, required=True, type=Path)
    build(p.parse_args())
