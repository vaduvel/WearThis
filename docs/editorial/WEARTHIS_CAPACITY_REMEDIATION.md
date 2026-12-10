# WearThis Maximum Capacity

Integration branch: `codex/wearthis-maximum-capacity`, from PR #10 at `88cde8f3016430dca81fbbe04ddb19b4ea0581eb`.

## History and consolidation

The PR #8, #9 and #10 heads are present at the integration base. The personal release, model finalization, PFIE 2.1, the completion audit and adaptive photo studio refs inspected here are ancestors of that base. Their product implementations are reused. The selected `9990b71` regression change separates corrupt optional classification history from reviewed garment integrity. The Academy implementation came from local `2028bf0`; private learned mappings and its generated resource stay outside the Git branch. Separate collections, quick actions, photo fallback and restore commits were inspected against the cumulative product, which already carries respective implementations. Historical Smart Import hybrids, cloud Gemini pilots and screenshot harnesses remain distinct evaluation routes. The main branch contains subsequent documentation-only adjustments outside this stack.

## Effective changes

- Same-core proposals survive to the protected neural pool if quality remains acceptable. The regular PFIE order stays independent. Optional neural ranking also respects bands for a user's local preferences.
- Critic uses real context and explicit wardrobe attributes. Compound checks support negation, ranges, comparisons and fact equality. A verified finding is visible in the ordinary comparison sheet without needing a launch argument.
- Canonical accessories share functional slots when appropriate. Necklace and earrings keep distinct identities. Intentional stacking supports an additional verified middle layer, with order preserved in identity and projected into the existing tensor.
- Wearing actions preserve an outfit's style variant and use actual wear or verified construction where needed. A style-only revision can update the confirmed wear entry while keeping one physical wear for the same date and garment set.
- Recipe relevance is evaluated before the work budget is assigned. Optional search explores from the broad wardrobe within its existing budget, and backfill resumes at a persistent cursor instead of revisiting only the first 512 pieces.
- Exam scoring works on a sealed manifest and margins from fixed models. It rejects known overlap in source, panel parents, groups, and specific training-visible vectors. It reports aggregate results by evidence and context. Near-duplicate image verification still depends on the provided source provenance and grouping.

## Training commands prepared

These commands are for an authorized future run. The existing study datasets stay in the private data directory. The exact visual and distilled commands remain in that directory's `experiments/COMENZI.md`. This branch adds reproducible widths, with no change to feature schema 2.0.2 or to existing inputs.

```bash
for width in 24 64 128 256; do
  "$PYTHON" tools/neural-stylist-v2/train.py \
    --dataset "$PRIVATE_EXPERIMENTS/neural_stylist.jsonl" \
    --arms metadata_relational --hidden "$width" \
    --validation-objective macro --min-dimension-labels 10 \
    --seeds 23 71 --out "$PRIVATE_RUNS/metadata-h$width"
done
```

A normalized and reviewed GPT Teacher metadata cohort may be supplied separately via `--pretrain-dataset`. Use `fashion_exam.py --help` for the separate frozen comparison evaluator. Independent exam labels never enter the trainer or the runtime pack.

## iPhone verification

1. Stage the authorized private resource locally at `.build/fashion-academy/FashionAcademy.json`. Use the existing locked-model staging flow for Beta or Lab. Build with an available development team and a distinct QA bundle identifier where permitted by the staging lock. An ordinary simulator build is available without signing.
2. On each authorized phone, use a separate QA container with an approved test wardrobe. Run native import, then relaunch and verify the source image, confirmed ontology and corrected attributes. Repeat with airplane mode.
3. Exercise explicit activity/style, additive accessories, a comparison and styling action, a locked-item correction, and safe backup restoration. Measure practical runtime and thermal behavior independently of simulator results.
4. Stage a checkpoint only after its provenance, coverage, held-out accuracy and Core ML parity are validated. Keep the existing experimental flags and compare changes with the ordinary PFIE baseline.

The inspected iPhone 13 Pro was paired. No physical app install was performed. An iPhone 17 Pro was available as a simulator. See the [capacity matrix](WEARTHIS_CAPABILITY_MATRIX.md) for per-path boundaries.

## Simulator replay

These controlled fixtures have explicit categorical attributes. The timing includes recommendation scoring and excludes photo import. Runs were local on an iPhone 17 Pro simulator with iOS 26.5. Each row is one measured request. The results describe technical reach and latency, without an independent style-quality score.

| Pieces | Wall time | Operations | Returned looks / distinct cores |
|---:|---:|---:|---:|
| 25 | 179 ms | 962 | 5 / 5 |
| 50 | 329 ms | 2,308 | 5 / 5 |
| 100 | 321 ms | 2,308 | 5 / 5 |
| 250 | 363 ms | 2,384 | 5 / 5 |
| 500 | 506 ms | 2,404 | 5 / 5 |
| 1,000 | 810 ms | 2,404 | 5 / 5 |

A separate CPU-only PyTorch timing used 60 warm forward passes through randomly initialized metadata-relational models on a fixed synthetic batch of 12 outfits. No fitting was run, and the measurements do not measure quality or Core ML execution.

| Hidden width | Parameters | Median for 12 outfits |
|---:|---:|---:|
| 24 | 24,517 | 0.212 ms |
| 64 | 73,037 | 0.435 ms |
| 128 | 170,637 | 0.557 ms |
| 256 | 439,565 | 5.395 ms |
