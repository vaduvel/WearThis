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
    --validation-objective overall \
    --seeds 23 71 --out "$PRIVATE_RUNS/metadata-h$width"
done
```

A normalized and reviewed GPT Teacher metadata cohort may be supplied separately via `--pretrain-dataset`. Use `fashion_exam.py --help` for the separate frozen comparison evaluator. Independent exam labels never enter the trainer or the runtime pack.

The current validation set has nine metadata comparisons. Use `--validation-objective macro --min-dimension-labels 10` in a future experiment with sufficient independent per-dimension coverage. With the present data the macro selector falls back to overall loss, so it would not test a different checkpoint-selection objective.

The original 81-image and 480-image cohorts matched all 561 hashes in the consolidated manifest. The experiment inputs stayed in the private workspace. Their train/validation/test counts are 93/9/1 metadata comparisons, 45/7/1 visual comparisons and 34/7/1 distillation comparisons. A one-pair test partition checks the technical path. Independent style evaluation requires a larger reserved lot and human judgments.

The metadata training partition has zero labeled neckline comparisons. The visual partition has zero labeled visual-weight and texture-contrast comparisons. The distillation partition is missing all three. Validation has labels on four of the twelve auxiliary dimensions and test on two. The encoder can represent all twelve dimensions. These cohort counts define which comparisons can train and evaluate those outputs.

The existing lesson routing inventory covers the original 1,065 entries plus supplementary comparisons, corrections and exclusions. Of the 1,175 inventory rows, 146 have a reviewed runtime mapping, 103 already feed neural comparison manifests, 30 are associated with reserved sources, six lack usable evidence, 337 need additional representation or evidence and 553 are reviewed knowledge without an executable mapping. No additional pairwise preference was inferred from narrative material. [Fashion Academy routing and runtime contract](FASHION_ACADEMY_INTEGRATION.md)

## iPhone verification

1. Stage the authorized private resource locally at `.build/fashion-academy/FashionAcademy.json`. Use the existing locked-model staging flow for Beta or Lab. Build with an available development team and a distinct QA bundle identifier where permitted by the staging lock. An ordinary simulator build is available without signing.
2. On each authorized phone, use a separate QA container with an approved test wardrobe. Run native import, then relaunch and verify the source image, confirmed ontology and corrected attributes. Repeat with airplane mode.
3. Exercise explicit activity/style, additive accessories, a comparison and styling action, a locked-item correction, and safe backup restoration. Measure practical runtime and thermal behavior independently of simulator results.
4. Stage a checkpoint only after its provenance, coverage, held-out accuracy and Core ML parity are validated. Keep the existing experimental flags and compare changes with the ordinary PFIE baseline.

On December 10, 2026, the app was built and signed with the separate development bundle ID `ro.wearthis.ios.smartimport.qa`, before the final subtype sheet fix. MobAI's installation reached device verification. iOS rejected the new app because the free team already had WearThis, WearThis Beta and the MobAI automation runner installed. The app list after the attempt matched the previous WearThis versions and build numbers (0.1.0 build 8 and 1.0 build 14). No installed app or wardrobe was updated. The existing profile for the separate QA app expires on December 13, 2026. A free slot or development signing that supports all four apps is needed for simultaneous installation. An iPhone 17 Pro was available as a simulator. [Capacity matrix](WEARTHIS_CAPABILITY_MATRIX.md)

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

A separate deterministic fixture compared the same ranking after enumerating all 125 combinations of 15 items and after 70 operations under an 80-operation budget. The shortened pass returned five complete looks and one of the exhaustive pass's top five. This measures search recall for one fixed wardrobe. The recommendation engine's ordering is the reference for recall here, with stylistic quality assessed separately.

A separate CPU-only PyTorch timing used 60 warm forward passes through randomly initialized metadata-relational models on a fixed synthetic batch of 12 outfits. No fitting was run, and the measurements do not measure quality or Core ML execution.

| Hidden width | Parameters | Median for 12 outfits |
|---:|---:|---:|
| 24 | 24,517 | 0.212 ms |
| 64 | 73,037 | 0.435 ms |
| 128 | 170,637 | 0.557 ms |
| 256 | 439,565 | 5.395 ms |

## Test evidence and remaining gates

- The final native unit run passed 248 Swift Testing cases in 29 suites. The 16 bundled Fashion Critic rules each have triggering, non-triggering, missing and contradictory predicate cases. Rules with authored exceptions also have an exclusion case. These synthetic evidence checks complement the separate adapter, recommendation and UI regressions.
- The 41 trainer/runtime Python tests and two Academy preparation tests passed. The Python–Swift encoder parity check compared 449,748 numeric values over 13 inputs, with maximum absolute error of 2.15 × 10⁻⁸ against a tolerance of 10⁻⁶. All 12 dimensions received nonzero gradients in mechanical fixtures. Physical-device Core ML outputs and comparative learning quality need the approved checkpoint and independent exam.
- The first broad UI run executed 61 tests, with 26 passes, six failures and 29 skips. The isolated retry passed wardrobe anchoring with or without footwear and the feedback/profile flow. The layering test passed after scrolling to instantiate the offscreen card. The searchable bulk-category flow passed in Dark Mode. The separate BetaDebug run passed sequential review, partial save, relaunch and saving each of three test garments exactly once. The standard scheme now identifies that test as Beta-specific.
- The Debug Light Mode import test reproduced an intermittent type picker opening problem. The dedicated type sheet then passed two consecutive runs covering category changes, subtype reset and selection, naming and saving. The standalone category-only and Accessibility XXXL flows also passed in the targeted Debug run. All six initial failures have passing evidence across focused reruns. The latest UI change was validated with focused Debug runs and a Lab compile. Release and Beta builds passed before the final type sheet change.
- The host PFIE bridge passed the ranking, protection, exclusion and locked-item assertions. Debug and BetaDebug tests ran on iOS 26.5. Lab verification was compile-only with an isolated bundle and no staged encoder.
- Archival restore with a real wardrobe and a physical update over a representative older store require an authorized test copy. Coverage for appearance, Dynamic Type and accessibility applies only to the independently exercised screens. Model-heavy imports, independent outfit quality and all-route performance remain additional validation.
