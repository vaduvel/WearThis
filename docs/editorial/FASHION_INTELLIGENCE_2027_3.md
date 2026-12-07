# WearThis 2027.3 — Fashion Intelligence & Photo Quality, first checkpoint

Base: `e513ab6d17de2282e2963d36986e1fda9f32c6c4` (PR #4, contextual UX). Keep 2027.1/2027.2 validation and installations independent. Do not merge this draft before native and real-image validation.

## Implemented source

| Area | Change | Evidence status |
|---|---|---|
| Taxonomy | 30 → 42 subtypes; 12 new additive IDs. Manual selection, category compatibility, Romanian naming, inference terms and PFIE roles. Existing raw IDs retained. | Static coverage checked; native tests pending. |
| Styling | New subtype-specific compatibility priors, no global score-weight changes. Unknown fabric/cut/length remain unknown. FashionRules v7. | Experimental rules; not human preference evidence. |
| Color | Merge shade coverage by label for primary/secondary proposals; unknown dominant color abstains. Use measured swatch RGB in scoring only if current ready photo profile agrees with accepted photo-derived label; preserve canonical weights and manual values. | Synthetic regressions authored; accuracy on real photos unmeasured. |
| Photo Studio | Reject empty/nearly opaque full-frame Vision masks; keep tight rectangles. Optional connected-component preview for high-contrast, uniform backdrops; reject ambiguous/noisy boundaries, clipped/disconnected subjects and known multiple Vision instances. Original is default for experimental preview, with review copy. | No real-world segmentation improvement claimed. Native latency/memory and human review pending. |
| FashionCLIP | Optional expanded v3 text-prototype generator and local comparison runner. Same image encoder, no retraining. Production and signed QA still accept only pinned v2; packaging lock unchanged. | Candidate vectors not generated in this session. |
| Evaluation | Paired v2/v3 predictions on exactly the same normalized image embedding, split/scene metrics, abstentions, preview availability, before/after segmentation PNGs and local timing. | Harness authored; no household benchmark run. |

New types: blouse, camisole, bodysuit, leggings, wideLegTrousers, pleatedSkirt, denimSkirt, trenchCoat, pufferJacket, balletFlats, heels, ankleBoots. These are **manual vocabulary additions until candidate v3 is generated, evaluated and separately approved**. Existing v2 automatic labels are not upgraded merely by extending the enum.

Data: no schema or photo migration and no alteration of stored garment files by these source changes. The staged review flag is session-local; original and cutout are still retained by the existing archive. New enum values can be persisted by this build; older binaries may not decode them. Do not downgrade a wardrobe that has saved the new subtypes without a verified backup and compatibility review. Do not delete/rewrite existing photos or reclassify the wardrobe in bulk.

## Six additional unit regressions

- SmartImportTests.expandedSubtypeVocabularyPreservesCategoriesNamesAndRoundTrip
- SmartImportTests.mergedColorLabelsChooseTotalCoverageAndKeepUnknownDominance
- SmartImportTests.conservativePhotoFallbackRejectsTexturedBordersAndKeepsOriginalFirst
- SmartImportTests.maskSanityRejectsEmptyAndOpaqueFullFrameWithoutRejectingTightRectangles
- FashionEngineTests.measuredShadesRespectConfirmedPhotoAndManualColorOverrides
- FashionEngineTests.expandedStylingPriorsDifferentiateContextsAndKeepUnknownAttributesUnknown

These are authored tests, not executed results. Keep all existing tests.

## Mac-only execution / Dot handoff

1. Finish PR #4 native validation first. Fetch this branch into a separate worktree, record exact SHA and actual Xcode version. Build and run all unit and UI tests and unsigned Release. Do not change product source to make tests pass; return exact diagnostics and paths.
2. Keep the existing pinned FashionCLIP INT8 + v2 QA setup. Do not stage v3 into QA or Release, edit lock hashes, modify signing material, uninstall or replace the original app. Only install in place on the authorized QA bundle after verifying a backup and relative path/size/SHA-256 of all existing wardrobe files. Compare before first launch, then separately report legitimate metadata changes after launch. Do not downgrade a wardrobe containing new enum values.
3. Exercise manual new subtype selection, editing and restart persistence; compare with v2 automatic classification (new subtypes are not expected to be offered automatically by v2). Exercise original/cutout review, failed masks, plain-background experimental preview, photo replacement and batch import. Capture real-photo evidence in Light and Dark. Measure repeated cold/warm 1/20/24-photo imports, latency, peak memory and failure rates on the physical QA device.
4. If the pinned checkpoint, compiled model and prototype v2 are present locally, generate an **evaluation-only** v3 prototype file with existing pinned tools. Use the actual paths, never overwrite the existing artifact:
```sh
# Set PY to the existing model-conversion venv's python, CHECKPOINT to the verified checkpoint.
# MODEL points to the pinned compiled INT8 .mlmodelc; BASELINE to the pinned v2 JSON.
"$PY" tools/pfie-model/build_prototypes.py \
  --checkpoint "$CHECKPOINT" --experimental-expanded \
  --output "$SCRATCH/FashionCLIP-prototypes-candidate-v3.json"

bash tools/pfie-model/evaluate_household.sh \
  "$MODEL" "$BASELINE" "$SCRATCH/FashionCLIP-prototypes-candidate-v3.json" \
  "$HOUSEHOLD/manifest.json" "$SCRATCH/household-results-new"
```
The runner verifies the baseline against the checked-in QA lock, compiles with PFIE_EVALUATION, and ranks candidate v3 using the same visual embedding. The app target does not accept v3. If the required checkpoint/model or approved labeled dataset is missing, report that exact blocker rather than generate artificial results. No paid APIs, new model download, or external upload authorized.

## Household manifest (private, outside Git)

`manifest.json` sits next to an `images/` directory. Example schema (replace ALL illustrative IDs and SHA-256 with actual values; this is not data):
```json
{
  "schemaVersion": 1,
  "images": [
    {
      "id": "sample-001",
      "group": "garment-session-A",
      "split": "development",
      "scene": "hanger",
      "filename": "001.jpg",
      "sha256": "<actual lowercase sha256>",
      "consent": true,
      "category": "outerwear",
      "subtype": "pufferJacket",
      "color": "navy"
    },
    {
      "id": "sample-002",
      "group": "garment-session-B",
      "split": "holdout",
      "scene": "flat",
      "filename": "002.jpg",
      "sha256": "<actual lowercase sha256>",
      "consent": true,
      "category": "trousers",
      "subtype": "leggings",
      "color": "black"
    }
  ]
}
```
Use owner-consented photos, independently labeled before looking at predictions. No internet URLs or personal filenames in public reports. Group all images of the same garment/session together, preferably split by wardrobe. Target at least 100 hanger, 100 flat-lay and 50 ambiguous/out-of-domain images across development and held-out sets; preserve meaningful per-type representation. For an ambiguous scene with no single valid garment category, use scene "ambiguous" and omit category/subtype; report category false offers independently. Missing optional color/subtype labels are not measured. The runner rejects shared groups across splits, repeated digests, missing consent, unsafe filenames and mismatched hashes. Small cohorts remain exploratory.

Report accuracy = correct offered / all labeled images, coverage = offered / all labeled, precision = correct / offered. Wrong offers and abstentions must remain separate; no manually corrected label counts as automatic success. Compare v2/v3 on the same holdout and report per category, per scene and per subtype, with confusion and absolute counts. Do not choose thresholds or change prompts based on holdout. New vocabulary and taxonomy are not proof of quality.

Review paired before/after segmentation previews against original photos locally. Prefer blinded, independently rated comparisons (background retained, garment pixels lost, edge quality, acceptable/no). Preview availability alone is not segmentation accuracy. Do not claim a 95% quality rate without actual ratings or mask annotations.

## Remaining release gates

- Actual new prototype inference and held-out accuracy; candidate promotion and licensing separate from this branch. Existing correction predictions remain disabled.
- Textured bed/household photos still require real validation and possibly a stronger local segmentation model; no external model integrated.
- Color vocabulary unchanged (including unsupported purple/yellow/orange shades); improve labels only with compatibility and independent evaluation.
- Evaluate outfit quality against 2027.2 via independent human blind preference pairs and multiple contexts. The new compatibility priors and measured swatches are hypotheses; existing internal scores cannot certify human acceptance. Personalization and broader module quality remain separate stages.
- Accessibility, real-photo screenshots, physical-device memory, and full test suite before merge.

**Status: source published; native build, all six new test executions, candidate generation, real-photo benchmarks and device validation pending.** No CI run, no merge, no user photos or model weights committed.
