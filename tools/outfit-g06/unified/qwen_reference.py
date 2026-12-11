"""Generate independent diagnostic proposals with the existing local Qwen."""
import argparse
import json
from pathlib import Path
import re

from PIL import Image, ImageDraw, ImageFont, ImageOps
import torch
from transformers import AutoProcessor, Qwen3VLForConditionalGeneration

PROBES = ("office", "cold", "heat", "dinner", "walk", "layer")


def board(probe, garments):
    image = Image.new("RGB", (880, 120 * ((len(garments) + 7) // 8)), "white")
    draw = ImageDraw.Draw(image)
    font = ImageFont.truetype("/System/Library/Fonts/Supplemental/Arial.ttf", 15)
    for i, garment in enumerate(garments):
        code = garment["id"]
        x, y = 110 * (i % 8), 120 * (i // 8)
        with Image.open(probe / "photos" / f"{code}.jpg") as source:
            tile = ImageOps.contain(source.convert("RGB"), (102, 96))
            image.paste(tile, (x + (110 - tile.width) // 2, y))
        draw.text((x+38, y+98), code, font=font, fill="black")
    return image


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--probe", type=Path, required=True)
    parser.add_argument("--model", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    torch.set_num_threads(3)
    study = json.loads((args.probe / "study.json").read_text())
    briefs = json.loads((args.probe / "briefs.json").read_text())
    inventory = {row["garment"]["id"]: row["id"] for row in study["wardrobe"]}
    garments = study["wardrobe"]
    sheet = board(args.probe, garments)
    device = "mps" if torch.backends.mps.is_available() else "cpu"
    processor = AutoProcessor.from_pretrained(args.model, local_files_only=True)
    model = Qwen3VLForConditionalGeneration.from_pretrained(args.model, local_files_only=True,
        torch_dtype=torch.float16 if device == "mps" else torch.float32, attn_implementation="sdpa").to(device).eval()
    catalog = {row["id"]: row["garment"] for row in garments}
    by_category = {"shirts": "top", "sweaters": "top or removable layer", "skirts": "bottom",
                   "trousers": "bottom", "dress": "dress", "shoes": "footwear", "outerwear": "layer",
                   "accessory": "accessory"}
    listing = "\n".join(f"{alias} | {by_category.get(item['category'], item['category'])} | {item['name']}"
                        for alias, item in catalog.items())
    with args.output.open("x") as stream, torch.inference_mode():
        for scene in study["scenarios"]:
            name = scene["id"]
            if name not in PROBES:
                continue
            locks = {inventory[uid] for uid in scene["required"]}
            task = ("Choose one wearable outfit for the request, using the labeled photos and the catalog below. "
                    "Choose exactly one item labeled footwear. Use either one dress or one top plus one bottom. "
                    "Add a removable layer if requested. Include every required ID. "
                    "Reply with the selected IDs only, separated by spaces.\n"
                    f"Request: {briefs[name]}\nRequired IDs: {', '.join(sorted(locks)) or 'none'}\n{listing}")
            message = [{"role": "user", "content": [{"type": "image"}, {"type": "text", "text": task}]}]
            chat = processor.apply_chat_template(message, tokenize=False, add_generation_prompt=True)
            data = processor(text=[chat], images=[sheet], return_tensors="pt").to(device)
            generated = model.generate(**data, do_sample=False, max_new_tokens=40)
            output = processor.tokenizer.decode(generated[0, data.input_ids.shape[1]:], skip_special_tokens=True)
            ids = re.findall(r"\bW\d{2}\b", output)
            valid = 2 <= len(ids) <= 7 and len(ids) == len(set(ids)) and locks <= set(ids) <= catalog.keys()
            categories = [catalog[alias]["category"] for alias in ids if alias in catalog]
            footwear = categories.count("shoes")
            bottoms = categories.count("trousers") + categories.count("skirts")
            tops = categories.count("shirts") + categories.count("sweaters")
            dresses = categories.count("dress")
            complete = footwear == 1 and (dresses == 1 and bottoms == 0 or dresses == 0 and bottoms == 1 and tops > 0)
            layered = "outerwear" in categories or tops > (0 if dresses else 1)
            stream.write(json.dumps({"id": name, "items": ids, "valid_identity": valid,
                                     "valid_structure": valid and complete and (not scene["layering"] or layered),
                                     "raw": output}) + "\n")
            stream.flush()
            print(name, valid, complete, flush=True)


if __name__ == "__main__":
    main()
