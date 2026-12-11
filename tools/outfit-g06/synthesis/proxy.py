"""Frozen local substitutions for the two unpublished Outfit Synthesis stages."""
import argparse
import json
from pathlib import Path
import re
import sys

from PIL import Image, ImageOps
import torch
from torch.nn.functional import normalize

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from compare import DIAGNOSTIC
from make_pools import read, records, wardrobe_media, write_line

ROLES = ("top", "bottom", "onePiece", "footwear", "midLayer", "outerwear", "accessory")
GUIDANCE = {
    "classic": "Clean tailoring, coherent neutrals, functional shoes and a single discreet accent.",
    "casual": "Practical, movement-friendly, simple versatile garments and comfortable shoes.",
    "formal": "Dressy material and construction, quiet accessories and intentional focus.",
    "business": "Structured professional pieces, subtle contrast, practical accessories.",
    "streetwear": "Relaxed controlled volume, denim or utility, practical sneakers or boots, clear visual focus.",
    "minimalist": "Clean silhouette, limited palette, low ornament and simple accessories.",
    "sporty": "Movement, simple layering and stable footwear.",
    "smartCasual": "Clean casual foundation with a single polished element.",
}


def recipes(study, wardrobe, run, output):
    from transformers import AutoProcessor, Qwen3VLForConditionalGeneration

    path = str(study / "external/qwen3")
    device = "mps" if torch.backends.mps.is_available() else "cpu"
    processor = AutoProcessor.from_pretrained(path, local_files_only=True, use_fast=False)
    model = Qwen3VLForConditionalGeneration.from_pretrained(
        path, local_files_only=True, attn_implementation="sdpa",
        torch_dtype=torch.float16 if device == "mps" else torch.float32,
    ).to(device).eval()
    prompts = {row["id"]: row for row in records(wardrobe / "protocol/scenarios.jsonl")}
    requests = {row["id"]: row for row in read(run / "host_input.json")["scenarios"]}
    with output.open("x") as stream, torch.inference_mode():
        for sid in DIAGNOSTIC:
            case, req = prompts[sid], requests[sid]
            conditions = req["context"]["conditions"]
            guide = GUIDANCE.get(conditions.get("styleDirection"), "")
            task = (f"Plan a women's outfit based on this Romanian request: {case['cerinta']} "
                    f"Context: {conditions.get('temperatureCelsius')} °C, exposure "
                    f"{conditions['exposure']}, rain={conditions['rain']}. Style guidance: {guide} "
                    "Return a JSON object with exactly these keys: top, bottom, onePiece, footwear, midLayer, "
                    "outerwear, accessory. Give one short English description per key, 4 to 10 words including "
                    "color, category, cut and material. Give alternatives for both trousers-based outfit and a "
                    "dress-based outfit. No brands, commentary or markdown.")
            chat = model_prompt(processor, task)
            args = processor(text=[chat], return_tensors="pt").to(device)
            ids = model.generate(**args, do_sample=False, max_new_tokens=192)
            answer = processor.tokenizer.decode(ids[0, args.input_ids.shape[1]:], skip_special_tokens=True)
            selected = re.search(r"\{.*?\}", answer, re.DOTALL)
            try:
                payload = json.loads(selected[0]) if selected else {}
            except json.JSONDecodeError:
                payload = {}
            valid = {role: value.strip() for role in ROLES
                     if isinstance(value := payload.get(role), str) and value.strip()}
            write_line(stream, {"scenario": sid, "model": "Qwen3-VL-2B-Instruct", "device": device,
                                "query": valid, "raw": answer, "complete": len(valid) == len(ROLES)})
            print(sid, len(valid), flush=True)


def model_prompt(processor, task):
    return processor.apply_chat_template(
        [{"role": "user", "content": [{"type": "text", "text": task}]}],
        tokenize=False, add_generation_prompt=True,
    )


def recipe_queries(row):
    # A truncated tail can leave an intact prefix of complete JSON strings.
    # Recover only closed, parseable values for the predefined slots.
    result = dict(row["query"])
    for key, quoted in re.findall(r'("(?:(?:top|bottom|onePiece|footwear|midLayer|outerwear|accessory))")\s*:\s*("(?:[^"\\]|\\.)*")', row["raw"]):
        value = json.loads(quoted).strip()
        if value:
            result.setdefault(json.loads(key), value)
    return result


def marqo(study, wardrobe, recipe, output):
    import open_clip
    from safetensors.torch import load_file
    from transformers import T5TokenizerFast

    folder = study / "external/marqo"
    cfg = read(folder / "open_clip_config.json")
    parameters = dict(cfg["model_cfg"])
    parameters.pop("custom_text")
    model = open_clip.CustomTextCLIP(**parameters).eval()
    checkpoint = load_file(str(folder / "model.safetensors"))
    model.load_state_dict({k.removeprefix("model."): v for k, v in checkpoint.items()}, strict=True)
    preprocess = open_clip.transform.image_transform_v2(
        open_clip.transform.PreprocessCfg(size=224, **cfg["preprocess_cfg"]), is_train=False)
    tokenizer = T5TokenizerFast.from_pretrained(str(folder), local_files_only=True)
    media = wardrobe_media(wardrobe)
    names = sorted(media)

    def inputs(path):
        with Image.open(path) as image:
            return preprocess(ImageOps.exif_transpose(image).convert("RGB"))

    with output.open("x") as stream, torch.inference_mode():
        visual = normalize(torch.cat([model.encode_image(torch.stack([inputs(media[i]["path"]) for i in names[n:n+12]]))
                                      for n in range(0, len(names), 12)]).float(), dim=-1)
        assert tuple(visual.shape) == (110, 768) and torch.isfinite(visual).all()
        torch.save({"ids": names, "vectors": visual, "encoder": "Marqo/marqo-fashionSigLIP"}, output.with_suffix(".pt"))
        for row in records(recipe):
            parsed = recipe_queries(row)
            queries = [(role, parsed[role]) for role in ROLES if role in parsed]
            similarities = {}
            if queries:
                text = tokenizer([q for _, q in queries], max_length=64, padding="max_length", truncation=True, return_tensors="pt")
                query = normalize(model.encode_text(text["input_ids"]).float(), dim=-1)
                similarities = {role: dict(zip(names, scores, strict=True))
                                for (role, _), scores in zip(queries, (query @ visual.T).tolist(), strict=True)}
            write_line(stream, {"scenario": row["scenario"], "similarity": similarities})
        print("Marqo", list(visual.shape), flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--prior-study", type=Path, required=True)
    parser.add_argument("--wardrobe", type=Path, required=True)
    parser.add_argument("--run", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--recipe", type=Path)
    args = parser.parse_args()
    torch.set_num_threads(3)
    if args.recipe:
        marqo(args.prior_study, args.wardrobe, args.recipe, args.output)
    else:
        recipes(args.prior_study, args.wardrobe, args.run, args.output)


if __name__ == "__main__":
    main()
