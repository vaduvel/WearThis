# WearThis maximum capability repair — first implementation checkpoint

Base: 5d3ac2f3bc77fc4b5edcd02197dc30d3cd63173e (Neural Stylist v2.0.2 data pipeline).
This branch is an isolated review candidate, not an accepted product build. No change to main, existing app IDs, real wardrobes, model weights, paid services or experimental activation flags.

## Changes implemented

| Area | Source-level changes | Verification still required |
| --- | --- | --- |
| Smart Label / persistence | Garment decoder reads labelEvidence; malformed label, ontology and attribute provenance throw instead of silently dropping confirmed data. Search includes reviewed brand, size, reference and fiber terms. | Native round trip, backup/restore and migration of populated historical stores. Corrupt evidence now fails closed; user-facing recovery must be verified before release. |
| Unified garment evidence | GarmentIntelligence projects applicable verified canonical attributes, full accepted measured palette and reviewed fiber evidence. Exact compatible pattern, silhouette, fit, length, fabric/texture and warmth reach FashionPiece. Conflicting projections are unknown; no stored fields overwritten. | Run exact native regressions and independent outfit evaluation. More canonical dimensions are retained than are currently scored. |
| Color | Preserve accepted measurements if Marqo agrees; require exact photo/proposal identity, non-estimated profile and agreement of all represented colors for measured coverage. Aggregate measured fractions by color family in ordinary scoring, retain raw measurements in shared evidence. | Independent color/shade/segmentation holdout, profile freshness and conflicting semantic/measurement review UX. Canonical hues outside the legacy color vocabulary remain a separate scoring limitation. |
| Candidate generation / replacement | Contextual refiner preselection replaces UUID prefixes; admit baseline candidates before recipe seeds. Intentional layer search respects requested result limit; replacement rejects ineligible companions and uses holistic evaluation when selected. Wardrobe tools preserve the selected stylist arm. | Native regression for locks, multi-unavailable repair, strict constraints; measure preselection work separately (new trace count), latency and thermal behavior. Default engine remains baseline. |
| Timeless / Signature | Distinguish exact layer arrangements; show a separate possible-but-unverified preview, never save it as a verified collection result. Include rules version in cached signature fingerprint. | Native collection/preview and archive regression, exact stable identity, missing-detail remediation and accessibility. |
| Neural dataset | Preserve exact Academy02 objective labels plus scoped footwear alias; conflicting aliases abstain. Review duplicate inputs without ID shortcuts; zeroed source dimensions also zeroed in duplicate audit. Historical assessment may not overlap train or validation. | Run on all actual owner datasets and independent visual holdouts; broad labels still not force-mapped. |
| Neural training | Mask nine source/reliability input features by default inside the model, retain provenance in audit. Explicit --include-source-features is diagnostic only. Visual-only arm requires fully visual training rows with overall supervision; visual model selection requires a shared fully visual validation cohort. Mixed/hybrid and visual-only training cohorts are reported separately. | Retrain on actual pinned Marqo vectors, compare on common independent validation and test cohorts. No production checkpoint selected. |
| Neural runtime | Host-only NeuralPFIEInput now uses actual FashionPiece, canonical attributes, color coverage, assigned roles, context and matching photo-revision visual evidence. Unobserved actions and worn geometry stay unknown. | Mac host compilation with actual assets, Core ML export and parity, iOS integration and physical profiling. Caller still owns verified Marqo extraction/cache and priority bands. |

## Executed independent tests (Linux host, 2026-12-09)

- Python `python -m unittest -v test_data_pipeline.py`: 13/13 passed. New tests include source invariance and zero source-feature gradient, same-tensor/different-ID exclusion, historical/validation overlap rejection, Academy label mapping and visual cohort gate. The five edited Python source files were compared to the exact Git blobs after publishing.
- `run_contract_checks.sh`: 12/12 dimensions with nonzero input gradients on mechanical fixtures; 13 Python–Swift encoder parity records, 449748 numeric values, maximum absolute delta 2.1475982658891724e-08 (tolerance 1e-06). This is the portable feature encoder, not the native app or Core ML runtime.
- Metadata-only diagnostic training using owner W03 (56 supervised comparisons) and WT04 (57 pretraining comparisons), two epochs, one seed, all requested arms. Earlier smoke ran four arms, including visual-only without vectors. Final runner correctly skipped marqo_relational; metadata_linear, metadata_relational and hybrid_relational completed. No validation cohort, no selected checkpoint, no independent quality claim. Synthetic vector in a unit fixture only tests the gate, not visual generalization.
- No Xcode/iOS SDK or physical device was available to this host. New Swift tests and runtime bridge were authored but not executed or claimed as passing. No hosted CI or paid service invoked.

## Remaining work — not closed

1. **Native gate first:** fetch this exact branch in a separate Mac worktree. Run the existing WearThis and WearThis Private Beta schemes, with the appropriate pinned resources for model-gated tests. Run all native unit/UI suites, including new SmartGarmentLabelTests, CanonicalGarmentTaxonomyTests, FashionEngineTests, HolisticStylistTests, MarqoBetaProviderTests and TimelessSignatureTests. Fix compile or test failures on this branch before any merge. Confirm recovery of malformed optional evidence without data destruction and backup/restore on an isolated store.
2. **Finish real garment attribute intelligence:** evaluate extraction of visible pattern, shape, neckline, waist, texture, footwear properties and other applicable fields with pinned Marqo. No body fit, fiber composition or comfort guesses. Populate missing data on existing garments via explicit reviewed suggestions; never overwrite manual choices. Full visual taxonomy remains opt-in because prior evaluation regressed.
3. **Complete styling-state and shared scoring:** add explicit native wear-state representation/UI (tuck, cuff, closure, belt, sleeve actions), persistence and versioned identity. Map actual wearer intent and action feasibility, preserve locks and care gates. Extend TasteFeatures with versioned replay/migration and common style scoring for Today/Replace/Compare/Timeless/Before You Buy/Optimizer/packing/calendar. Validate independent stylist benefit before activating PFIE 2.1 or neural ranking. Recipe/critic diagnostics should not be confused with ordinary rank.
4. **Search/packing/purchase:** measure candidate recall versus exhaustive oracle on small closets and adaptive latency on large ones. Improve optional-piece preselection, approximate-search receipts, packing diversity and purchase similarity with verified embeddings; do not inflate combination counts.
5. **Capture and photos:** validate blur/framing, near-duplicate perceptual detection with manual review, multi-object footwear mask selection, exact mask color provenance and physical thermal behavior; do not enable unvalidated Lab segmentation gates.
6. **Neural learning:** import full Academy02 and all available synthetic/real data, run field coverage, source disjoint and perceptual-near-duplicate audit; support direct positive suitability supervision only with valid objective labels and suitable loss; independent real worn-outfit pairs. Run common visual validation and heldout evaluation, source-feature ablation, role/context/visual-only baselines, checkpoint export and actual iPhone latency. Full application Marqo cache and model integration still pending.
7. **Product QA:** preserve user-approved offline-first/no required external AI. WeatherKit, cloud, commercial rights and optional integrations remain owner decisions; not auto-activated. Validate camera and Photos permission, real import, 24-photo retry/interruption/resume, label persistence, full backup/restore, notifications, accessibility, and exact saved wardrobe digests. Native and subjective quality evidence required before release.

## Mac execution

From the repository root in an isolated worktree:
```bash
python3 -m unittest discover -s tools/neural-stylist-v2 -p test_data_pipeline.py
bash tools/neural-stylist-v2/run_contract_checks.sh /tmp/wearthis-capability-contract
bash tools/neural-stylist-v2/runtime/test_pfie_bridge.sh
xcodebuild -list -project WearThis.xcodeproj
```

Use a supported simulator/device and the correct local model assets for the full native tests. Run the bridge again with the newly exported experimental checkpoint after actual training. Never use a diagnostic checkpoint as evidence of product quality or enable it by default. Update the master registry and validation matrix with **actual** evidence and exact revision as tests complete.


## Second implementation checkpoint — 2026-12-10

This section supersedes earlier "pending implementation" descriptions only where stated. The native release gate is unchanged.

- OutfitWearStyle persists explicit tuck, closure, sleeve, cuff and belt decisions. Styling identity is centralized in Outfit; existing garment-set wear counts retain their historical meaning. Editor, signature looks, cache, retained-piece generation, repair, taste and experimental neural inputs consume explicit wear states. Feasibility on a real body is not inferred.
- TasteFeatures v2 adds verified construction and explicit wear-state signals; existing v1 events remain replayable, model checkpoint version changes. Journal feedback is explicit and revocable; thermal learning requires selected temperature and exposure. Full cross-module ranking equivalence and actual taste benefit remain unverified.
- A bounded, private, disposable 768-dimensional cache reuses pinned Marqo vectors from the exact prepared-image digest. It is not included in wardrobe backup. Before You Buy uses cached vectors when available; absence does not cause a wardrobe-wide inference pass. No automatic activation of a neural ranker.
- Smart Import warns of conservative near-copies using image structure, color and aspect, never silently deleting or blocking an import. Low-detail advice is conservative, not a validated general blur/framing detector.
- Wardrobe manifest rejects duplicate garment identities and malformed classification. Backup preflight uses the live manifest decoding contract. Added typed export/restore regression for styling and journal feedback. All new native tests await Xcode execution; no real user data modified.
- A separate optional Marqo attribute head trainer covers a maximum of 19 visible categorical dimensions. Exact image/garment deduplication, source-group separation, pinned vector contract, human-confirmed real validation/test labels and per-class selective margin are required by the manifest contract. The bank is candidate-only: manifest assertions do not authenticate the images/vectors, omitted ontology classes can be out of distribution, and no open-set or independent real-photo performance has been established. Native suggestions are applicable only, protect existing confirmed fields and require user review. Optional bank is staged in BetaDebug only, not release. No bank or model weights committed.
- Executed on Linux: 6/6 test_attribute_heads.py tests, generated mechanical vectors only. Includes validation abstention, independent test report, split leakage, synthetic validation rejection, bad encoder and duplicate photo rejection, nonunit vector rejection. The synthetic fixture uses real_photo metadata solely to exercise the loader. No native build or real-photo evaluation.

Reproduce the attribute tests and train only with a reviewed private manifest:
```bash
python3 -m unittest discover -s tools/neural-stylist-v2 -p test_attribute_heads.py
python3 tools/neural-stylist-v2/train_attribute_heads.py --data /private/attribute_manifest.jsonl --ontology WearThis/Fashion/TaxonomyAssets/GARMENT_ATTRIBUTE_ONTOLOGY.json --out .build/attribute-heads
```
For a reviewed candidate bank use WEARTHIS_STAGE_ATTRIBUTE_HEADS=1 on the BetaDebug build and explicit launch argument -wearthis-attribute-heads. Do not select or enable a bank in release before independent evidence.

Remaining: compile and run full native suites including all new tests; physical-device import, cache, backup, accessibility and offline benchmarks; full real attribute extraction/coverage and head training; all-decoder audit and recovery UX; common scoring beyond currently connected paths; candidate oracle/latency/packing; full neural training on reviewed data and on-device integration. PR8 is one integrated experimental candidate, not all historical branches merged. No main merge or production acceptance.


## Third checkpoint — consolidated styling, evidence and experimental native route (2026-12-10)

- Today, Compare, repair and regeneration retain explicit wear-state for surviving pieces before scoring. A separate wear-style reference avoids treating context as an exclusion. Feedback identity distinguishes styled variants without changing garment-set wear counts.
- Optional per-request style direction reaches common PFIE scoring and supported neural context tokens. Unsupported context labels (including generic going-out) remain unknown; no fabricated inputs.
- Explicit Beta cache preparation covers up to 512 existing eligible photos, at most 24 new analysis attempts per session; cancellation, thermal checks and current photo-revision checks apply. No automatic sweep, wardrobe reimport or remote analysis. Cache is bounded and disposable.
- TasteFeatures v3 reserves a feature per family before magnitude-based truncation. Previous event versions remain supported.
- Training guards detect exact normalized vector reuse and shared source/evidence across partitions and staged pretraining/main data. Coverage is based on actual target masks, not mere presence of text labels. Exact-vector checking is not a general near-duplicate detector.
- Neural Core ML export requires fresh output, validation selection and prediction parity for an experimental staging receipt. Model files and canonical schema are SHA-256 checked, with bounded size, no symlinks. No checkpoint is included in Git.
- The four existing neural Swift files are referenced by both the checked-in Xcode project and XcodeGen spec. BetaDebug can optionally rerank a fixed 2–12 candidate asynchronous Today/Style Item pool, without refinement or explicit layering. Only contiguous protected priority groups may be reordered. Missing evidence, unsupported requests, invalid artifacts, cancellation or thermal pressure fall back to PFIE. The synchronous result path and other modules are not neural. No default activation.
- Optional-piece search now spends available budget beyond the original first four options, without exceeding the existing operation limit or weakening locks, eligibility or insertion criteria. A small-wardrobe regression is added, but exhaustive quality/recall and device latency comparisons remain open.

### Reproduce

```bash
python3 -m unittest discover -s tools/neural-stylist-v2 -p test_corpus_integrity.py
python3 -m unittest discover -s tools/neural-stylist-v2 -p test_runtime_assets.py
```

Six corpus-integrity tests and four asset-integrity tests passed on Linux using mechanical fixtures. These tests are not model training, Core ML execution, native compilation or aesthetic validation. Verify full native suites on macOS, then physical iPhone offline behavior.

After training and selecting a new checkpoint using the private, separated corpus, follow the current export CLI, provide its actual validation metrics and parity dataset, and use a fresh output directory. Stage its compiled directory with `python3 tools/neural-stylist-v2/runtime_assets.py <export>/compiled --stage .build/neural-stylist-v2`. Build BetaDebug with `WEARTHIS_STAGE_NEURAL_STYLIST=1` and launch explicitly with `-wearthis-neural-rank`. Compare the neuralTrace route, baseline fallback, locked pieces, quality floor and device latency. No release staging.

W03's 23 standalone synthetic suitable-candidate labels are not explicit negatives and remain separate from pairwise training. A calibrated absolute suitability objective, full W03–W06/Academy migration, broader attribute/real-photo coverage, exhaustive small-closet oracle, independent real-outfit evaluation, full cross-module integration and native QA remain open. No user wardrobe modified and no main merge.

## Editorial native UI pass (2026-12-10)

Source: owner-provided WearThis_Prototype_Standalone(3).html (Editorial 2027, 64 review routes, demo data). Implemented in existing SwiftUI views, not WebView or simulated JS. Four native tabs retained. Adaptive palette closer to the supplied prototype, rectangular editorial buttons, real wardrobe imagery, existing saved data and backend actions.

- Today: per-request direction menu, explicit conditions, current-outfit-first comparison, real candidate diffs and guidance, compact favorite action, styling summaries, tomorrow preparation only when a planned look actually exists. Conditions create a new draft rather than automatically changing a recorded wear. No fake neural scores.
- Builder: real photographs, selection count, lock preservation, editable draft occasion and conditions, complete vs intentional layering, fixed CTA. The unsupported partial-output modes in the HTML (only bottom / only shoes as standalone results) are not claimed as supported; use existing piece replacement in the editor.
- Style: grouped collections, direct Signature and Favorites entries, journal, optimizer, purchase and packing, settings/analysis and backup. Existing Timeless route retains signature access for compatibility.
- Wardrobe: direct collections/favorites/care filter; Plan: real journal shortcut and plan cards. Favorites use current photo previews when available, archived names remain.
- Added a UI regression for current-outfit comparison and retained the layering switch test contract. No Xcode build, simulator screenshots, device UI testing or full 64-route visual parity claimed. No model weights, user wardrobe or main changes.
