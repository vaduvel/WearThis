"""Offline reference for the pinned FashionCLIP checkpoint and app preprocessing."""

import hashlib
import json
from pathlib import Path
from urllib.request import urlretrieve

import numpy as np
import torch
from PIL import Image, ImageOps
from transformers import CLIPModel, CLIPTokenizerFast

MANIFEST = json.loads(Path(__file__).with_name("model_manifest.json").read_text())
SHAPE = MANIFEST["input"]["shape"]
DIMENSION = MANIFEST["output"]["shape"][-1]


def get_checkpoint(directory: Path, download: bool = False) -> Path:
    directory.mkdir(parents=True, exist_ok=True)
    base = f"https://huggingface.co/{MANIFEST['model_id']}/resolve/{MANIFEST['revision']}"
    for name, expected in MANIFEST["files"].items():
        path = directory / name
        if not path.is_file() and download:
            partial = path.with_suffix(path.suffix + ".download")
            urlretrieve(f"{base}/{name}", partial)
            verify(partial, expected)
            partial.replace(path)
        verify(path, expected)
    return directory


def verify(path: Path, expected: str) -> None:
    with path.open("rb") as handle:
        actual = hashlib.file_digest(handle, "sha256").hexdigest()
    if actual != expected:
        raise ValueError(f"SHA-256 mismatch: {path.name}")


def load_model(directory: Path) -> CLIPModel:
    model = CLIPModel.from_pretrained(directory, local_files_only=True, use_safetensors=True,
                                      trust_remote_code=False, attn_implementation="eager").eval()
    if model.config.vision_config.image_size != SHAPE[-1] or model.config.projection_dim != DIMENSION:
        raise ValueError("Checkpoint dimensions differ from the manifest")
    processor = json.loads((directory / "preprocessor_config.json").read_text())
    if (processor["image_mean"] != MANIFEST["preprocessing"]["mean"]
            or processor["image_std"] != MANIFEST["preprocessing"]["std"]):
        raise ValueError("Checkpoint normalization differs from the manifest")
    return model


def load_tokenizer(directory: Path) -> CLIPTokenizerFast:
    return CLIPTokenizerFast.from_pretrained(directory, local_files_only=True)


class ImageEncoder(torch.nn.Module):
    def __init__(self, model: CLIPModel):
        super().__init__()
        self.vision = model.vision_model
        self.projection = model.visual_projection

    def forward(self, pixel_values):
        pooled = self.vision(pixel_values=pixel_values, return_dict=False)[1]
        return torch.nn.functional.normalize(self.projection(pooled), dim=-1)


def preprocess(path: Path) -> np.ndarray:
    with Image.open(path) as source:
        oriented = ImageOps.exif_transpose(source)
        # The app passes a normalized photo no larger than 1280 px.
        oriented.thumbnail((1280, 1280), Image.Resampling.BICUBIC)
        rgba = oriented.convert("RGBA")
        background = Image.new("RGBA", rgba.size, "white")
        pixels = np.asarray(Image.alpha_composite(background, rgba).convert("RGB"), dtype=np.float64)
    height, width, _ = pixels.shape
    side, size = min(height, width), SHAPE[-1]

    def axis(length):
        position = (length - side) / 2 + (np.arange(size) + 0.5) * side / size - 0.5
        position = np.clip(position, 0, length - 1)
        lower = np.floor(position).astype(int)
        return lower, np.minimum(lower + 1, length - 1), position - lower

    x0, x1, dx = axis(width)
    y0, y1, dy = axis(height)
    top = pixels[y0[:, None], x0] * (1 - dx[None, :, None]) + pixels[y0[:, None], x1] * dx[None, :, None]
    bottom = pixels[y1[:, None], x0] * (1 - dx[None, :, None]) + pixels[y1[:, None], x1] * dx[None, :, None]
    result = (top * (1 - dy[:, None, None]) + bottom * dy[:, None, None]) / 255.0
    normalized = (result - MANIFEST["preprocessing"]["mean"]) / MANIFEST["preprocessing"]["std"]
    return normalized.transpose(2, 0, 1)[None].astype(np.float32).copy()
