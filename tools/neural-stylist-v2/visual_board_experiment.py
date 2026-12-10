"""Experimental pixel-to-stylist teacher and optional runtime-shaped student.

No network, no automatic labels, no production staging. Original board files stay local.
"""
from __future__ import annotations

import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path

import numpy as np
from PIL import Image, ImageOps
import torch
from torch import nn
from torch.nn import functional as F

from features import encode, encode_fields, load_schema, width
from model import OutfitRanker, preference_objective
from train import FEEDS, canonical, check_partitions, parse_dimensions, read_rows, role_indices, source_feature_indices, targets_for

CONTEXT_KEYS = {"occasion", "season", "temperature_c", "exposure", "rain", "dress_code", "aesthetic_intent"}
SPLITS = {"train", "validation", "test"}
LABEL_ORIGINS = {"author_preference", "human_preference", "human_expert", "ai_teacher"}
EVIDENCE_KINDS = {"photograph", "illustration", "unknown"}
IMAGE_EXT = {".jpg", ".jpeg", ".png", ".webp", ".tif", ".tiff"}


def sha_file(path):
    h = hashlib.sha256()
    with Path(path).open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def write_json(path, value):
    Path(path).write_text(json.dumps(value, indent=2, ensure_ascii=False, allow_nan=False) + "\n", encoding="utf-8")


def local_path(root, relative):
    root = Path(root).resolve()
    rel = Path(relative)
    if rel.is_absolute() or ".." in rel.parts:
        raise ValueError("image path must be relative to image root")
    p = (root / rel).resolve()
    if not p.is_relative_to(root) or not p.is_file():
        raise ValueError("image missing or outside root")
    return p


def inventory(root, out):
    root = Path(root).resolve()
    rows = []
    for p in sorted(root.rglob("*")):
        if p.suffix.lower() not in IMAGE_EXT or not p.is_file() or not p.resolve().is_relative_to(root):
            continue
        row = {"file": str(p.relative_to(root)), "sha256": sha_file(p)}
        try:
            with Image.open(p) as im:
                im = ImageOps.exif_transpose(im)
                im.load()
                row.update(width=im.width, height=im.height, status="unreviewed")
        except Exception as exc:
            row.update(status="decode_failed", error=str(exc))
        rows.append(row)
    Path(out).write_text("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in rows), encoding="utf-8")
    return len(rows)


def pixel_digest(im):
    return hashlib.sha256(f"{im.width}x{im.height}:RGB:".encode() + im.tobytes()).hexdigest()


def dhash(im):
    a = np.asarray(im.convert("L").resize((9, 8), Image.Resampling.BILINEAR))
    return int("".join("1" if v else "0" for v in (a[:, 1:] > a[:, :-1]).flatten()), 2)


def read_panel(root, spec):
    if spec.get("reviewed_clean") is not True:
        raise ValueError("panel must be reviewed: one outfit, no text/verdicts/checkmarks")
    p = local_path(root, spec["file"])
    digest = sha_file(p)
    if digest != spec["sha256"]:
        raise ValueError("source image SHA-256 mismatch")
    with Image.open(p) as src:
        src = ImageOps.exif_transpose(src).convert("RGB")
        box = spec["bbox"]
        if not isinstance(box, list) or len(box) != 4 or any(type(x) is not int for x in box):
            raise ValueError("bbox must be four integer pixel coordinates")
        x0, y0, x1, y1 = box
        if not (0 <= x0 < x1 <= src.width and 0 <= y0 < y1 <= src.height
                and x1 - x0 >= 48 and y1 - y0 >= 48):
            raise ValueError("invalid or too small outfit crop")
        im = src.crop(tuple(box))
    return im, digest, pixel_digest(im), dhash(im)


def runtime_context(row):
    # Only request information that is projected by PFIEBridge, never the verdict.
    return {k: v for k, v in row.get("context", {}).items() if k in CONTEXT_KEYS}


def image_tensor(im):
    # Preserve the whole silhouette (including shoes); no center crop.
    image = ImageOps.contain(im, (224, 224), Image.Resampling.BICUBIC)
    canvas = Image.new("RGB", (224, 224), (124, 116, 104))
    canvas.paste(image, ((224 - image.width) // 2, (224 - image.height) // 2))
    arr = torch.from_numpy(np.array(canvas, copy=True)).permute(2, 0, 1).float() / 255.
    return (arr - torch.tensor([.485, .456, .406])[:, None, None]) / torch.tensor([.229, .224, .225])[:, None, None]


def prepare(rows, root, schema, student_arm=None):
    """Validate identities before fitting. Test labels are never read by this runner."""
    dims = parse_dimensions(schema)
    if len(dims) != 12:
        raise ValueError("expected twelve styling dimensions")
    ids, claims, seen_pairs, panels, hashes = set(), {}, set(), {}, {}
    batches = {"train": [], "validation": []}
    def claim(key, split):
        prior = claims.setdefault(key, split)
        if prior != split:
            raise ValueError(f"{key[0]} crosses partitions: {prior} / {split}")
    for row in rows:
        ident, split, group = row["id"], row["split"], row["group"]
        if not isinstance(ident, str) or not ident or ident in ids or not group or split not in SPLITS:
            raise ValueError("invalid ID, group, or split")
        ids.add(ident)
        claim(("group", group), split)
        # Curator groups must cover creator, wearer/session, wardrobe and derived boards.
        for g in row.get("related_groups", []):
            claim(("group", g), split)
        if row.get("evidence_kind") not in EVIDENCE_KINDS:
            raise ValueError("declare photograph / illustration / unknown")
        keys = []
        for side in ("a", "b"):
            im, original, pixel, perceptual = read_panel(root, row[side + "_panel"])
            claim(("board", original), split)
            claim(("panel", pixel), split)
            if pixel not in hashes:
                for other_hash, other_split in hashes.values():
                    if other_split != split and (perceptual ^ other_hash).bit_count() <= 4:
                        raise ValueError("possible near-duplicate panels cross partitions; regroup/review")
                hashes[pixel] = (perceptual, split)
            if split != "test":
                if pixel not in panels:
                    panels[pixel] = image_tensor(im)
            keys.append(pixel)
        if keys[0] == keys[1]:
            raise ValueError("identical panel on both sides")
        context = runtime_context(row)
        pair = (tuple(sorted(keys)), canonical(context))
        if pair in seen_pairs:
            raise ValueError("duplicate or reversed panel pair in the same context")
        seen_pairs.add(pair)
        if split == "test":
            continue
        if row.get("label_origin") not in LABEL_ORIGINS:
            raise ValueError("explicit label origin required")
        y, observed, weight = targets_for(row, dims)
        if not any(observed):
            raise ValueError("unlabelled pair; preserve in inventory, not fit set")
        record = {"row": row, "keys": keys, "context": encode_fields(context, schema["context_fields"]),
                  "y": y, "mask": observed, "weight": weight}
        if student_arm:
            if row.get("student_reviewed") is not True:
                raise ValueError("student garment identities/attributes must correspond to both panels")
            # Deliberately omit on-body relations (unavailable to current native PFIE).
            projected = {"id": ident, "a": row["a"], "b": row["b"], "context": context}
            packed = encode(projected, schema)
            if student_arm == "hybrid_relational":
                for side in ("a", "b"):
                    if not all(not m or v for m, v in zip(packed[side]["mask"], packed[side]["visual_present"])):
                        raise ValueError("hybrid student requires complete validated garment embeddings")
                    for item in row[side]:
                        if not item.get("photo_sha256") or not item.get("embedding_input_sha256"):
                            raise ValueError("hybrid student requires normalized image/vector lineage")
            aa, bb = (tuple(torch.tensor(packed[s][k], dtype=torch.float32) for k in FEEDS) for s in ("a", "b"))
            if all(torch.equal(a, b) for a, b in zip(aa, bb)) and any(m and v != .5 for m, v in zip(observed, y)):
                raise ValueError("decisive preference but identical student inputs")
            record["student"] = (aa, bb)
        batches[split].append(record)
    if student_arm:
        # Existing guards cover garment IDs, source groups, image and normalized vector reuse.
        check_partitions(rows)
    for split, batch in batches.items():
        if not batch or not any(r["mask"][0] for r in batch):
            raise ValueError(f"{split} needs explicitly supervised overall preferences")
    return batches, panels


def load_backbone(path, expected_sha):
    # No auto-download. User supplies official/local ResNet18 weights and pinned digest.
    if sha_file(path) != expected_sha.lower():
        raise ValueError("teacher encoder weight SHA-256 mismatch")
    from torchvision.models import resnet18
    model = resnet18(weights=None)
    state = torch.load(path, map_location="cpu", weights_only=True)
    model.load_state_dict(state, strict=True)
    model.fc = nn.Identity()
    model.requires_grad_(False)
    return model.eval()


@torch.no_grad()
def embed_panels(panels, backbone, device):
    keys = list(panels)
    output = {}
    backbone = backbone.to(device).eval()
    for start in range(0, len(keys), 16):
        ks = keys[start:start + 16]
        features = backbone(torch.stack([panels[k] for k in ks]).to(device))
        if features.ndim != 2 or not torch.isfinite(features).all():
            raise ValueError("invalid visual encoder output")
        for key, value in zip(ks, F.normalize(features, dim=-1).cpu()):
            output[key] = value
    return output


class PixelTeacher(nn.Module):
    def __init__(self, visual_width, context_width, outputs):
        super().__init__()
        self.head = nn.Sequential(nn.Linear(visual_width + context_width, 32),
                                  nn.LayerNorm(32), nn.GELU(), nn.Linear(32, outputs))
    def forward(self, visual, context):
        return self.head(torch.cat((visual, context), dim=-1))


def pack(records, embeddings, device, student=False):
    context = torch.tensor([r["context"] for r in records], dtype=torch.float32)
    y = torch.tensor([r["y"] for r in records], dtype=torch.float32)
    mask = torch.tensor([r["mask"] for r in records], dtype=torch.float32)
    weight = torch.tensor([r["weight"] for r in records], dtype=torch.float32)
    if student:
        a, b = [tuple(torch.stack([r["student"][side][j] for r in records]).to(device)
                      for j in range(len(FEEDS))) for side in (0, 1)]
    else:
        a, b = [(torch.stack([embeddings[r["keys"][side]] for r in records]).to(device), context.to(device))
                for side in (0, 1)]
    return a, b, y.to(device), mask.to(device), weight.to(device)


def margins(model, batch, idx=slice(None)):
    a, b, _, _, _ = batch
    return model(*(x[idx] for x in a)) - model(*(x[idx] for x in b))


def loss_margin(diff, y, mask, weight):
    # Reuse the production ranker's independent supervision masks and BCE.
    return preference_objective(diff, torch.zeros_like(diff), y, mask, weights=weight)[0]


@torch.no_grad()
def evaluate(model, batch, names):
    model.eval()
    diff = margins(model, batch)
    _, _, y, mask, weight = batch
    heads = {}
    for i, name in enumerate(names):
        known = mask[:, i] > 0
        decisive = known & (y[:, i] != .5)
        heads[name] = {"observed": int(known.sum()), "decisive": int(decisive.sum()),
                       "accuracy": float(((diff[:, i] > 0) == (y[:, i] > .5))[decisive].float().mean()) if decisive.any() else None,
                       "bce": float(F.binary_cross_entropy_with_logits(diff[:, i][known], y[:, i][known])) if known.any() else None}
    return {"loss": float(loss_margin(diff, y, mask, weight)), "heads": heads}


def fit(factory, train_batch, validation_batch, names, epochs, seed, device, teacher_targets=None):
    torch.manual_seed(seed)
    generator = torch.Generator().manual_seed(seed)
    model = factory().to(device)
    optimizer = torch.optim.AdamW(model.parameters(), lr=1e-3, weight_decay=.01)
    _, _, y, mask, weight = train_batch
    history = []
    for _ in range(epochs):
        model.train()
        for idx_cpu in torch.randperm(len(y), generator=generator).split(16):
            idx = idx_cpu.to(device)
            diff = margins(model, train_batch, idx)
            loss = loss_margin(diff, y[idx], mask[idx], weight[idx])
            if teacher_targets is not None:
                # Distill only on heads with actual explicit supervision.
                soft = teacher_targets[idx]
                loss = .75 * loss + .25 * loss_margin(diff, soft, mask[idx], weight[idx])
            if not torch.isfinite(loss):
                raise ArithmeticError("nonfinite objective")
            optimizer.zero_grad()
            loss.backward()
            optimizer.step()
        history.append(evaluate(model, validation_batch, names)["loss"])
    return model, {"validation": evaluate(model, validation_batch, names),
                   "train": evaluate(model, train_batch, names), "validation_loss_history": history}


def experiment(args):
    schema = load_schema()
    rows = read_rows(args.dataset)
    out = Path(args.out)
    if out.exists() and any(out.iterdir()):
        raise ValueError("use a fresh local experiment output directory")
    out.mkdir(parents=True, exist_ok=True)
    torch.set_num_threads(2)
    device = torch.device(args.device)
    names = ["overall", *parse_dimensions(schema)]
    batches, panels = prepare(rows, args.image_root, schema, args.student)
    encoder = load_backbone(args.encoder_weights, args.encoder_sha256)
    vectors = embed_panels(panels, encoder, device)
    tr, va = (pack(batches[s], vectors, device) for s in ("train", "validation"))
    teacher_factory = lambda: PixelTeacher(next(iter(vectors.values())).numel(), width(schema["context_fields"]), len(names))
    teacher, teacher_metrics = fit(teacher_factory, tr, va, names, args.epochs, args.seed, device)
    torch.save({"state_dict": teacher.cpu().state_dict(), "encoder_sha256": args.encoder_sha256,
                "visual_width": next(iter(vectors.values())).numel(), "context_width": width(schema["context_fields"]),
                "head_names": names, "diagnostic": True}, out / "pixel_teacher.pt")
    report = {"experimental_only": True, "production_approved": False,
              "dataset_sha256": sha_file(args.dataset), "encoder_sha256": args.encoder_sha256,
              "schema_sha256": hashlib.sha256(canonical(schema).encode()).hexdigest(),
              "seed": args.seed, "epochs": args.epochs, "unique_train_validation_panels": len(panels),
              "counts": {s: len(batches[s]) for s in batches},
              "source_kinds": dict(Counter(r["row"]["evidence_kind"] for b in batches.values() for r in b)),
              "label_origins": dict(Counter(r["row"]["label_origin"] for b in batches.values() for r in b)),
              "sealed_test_rows": sum(r["split"] == "test" for r in rows),
              "teacher": teacher_metrics, "student": None,
              "limits": ["Frozen image backbone; trainable visual ranking head, not an end-to-end multimodal LLM.",
                         "Labels and clean panel crops require curation; near-duplicate checks are heuristic.",
                         "Validation used for research; no unseen test scored, no checkpoint selected for production.",
                         "Illustrations and AI labels are not independent real-world stylist verification."]}
    if args.student:
        teacher.to(device).eval()
        with torch.no_grad():
            soft = margins(teacher, tr).sigmoid().detach()
        st, sv = (pack(batches[s], vectors, device, student=True) for s in ("train", "validation"))
        spec = dict(arm=args.student, metadata_width=width(schema["item_fields"]),
                    context_width=width(schema["context_fields"]), relation_width=width(schema["relation_fields"]),
                    visual_width=schema["visual_dim"], output_width=len(names), role_indices=role_indices(schema),
                    ignored_metadata_indices=source_feature_indices(schema))
        factory = lambda: OutfitRanker(**spec)
        report["student"] = {}
        for name, targets in (("baseline", None), ("distilled", soft)):
            model, metrics = fit(factory, st, sv, names, args.epochs, args.seed, device, targets)
            report["student"][name] = metrics
            torch.save({"state_dict": model.cpu().state_dict(), "model_spec": model.specification(),
                        "schema_sha256": report["schema_sha256"], "head_names": names, "diagnostic": True},
                       out / (name + "_student.pt"))
        report["limits"].append("Teacher soft targets are in-sample; paired baseline/distillation is a diagnostic ablation, not a superiority claim.")
    write_json(out / "experiment_report.json", report)
    print(json.dumps(report, indent=2, ensure_ascii=False, allow_nan=False))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    inv = sub.add_parser("inventory")
    inv.add_argument("--images", type=Path, required=True)
    inv.add_argument("--out", type=Path, required=True)
    run = sub.add_parser("train")
    run.add_argument("--dataset", type=Path, required=True)
    run.add_argument("--image-root", type=Path, required=True)
    run.add_argument("--encoder-weights", type=Path, required=True)
    run.add_argument("--encoder-sha256", required=True)
    run.add_argument("--out", type=Path, required=True)
    run.add_argument("--student", choices=["metadata_relational", "hybrid_relational"])
    run.add_argument("--epochs", type=int, default=20)
    run.add_argument("--seed", type=int, default=42)
    run.add_argument("--device", choices=["cpu", "mps", "cuda"], default="cpu")
    args = parser.parse_args()
    if args.command == "inventory":
        print(f"Inventoried {inventory(args.images, args.out)} local files; no labels generated.")
    else:
        if args.epochs < 1:
            parser.error("epochs must be positive")
        experiment(args)


if __name__ == "__main__":
    main()
