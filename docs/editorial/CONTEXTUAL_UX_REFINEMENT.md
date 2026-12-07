# WearThis 2027.1 — contextual UX refinement (2027.2 checkpoint)

Baseline: `e403d7b764c4bd132d3bdc40e45c41f1693e718f`, as shown in the owner-provided six-page Native Screens PDF. Page 1 is a physical iPhone 13 Pro with the existing QA wardrobe; pages 2–6 use an isolated seven-item simulator fixture without personal photos. This is a limited screenshot review, not live usability or accessibility certification.

| Evidence | Finding | Source change or remaining action |
| --- | --- | --- |
| p.1–2 Today | Main wear status now compact, actual photos render. Alternate/adjust controls fall below the initial viewport. Garments still look separated. | Reduce Today vertical spacing; keep the two key secondary actions together. Real-device composition/size review remains open. |
| p.3 Quick adjustments | Clearer dedicated sheet. Immediate intents and navigation appear similar. | Preserve functioning sheet; assess intent results and no-improvement messaging with a real wardrobe. |
| p.4 Replacement | Winter context offers sandals with no seasonal qualification. | Group allowed replacement candidates by stored/inferred season, warn when there are no seasonal alternatives, and require explicit confirmation for another-season manual choice. Do not reintroduce strictly excluded items. |
| p.5 Wear / Undo | Compact confirmation improves space, but three alternative-related controls and the generic AI label compete. | Distinguish single regeneration ("Altă ținută") from noncommitting comparison ("Compară variantele"); label the optional Apple Intelligence action explicitly and make it tertiary. Filter cached comparison alternatives against current outfit, locks, and completeness. |
| p.6 Wardrobe | Useful filters/layout and coherent colors. Seven placeholders cannot validate photo quality. | Retain current wardrobe controls; evaluate with real photos and a larger closet before redesigning. |

No changes to scoring weights, model flags, taxonomy, image files, storage schema, or production navigation. Original 2027.1 branch remains unchanged.

## Regression tests authored

- FashionEngineTests.manualSeasonalReplacementGroupingPreservesOrderAndOverrides
- FashionEngineTests.manualSeasonalReplacementNeverRestoresStrictlyExcludedItems

## Native acceptance (not executed here)

1. Build this exact branch in an isolated Mac worktree; run all existing unit and UI tests plus new unit tests.
2. On fixture, set winter, non-strict; choose footwear replacement. Verify only other-season sandals are marked appropriately, no eligible-season option message appears when appropriate, Cancel changes nothing, explicit override replaces only unlocked footwear. In strict season, sandals must not appear. Repeat with all seasons enabled and with a user-confirmed winter override.
3. On Today with/without Apple Intelligence, verify Altă ținută and Ajustează remain reachable and comparison excludes current outfit and candidates violating locks. Changing conditions clears stale comparisons. Compare opens without saving a wear; choosing a preview changes only selection. Existing wear Undo remains available.
4. Capture Today on physical iPhone using real wardrobe and Light/Dark simulator, replacement warning, confirmation dialog, comparison and wardrobe. Check large text, VoiceOver and control reachability. Verify existing QA model configuration and compare wardrobe file hashes before/after any owner-authorized upgrade. Do not uninstall, reset, or replace original WearThis.
5. Report exact compiler diagnostics, test results, screenshot evidence. Do not edit product source or merge.

Status: source published, native build/tests/physical validation pending. Segmentation accuracy, complete taxonomy, independent outfit preference evaluation, all 12 real-photo screen states and competitive usability benchmarks remain separate gates.
