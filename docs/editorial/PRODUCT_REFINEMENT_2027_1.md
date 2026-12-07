# WearThis 2027.1 — first product-refinement checkpoint

Base integration: `afc108f652ddcff2261e02108f2cb9b0f5d85068` on `codex/wearthis-2027-integration`.
Branch: `chatgpt/product-refinement`. No merge to main.

## What changed

| Area | Source implementation | Native validation |
| --- | --- | --- |
| Today / Outfit Canvas | Role-weighted, compact composition; smaller swap affordances; actual piece images; existing lock, replace and regenerate actions | Pending |
| Recommendation presentation | Attribute-based editorial title; specific color/layer explanations only for reasons returned by PFIE; collapsed supporting reasons, all cautions visible | Pending |
| Quick adjustments | Editorial sheet with all existing refinement intents and piece actions; sequential dismissal/presentation for the replacement and lock sheets | Pending |
| Wear confirmation | Compact checkmark status with 44pt Undo; existing recorded-wear and error handling preserved; no Memoji in this control | Pending |
| Garment naming | Romanian color agreement and subtype/category-based display labels for blank names or untouched rule-generated names; custom and legacy explicit names preserved; no stored-name migration | Pending |
| Regeneration | Preserve retained-item preference and hard eligibility. In ordinary regeneration, apply the existing minimum-quality floor before maximizing changes whenever a qualifying candidate exists; retain honest limited-match fallback if none qualifies. Version FashionRules policy to 6. | Pending |
| Photo Studio review | Explicit original/cutout presentation copy; explain when only the original is available, without blocking import | Pending |

The ranking change fixes an identified ordering defect; it is not evidence that real users prefer the resulting outfits. No scoring weights, model thresholds, taxonomy, prediction flags, photo bytes, storage schema, or calendar algorithms were changed.

## Regression tests authored

- `FashionEngineTests.regenerationQualityGateProtectsGoodAlternativesAndRetainsFallback`
- `FashionEngineTests.regenerationDoesNotSacrificeQualityToChangeMorePieces`
- `SmartImportTests.generatedDisplayNamesRespectKnownColorAndUserNames`
- `FashionFlowTests.testEditorialQuickAdjustmentsOpensReplacementAfterSheetDismisses`
- `FashionFlowTests.testCompactWearConfirmationStillAllowsUndo`

All tests above are new source, not executed results. Keep earlier tests in the suite. Previous integration passes cannot certify this branch.

## Owner's Mac agent: validation-only handoff

The development agent has published the changes. The Mac agent should perform native validation, not redesign or rewrite features.

1. Fetch the branch and open an isolated worktree. Preserve existing local modifications and QA signing configuration.
2. Build the actual latest branch revision with the shared WearThis scheme. Run the full unit/UI suite and the unsigned Release build. Record the exact SHA, Xcode version, destination and result bundles.
3. Reuse the previously verified model-enabled QA setup, only when authorized and already available. Do not silently substitute a model-free QA app or claim release approval. Preserve existing installed wardrobe/photos; do not uninstall or reset user data. If signing/model staging or a safe upgrade is unavailable, report the exact blocker.
4. Capture actual Light/Dark Today with the owner's consented test garments, including the compact wear state, adjustment sheet, replacement and Undo; capture Wardrobe naming and the import review original fallback. Check large text and VoiceOver.
5. Verify the existing PFIE, Smart Import, calendar, collection and tool workflows. Do not change product logic during validation. Report exact compiler diagnostics/test failures and return evidence for the development agent to fix.

Example commands (choose an actual available simulator UDID and fresh result-bundle paths):
```sh
git fetch origin
git worktree add --detach ../WearThis-Refinement origin/chatgpt/product-refinement
cd ../WearThis-Refinement
git rev-parse HEAD
xcodebuild -project WearThis.xcodeproj -scheme WearThis -showdestinations
xcodebuild -project WearThis.xcodeproj -scheme WearThis -configuration Debug \
  -destination 'id=<simulator-udid>' -parallel-testing-enabled NO \
  -resultBundlePath <scratch>/Refinement.xcresult CODE_SIGNING_ALLOWED=NO test
xcodebuild -project WearThis.xcodeproj -scheme WearThis -configuration Release \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

## Next quality gates (not implemented or claimed complete here)

- Foreground segmentation quality: compare current Vision mask on real hanger and flat-lay photos, including near-color backgrounds, sleeves, patterned garments and footwear. Preserve original bytes and record bad masks rather than lower the quality threshold blindly.
- Category/subtype accuracy: independent household-image development and held-out sets; tune only on development data; do not count edited labels as unassisted AI success.
- Outfit diversity and human acceptance: independently rated, context-matched candidate pairs; compare baseline and refined ranking on the same wardrobes; track acceptance, core-piece changes, hard constraints and repeated suggestions. Do not use PFIE's own quality score as a human rating.
- Validate personal learning chronologically against a non-personalized baseline.
- Final native tab-bar density, icon weight, typography, and all 12 screen visual comparisons require actual iOS screenshots. Native tab bar intentionally retained in this checkpoint.

Status: **SOURCE PUBLISHED; XCODE BUILD, TESTS, SCREENSHOTS AND DEVICE VALIDATION PENDING.** No CI run or paid service initiated. Do not merge before validation.
