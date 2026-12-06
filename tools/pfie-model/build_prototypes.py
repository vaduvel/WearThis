#!/usr/bin/env python3
"""Build text prototypes offline with immutable label IDs and shared model revision."""

import argparse
import json
from pathlib import Path

import torch

from model_support import DIMENSION, MANIFEST, get_checkpoint, load_model, load_tokenizer

VOCABULARY = {
    "subtype": {
        "tee": "t-shirt", "polo": "polo shirt", "dressShirt": "button-front dress shirt", "hoodie": "hoodie",
        "sweater": "knitted sweater", "jeans": "denim jeans", "chinos": "chino trousers",
        "tailoredTrousers": "tailored dress trousers", "shorts": "pair of shorts", "sneakers": "pair of sneakers",
        "loafers": "pair of loafers", "formalShoes": "pair of formal shoes", "sandals": "pair of sandals",
        "boots": "pair of boots", "blazer": "tailored blazer", "cardigan": "button-front knitted cardigan",
        "lightJacket": "lightweight jacket", "coat": "heavy winter coat", "rainShell": "rain shell jacket",
        "bag": "handbag", "belt": "belt", "scarf": "scarf", "hat": "hat", "jewelry": "piece of jewelry",
        "straightSkirt": "straight pencil skirt", "flowySkirt": "a flowy pleated skirt",
        "casualDress": "casual daytime dress", "tailoredDress": "structured business dress",
        "eveningDress": "formal evening gown", "jumpsuit": "jumpsuit",
    },
    "category": {"shirts": "a shirt or blouse", "sweaters": "a knit sweater", "trousers": "a pair of trousers or shorts",
                 "skirts": "a skirt", "dress": "a dress or jumpsuit", "outerwear": "a jacket or coat",
                 "shoes": "a shoe or boot", "accessory": "a fashion accessory such as a hat, bag, scarf or belt"},
    "style": {"casual": "casual", "minimalist": "minimalist", "classic": "classic", "smartCasual": "smart casual",
              "business": "business", "formal": "formal", "streetwear": "streetwear", "sporty": "sporty"},
    "formality": {"casual": "casual wear", "smartCasual": "smart casual clothing", "formal": "formal wear"},
    "pattern": {"solid": "a solid color", "striped": "stripes", "checked": "a checked pattern", "floral": "a floral pattern",
                "graphic": "a graphic print", "other": "an abstract pattern"},
}

TEMPLATES = {
    "subtype": ("a photo of a {}", "a fashion product photo of a {}", "a catalog image showing a {}"),
    "category": ("a photo of {}", "a fashion product photo of {}", "a catalog image showing {}"),
    "style": ("a piece of {} clothing", "a clothing item in the {} style", "a fashion catalog photo with a {} aesthetic"),
    "formality": ("an example of {}", "a fashion product used for {}", "a clothing catalog image showing {}"),
    "pattern": ("a garment with {}", "a fashion product photo of clothing with {}", "a fabric design with {}"),
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--checkpoint", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    directory = get_checkpoint(args.checkpoint)
    torch.set_num_threads(4)
    model = load_model(directory)
    tokenizer = load_tokenizer(directory)
    entries = []
    with torch.inference_mode():
        for group, labels in VOCABULARY.items():
            for label, term in labels.items():
                prompts = [template.format(term) for template in TEMPLATES[group]]
                tokens = tokenizer(prompts, padding=True, truncation=True, max_length=model.config.text_config.max_position_embeddings,
                                   return_tensors="pt")
                values = torch.nn.functional.normalize(model.get_text_features(**tokens), dim=-1)
                vector = torch.nn.functional.normalize(values.mean(dim=0), dim=0)
                if vector.shape != (DIMENSION,) or not torch.isfinite(vector).all():
                    raise ValueError(f"Invalid prototype for {group}/{label}")
                entries.append({"group": group, "label": label, "vector": vector.tolist()})
    args.output.parent.mkdir(parents=True, exist_ok=True)
    result = {"modelVersion": MANIFEST["model_version"], "preprocessing": MANIFEST["preprocessing"]["version"],
              "version": MANIFEST["prototype_version"], "dimension": DIMENSION, "entries": entries}
    args.output.write_text(json.dumps(result, separators=(",", ":"), allow_nan=False) + "\n")


if __name__ == "__main__":
    main()
