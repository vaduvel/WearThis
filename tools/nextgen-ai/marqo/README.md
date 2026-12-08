# Marqo-FashionSigLIP conversion, research only

This adapter does not replace FashionCLIP or change an app flag. It packages only
Marqo's image tower for the Core ML comparison. Text is entirely offline during
fixture generation; the running phone model has no text tower or tokenizer.

- Artifact: [publisher model card, pinned Marqo revision](https://huggingface.co/Marqo/marqo-fashionSigLIP/tree/c56244cc94f92419e8369fa71efdaf403b124ce8), Apache-2.0 tag, OpenCLIP safetensors `88908200434959fa3154ef79d408aac33341e8797fe5ca8ca6f0463aab32e6b3`, 812,658,408 bytes (the original includes both towers). Download uses checkpoints/config/tokenizer data, never the upstream remote Python file or pickle artifact. The tokenizer is taken from the [exact timm revision in the export lock](https://huggingface.co/timm/ViT-B-16-SigLIP/tree/41f575766f40e752fdd1383e9565b7f02388c1c4), separately from the Marqo checkpoint. Shipping/redistribution terms and any attached notices need a release review.
- Architecture: 224-pixel ViT-B/16 SigLIP with timm MAP pooling, 768-d shared space; OpenCLIP's stock text encoder uses the pinned tokenizer, 64 tokens, canonicalized text, no causal mask, final-token pooling.
- Preprocessing: PIL bicubic squash, RGB after resize, uint8 to float32 and `(x/255 - .5)/.5`, shape `[1,3,224,224]`. Keep exact byte behavior for paper parity; a Core Graphics scaler alone is not a PIL parity claim. The optional EXIF orientation normalization is WearThis canonicalization outside of the published OpenCLIP transform.
- Similarity: cosine ranking; trained SigLIP pair logit uses `exp(logit_scale) * cosine + logit_bias` (91.861961365 and 0.0 on this checkpoint). Raw cosine or sigmoid is not a calibrated WearThis confidence. No copied FashionCLIP thresholds. The 67 WearThis v3 taxon/prompt sets are encoded with Marqo's own text encoder, per-prompt L2, then mean and L2 per group/label.

From the repo root, set `TOOLS` to this script directory and `SCRATCH` to a
private off-repo scratch directory. The environment is macOS/arm64, Python 3.11.
Core ML and PyTorch version signals are in the pinned pip lock. Packages are not
installed into the app or the system environment.

```bash
mkdir -p "$SCRATCH"
uv venv --python 3.11 "$SCRATCH/venv"
uv pip sync --python "$SCRATCH/venv/bin/python" "$TOOLS/marqo-requirements.lock"
bash "$TOOLS/fetch_marqo_assets.sh" "$SCRATCH/assets"
"$SCRATCH/venv/bin/python" "$TOOLS/convert_marqo.py" \
  --assets "$SCRATCH/assets" --out "$SCRATCH/generated" \
  --taxonomy tools/pfie-model/build_prototypes.py
```

To stage preprocessed inputs, provide a **private** JSON list of `{id,path}`
records to `preprocess_marqo.py --list ... --out ...`. This writes private image
derivatives plus hashes for the sealed input and tensor, never suitable for Git.
Equivalent model-only timings require preprocessing outside both candidates'
timing boundaries. Include real on-phone resizing and decode separately if
claiming end-to-end import time.

## Observed Mac parity

| Model | Package bytes | Minimum embedding cosine | Max element delta | Top-1 rank matches |
|---|---:|---:|---:|---:|
| FP16 ML Program | 184,716,272 | .99994242 | .00247785 | 8/8 |
| INT8 weights, FP16 compute | 92,755,943 | .87939274 | .12020301 | 8/8 |

Reference is untouched upstream OpenCLIP on eight generated RGB images; TorchScript
unfusing changed the reference at most 1.79e-7 per element. A separate generated
input check reproduced all eight PIL preprocessing tensors bit-for-bit. The
INT8 outlier was a flat RGB patch, worth retaining as a guard for plain fabrics
and blank areas. Global INT8 weight conversion is **not parity equivalent**, even
though the weak top-1 probe did not flip. These are engineering smoke tests,
not garment accuracy, hardware placement, calibration, or an independent holdout.

A separate `--mixed-diagnostic` host run, keeping patch stem and first/last
eight linear ops FP16 while quantizing internal transformer linear weights,
produced 121,156,130 bytes, minimum cosine .99986434, max element delta .00249311,
and 8/8 top-1 matches. This is a separate, post-observation diagnostic, not
candidate D, not frozen on phone, and not a basis for a production decision.
