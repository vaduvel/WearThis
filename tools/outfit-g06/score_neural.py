"""Replay frozen E01–E06 using the real feature contract and original ResNet18 encoder."""
import argparse
from functools import lru_cache
import hashlib
import json
from pathlib import Path
import sys
import time

from PIL import Image, ImageOps
import torch

from make_pools import read, records, sha, wardrobe_media, write_line

V2 = Path(__file__).resolve().parents[1] / "neural-stylist-v2"
sys.path.insert(0, str(V2))
from features import encode_fields, load_schema, width
from model import OutfitRanker
from train import canonical
from visual_board_experiment import PixelTeacher, image_tensor, load_backbone

SELECTED_WIDTHS = {"E01": 24, "E02": 256, "E03": 24, "E05": 256, "E06": 24}
RESNET18_SHA = "f37072fd47e89c5e827621c5baffa7500819f7896bbacec160b1a16c560e07ec"


def metadata_ranking(training, schema):
    result, receipts = {}, {}
    trusted = hashlib.sha256(canonical(schema).encode()).hexdigest()
    for entry in read(training / "comparative_metrics.json")["runs"]:
        name = entry["experiment"]
        if name not in SELECTED_WIDTHS or entry["seed"] != 23 or entry["hidden"] != SELECTED_WIDTHS[name]:
            continue
        path = training / entry["checkpoint"]
        if sha(path) != entry["checkpoint_sha256"]:
            raise ValueError(f"{name} checkpoint digest mismatch")
        saved = torch.load(path, weights_only=True, map_location="cpu")
        if saved["schema_sha256"] != trusted or saved["model_spec"]["arm"] != "metadata_relational":
            raise ValueError(f"{name} feature layout mismatch")
        ranker = OutfitRanker(**saved["model_spec"])
        ranker.load_state_dict(saved["state_dict"], strict=True)
        result[name] = ranker.eval().requires_grad_(False)
        receipts[name] = {"sha256": sha(path), "checkpoint": entry["checkpoint"], "seed": entry["seed"]}
    if set(result) != set(SELECTED_WIDTHS):
        raise ValueError("Missing frozen metadata comparators")
    return result, receipts


def feature_batch(schema, metadata, entries, conditions):
    n, slots, visual_width = len(entries), schema["slots"], schema["visual_dim"]
    masks = torch.zeros(n, slots)
    values = torch.zeros(n, slots, width(schema["item_fields"]))
    for index, row in enumerate(entries):
        inputs = [metadata[code, role] for code, role in row["placements"]]
        masks[index, :len(inputs)] = 1
        values[index, :len(inputs)] = torch.stack(inputs)
    relations = torch.zeros(n, width(schema["relation_fields"]))
    return (torch.zeros(n, slots, visual_width), values, masks, conditions.expand(n, -1), relations, torch.zeros(n, slots))


class VisualPanels:
    def __init__(self, backbone, teacher, device, media):
        self.backbone = backbone.eval().to(device)
        self.teacher = teacher.eval().to(device)
        self.device = device
        self.tiles = {}
        self.embeddings = {}
        for code, row in media.items():
            with Image.open(row["path"]) as image:
                self.tiles[code] = ImageOps.contain(ImageOps.exif_transpose(image).convert("RGB"), (70, 105),
                                                    Image.Resampling.BICUBIC)

    def tensor(self, items):
        canvas = Image.new("RGB", (224, 224), (124, 116, 104))
        columns = min(3, len(items))
        rows = (len(items) + columns - 1) // columns
        if rows > 2:
            columns = (len(items) + 1) // 2
            rows = 2
        w, h = 224 // columns, 224 // rows
        for index, code in enumerate(items):
            tile = ImageOps.contain(self.tiles[code], (w - 4, h - 4), Image.Resampling.BICUBIC)
            canvas.paste(tile, (index % columns * w + (w - tile.width) // 2,
                               index // columns * h + (h - tile.height) // 2))
        return image_tensor(canvas)

    def score(self, entries, conditions):
        keys = [tuple(row["items"]) for row in entries]
        missing = list(dict.fromkeys(key for key in keys if key not in self.embeddings))
        for low in range(0, len(missing), 48):
            current = missing[low:low + 48]
            pictures = torch.stack([self.tensor(key) for key in current]).to(self.device)
            embeddings = torch.nn.functional.normalize(self.backbone(pictures), dim=-1).cpu()
            self.embeddings.update(zip(current, embeddings, strict=True))
        embeddings = torch.stack([self.embeddings[key] for key in keys]).to(self.device)
        return self.teacher(embeddings, conditions.expand(len(keys), -1).to(self.device)).cpu().tolist()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--training", type=Path, required=True)
    parser.add_argument("--wardrobe", type=Path, required=True)
    parser.add_argument("--run", type=Path, required=True)
    parser.add_argument("--visual", action="store_true")
    parser.add_argument("--cpu", action="store_true")
    args = parser.parse_args()
    torch.set_num_threads(3)
    schema = load_schema()
    projection = read(args.run / "projection.json")
    metadata = {(code, role): torch.tensor(encode_fields(declaration, schema["item_fields"]))
                for code, item in projection["catalog"].items() for role, declaration in item["declarations"].items()}
    output = args.run / ("visual.jsonl" if args.visual else "metadata.jsonl")
    if args.visual:
        path = args.training / "runs/E04/pixel_teacher-s23.pt"
        saved = torch.load(path, weights_only=True, map_location="cpu")
        if saved["encoder_sha256"] != RESNET18_SHA:
            raise ValueError("E04 encoder fingerprint mismatch")
        teacher = PixelTeacher(saved["visual_width"], saved["context_width"], len(saved["head_names"]))
        teacher.load_state_dict(saved["state_dict"], strict=True)
        weights = args.training.parent / "WearThis_Fashion_Teacher_V1_Visual_PR9/weights/resnet18-f37072fd.pth"
        backbone = load_backbone(weights, RESNET18_SHA)
        device = torch.device("mps" if torch.backends.mps.is_available() and not args.cpu else "cpu")
        visual = VisualPanels(backbone, teacher, device, wardrobe_media(args.wardrobe))
        receipts = {"E04": {"sha256": sha(path), "encoder_sha256": RESNET18_SHA, "seed": 23, "device": str(device)}}
    else:
        models, receipts = metadata_ranking(args.training, schema)
    output.with_suffix(".receipts.json").write_text(json.dumps(receipts, indent=2))
    started = time.monotonic()
    with torch.inference_mode(), output.open("x") as stream:
        for index, scene in enumerate(records(args.run / "pools.jsonl"), 1):
            eligible = [row for row in scene["candidates"] if row["rankable"]]
            conditions = torch.tensor(encode_fields(projection["contexts"][scene["scenario"]]["features"],
                                                     schema["context_fields"]))
            if not eligible:
                scores = {}
            elif args.visual:
                scores = {"E04": visual.score(eligible, conditions)}
            else:
                tensors = feature_batch(schema, metadata, eligible, conditions)
                scores = {name: ranker(*tensors).tolist() for name, ranker in models.items()}
            write_line(stream, {"scenario": scene["scenario"], "candidate_signature": scene["candidate_signature"],
                                "scores": scores})
            if index % 12 == 0:
                print(index, scene["scenario"], round(time.monotonic() - started, 1), flush=True)


if __name__ == "__main__":
    main()
