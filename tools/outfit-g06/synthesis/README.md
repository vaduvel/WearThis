# Outfit Synthesis · experimental G06

Replay a frozen WearThis Garments2Look metadata checkpoint against the existing G06 pools. The contextual reference and each component use the same admissible outfits. The optional Outfit Synthesis reconstruction uses local Qwen text descriptions and Marqo embeddings of the original wardrobe photos. The published frequency weighting is applied within each role.

From the experimental worktree, use the local Python 3.11 runtime and a fresh private output directory. Set `run` to the G06 directory containing `pools.jsonl`, `projection.json` and `host_input.json`. Set `checkpoint` to the existing official metadata pilot checkpoint and `wardrobe` to the exam wardrobe root.

```bash
experiment=tools/outfit-g06/synthesis
python "$experiment/replay.py" --prior-run "$run" --checkpoint "$checkpoint" --output "$output"
python "$experiment/review.py" --wardrobe "$wardrobe" \
  --selections "$output/selections.jsonl" --output "$gallery"
```

For the reconstruction, `study` points to the prior investigation with the saved Qwen and Marqo weights and dependencies under `external/`. Run Qwen with the modern Transformers dependencies and Marqo with the OpenCLIP dependencies compatible with the original checkpoint.

```bash
export HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1
PYTHONPATH="$study/external/deps_modern:$study/external/deps" \
  python "$experiment/proxy.py" --prior-study "$study" --wardrobe "$wardrobe" \
  --run "$run" --output "$recipes"
PYTHONPATH="$study/external/deps_legacy:$study/external/deps" \
  python "$experiment/proxy.py" --prior-study "$study" --wardrobe "$wardrobe" \
  --run "$run" --recipe "$recipes" --output "$similarities"
python "$experiment/replay.py" --prior-run "$run" --checkpoint "$checkpoint" \
  --similarity "$similarities" --output "$proxy_output"
python "$experiment/review.py" --wardrobe "$wardrobe" \
  --selections "$proxy_output/selections.jsonl" --output "$proxy_gallery" --proxy-only
```

Keep the selection receipts and gallery keys private. Run `split_audit.py` against the verified Mytheresa source root and frozen metadata pilot data directory to compare partition sizes. The audit writes counts and coverage. None of these commands trains a model.
