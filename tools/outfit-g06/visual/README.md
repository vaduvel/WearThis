# WearThis Visual Outfit Intelligence

Offline comparison of metadata, frozen Marqo features, and a hybrid representation for complementary retrieval. All three arms receive the same partial outfit, missing role, and scenario context. The visual arm receives Marqo features as its only article representation. The hybrid averages learned projections from both inputs. All arms use a 64-wide retrieval head and the same sampled negatives and training schedule per seed.

## Data

Two verified v1.1 Mytheresa JSON files define the official female outfits. The pipeline reconstructs the alternative split of 8,384 train, 400 validation, and 375 original test outfits. It reserves every known article from the upstream female test. The pilot `identities.json` supplies the original test IDs and validation quotas. Reproduce it from the source with the existing metadata preparer and its default seed if needed. The train and validation files used in the original pilot are left intact.

Each requested ID maps to the first available full product view listed in its annotation. The renderer requests 512px JPEGs at the catalog's public product-image endpoint. It records the selected filename, dimensions, product ID, and content hash. It excludes photos labelled as model views and partial views. The intake resumes from its manifest without downloading completed products twice. The original source archives are unnecessary for this path. The source retailer can serve a slightly different resize or later version of the same named photo.

The split audit groups byte-identical and pixel-identical photos. For near matches, perceptual hash distance ≤5, difference hash distance ≤7, and mean channel difference ≤9 nominate candidates. A match also requires Marqo cosine similarity ≥0.975 and mean aligned foreground pixel deviation ≤16 on a 0–255 scale. Similar silhouettes alone can produce misleadingly close perceptual hashes. Images are orientation-normalized. Train and validation lose any look touching a blocked test group. Train also loses looks touching a validation group. The pipeline excludes repeated visual signatures and outfits with missing photos for all arms. The review wardrobe consists of unused catalog items screened by the same duplicate audit. The checks cover the downloaded full views. Different angles or strongly edited copies might evade these thresholds.

The private output retains product metadata, source outfit IDs, photograph receipts, ordered layering relations and per-item styling annotations. Training uses the task of recovering a missing article from a long or a short prefix. Styling and layering annotations remain available for follow-up. Neither is used as a training target in this run.

## Reproduce

Run from the repository root with Python 3.11, NumPy, Pillow, Requests and PyTorch. Marqo extraction uses the OpenCLIP and safetensors versions compatible with the original [FashionSigLIP checkpoint](https://huggingface.co/Marqo/marqo-fashionSigLIP). Set `source` to the root containing the two verified Mytheresa files in `source/`, `pilot` to the earlier materialized pilot data, `weights` to the cached Marqo folder, and `run` to a new private directory outside the git checkout.

```bash
umask 077
export PYTHONDONTWRITEBYTECODE=1 HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1
experiment=tools/outfit-g06/visual

python "$experiment/intake.py" --source "$source" --pilot "$pilot" --output "$run" --fetch
python "$experiment/wardrobe.py" --data "$run" --source "$source"
python "$experiment/embed.py" --data "$run" --weights "$weights"
python "$experiment/embed.py" --data "$run" --weights "$weights" \
  --manifest "$run/wardrobe_photos.private.jsonl"
python "$experiment/dedup.py" --data "$run" --output "$run/frozen"
python "$experiment/learn.py" --data "$run/frozen" --output "$run/train" --epochs 6 --seeds 23,71
python "$experiment/wardrobe.py" --data "$run" --frozen "$run/frozen" \
  --trained "$run/train" --output "$run/review"
```

Evaluate top-k retrieval over the role-specific held-out catalog and beam-8 completion with two or three masked items and specified roles. Treat the independent wardrobe probe as a styling review, separate from recovery of recorded outfits. The review shares the starting garment and the role template across arms. It exports anonymous collages locally and a private mapping for scoring. Choose epochs using validation only and use seed 23 for the visual wardrobe probe.

Publish only the experiment source and aggregate results. Keep photos, product-level IDs and metadata, raw embeddings, checkpoints and review keys in the private run directory.

Score the anonymous alternatives on a 0–4 scale, then call `wardrobe.py --scores ratings.json --key review_key.private.json --output summary.json` to aggregate without exposing the mapping.
