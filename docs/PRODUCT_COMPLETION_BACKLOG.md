# WearThis product completion backlog

References: [registry](MASTER_FEATURE_REGISTRY.md) · [integration order and blockers](PRODUCT_COMPLETION_AUDIT.md) · [validation matrix](VALIDATION_COVERAGE_MATRIX.md).

Stable IDs map to the master registry. P0 = core behavior, data integrity, regressions or release-critical quality; P1 = advanced completion, polish and accessibility; P2 = optional changes after the stable candidate, separate review and explicit owner authorization. An item with validated historical behavior can still require a candidate rerun. Keep deferred features visible; do not activate them to satisfy the list. “Acceptance” requires measured outcomes and exact evidence scope, not implementation or a checked box.

## Wardrobe

| ID | Priority | Dependencies | Action and acceptance |
| --- | --- | --- | --- |
| WT-WARD-01 | P0 | WT-WARD-12 | Phase 1 standard single correction/save and direct refined fixture persistence passed. Repeat with an approved actual Photos image on the physical candidate. |
| WT-WARD-02 | P0 | WT-WARD-01, WT-WARD-12 | Phase 1 passed synthetic 24/25 cap, selective save, one retry and reopen. Still capture physical cold/warm 1-, 20-, 24-photo throughput, background/resume, peak memory and failure handling. |
| WT-WARD-03 | P0 | WT-WARD-01 | Phase 1 confirmed restricted picker opens. Use approved app-independent photo fixtures for fresh single/batch selection, cancel/no writes and delivered-byte verification. |
| WT-WARD-04 | P0 | WT-WARD-01, WT-WARD-03 | Phase 1 verified Camera opens with existing permission. On an isolated device or with an approved target, exercise fresh allow/deny, shutter, cancel and retake; verify orientation and persistence. |
| WT-WARD-05 | P1 | WT-WARD-12 | Find accented/unaccented terms and combine category/season/wear/collection with a populated wardrobe |
| WT-WARD-06 | P1 | WT-WARD-05 | Switch grid/list with live filters, verify identical item set and deterministic alphabetical/recency order |
| WT-WARD-07 | P1 | WT-WARD-12 | Favorite/unfavorite, create/rename/delete collections, move memberships and relaunch without affecting unrelated garments |
| WT-WARD-08 | P0 | WT-WARD-09, WT-WARD-12 | Toggle available and sold, verify exact filters, exclusions and future repair; relaunch and compare history |
| WT-WARD-09 | P0 | WT-WARD-12 | Confirm duplicate and distinct outfits across dates, undo one, verify exact counts and unchanged remaining history after relaunch |
| WT-WARD-10 | P0 | WT-WARD-08, WT-WARD-12 | Recategorize a used piece, retain compatible/manual fields and stable IDs, keep invalid look on date until explicit repair |
| WT-WARD-11 | P0 | WT-WARD-02, WT-WARD-12 | Exact repeats warn in batch and across wardrobe; keep/discard explicit; document manual handling of near duplicates |
| WT-WARD-12 | P0 | — | Phase 1 passed legacy on-disk read/reopen and populated byte-exact rollback. Remaining: standard signed upgrade/downgrade, interruption/backup matrix and safe block for unsupported new enum values. |

## Smart Import

| ID | Priority | Dependencies | Action and acceptance |
| --- | --- | --- | --- |
| WT-IMP-01 | P0 | WT-WARD-01 | Freeze candidate and meet agreed precision/coverage thresholds on independently labeled photos without speculative categories Use 40 independently labeled calibration and 60 fresh holdout before a promotion decision. |
| WT-IMP-02 | P0 | WT-IMP-01 | Establish independent per-category confusion/abstention results and verify category changes invalidate incompatible subtype Same disjoint evidence as category; freeze scope-level abstention and disclose coverage. |
| WT-IMP-03 | P0 | — | Verify readable Romanian names for known/unknown attributes and preserve custom names through corrections and new images |
| WT-IMP-04 | P0 | WT-PHOTO-01 | Freeze and label positives and hard neutrals; report confusion, mask-conditioned outcomes, coverage and regressions before promotion |
| WT-IMP-05 | P0 | WT-IMP-04 | Use a balanced independent positive/empty set, report exact-set plus TP/FP/FN and keep known false accents visible |
| WT-IMP-06 | P1 | — | Verify manual round-trip and independent semantic ratings/abstention before enabling autosuggestions for release |
| WT-IMP-07 | P1 | WT-IMP-06 | On native devices populate every field, change subtype without overwriting manual values and verify unknowns remain unknown |
| WT-IMP-08 | P0 | WT-IMP-02 | Test human season labels and outfit viability across all 20 contexts without silently admitting inappropriate pieces |
| WT-IMP-09 | P0 | — | Edit multiple fields, request reanalysis, accept only one, verify others and provenance unchanged across relaunch |
| WT-IMP-10 | P0 | WT-IMP-09 | Native batch confirm only ready entries, retain failed/duplicate rows, retry and confirm without copies Thermal pause, cancel and retry implemented; keep interrupted native/batch admission QA open. |
| WT-IMP-11 | P1 | WT-IMP-01, WT-IMP-02, WT-IMP-09 | Observe chronology and privacy with local real corrections, verify undo/reset isolation and freeze-off unless holdout shows measurable value |

## Photo Studio

| ID | Priority | Dependencies | Action and acceptance |
| --- | --- | --- | --- |
| WT-PHOTO-01 | P0 | WT-WARD-03 | Evaluate independently outlined masks for retained background, missing garment and transparency, with abstention and controls |
| WT-PHOTO-02 | P0 | WT-PHOTO-01 | Verify RGB/alpha on full and thumbnail across thin fabric, hard light and variable background; verify original/MIME fallback |
| WT-PHOTO-03 | P0 | WT-PHOTO-02 | Phase 1 new refined item retained source SHA, original and derived files after relaunch. Check camera-delivered and legacy rows, corrupt derivation and approved candidate product route before promotion. |
| WT-PHOTO-04 | P1 | WT-PHOTO-02, WT-PHOTO-03 | Change separate positions, replace, restore, reopen and compare source hashes/masks plus old evidence invalidation |
| WT-PHOTO-05 | P1 | WT-PHOTO-01, WT-PHOTO-03 | Compare blind masks and runtime support across models, keep compare-only unless independently superior |
| WT-PHOTO-06 | P1 | WT-PHOTO-01, WT-PHOTO-03 | Keep out of default; confirm memory safety and independently better edges if proposing promotion |
| WT-PHOTO-07 | P1 | WT-PHOTO-01, WT-PHOTO-03 | Verify selected subject, no unselected objects and conservative fallback for invalid taps |
| WT-PHOTO-08 | P1 | WT-PHOTO-07 | Explicit acceptance/rejection; evaluate nearby objects and unpaired shoes; require reliable color before any autopopulate Verify withheld accents against independent masks; preserve explicit review. |
| WT-PHOTO-09 | P2 | WT-PHOTO-07 | On supported device with ready assets perform positive/negative edits and undo, compare mask and timing, verify missing-asset fallback offline |
| WT-PHOTO-10 | P1 | WT-PHOTO-05, WT-PHOTO-06, WT-PHOTO-07, WT-PHOTO-08, WT-PHOTO-09 | Compare frozen policy and controls on independent labels; never replace by availability alone; keep auto disabled without owner gate |
| WT-PHOTO-11 | P1 | WT-PHOTO-03, WT-PHOTO-04, WT-WARD-12 | Persist across native relaunch, preserve entire identity graph/confirmed fields and bound derivative storage |
| WT-PHOTO-12 | P1 | WT-PHOTO-11 | Phase 1 basic image-origin swipe preserved selection. Retest exact pair-preview → Undo → swipe repeatedly with assistive touch and test other cancellation/undo and asset-loss scenarios; no speculative fix. Complete assistive retest and archive exact scroll-versus-mark cases. |
| WT-PHOTO-13 | P1 | WT-PHOTO-08, WT-PHOTO-11 | Phase 1 verified new refined derivation persisted; retain manual fields and verify independent palette/false-accent behavior before any promotion. Require independent palettes with challenging denim and negative footwear accents. |
| WT-PHOTO-14 | P1 | WT-PHOTO-01 | Verify native copy, cancel/skip, accessibility and garment guidance comprehension in moderated photo sessions |
| WT-PHOTO-15 | P1 | WT-PHOTO-01, WT-PHOTO-03 | Native mixed controls confirm original-first behavior, texture/clipping rejection, preserved pale edges and safe color abstention before any result is suggested without review |
| WT-PHOTO-16 | P2 | WT-PHOTO-03, WT-PHOTO-08, WT-PHOTO-12 | Research lane only; keep disabled by default. Require disjoint dense-mask holdout, blinded assisted workflow and resource closure. See [Phase 2](NEXT_GENERATION_AI_BENCHMARK_PHASE_2.md). Keep only as optional guided research; no default path or release clearance. |

### PFIE

| ID | Priority | Dependencies | Action and acceptance |
| --- | --- | --- | --- |
| WT-PFIE-01 | P0 | WT-REL-09 | Run frozen candidate across human protocol and rerun conflicted/missing-role scenarios on final Lab. |
| WT-PFIE-02 | P0 | WT-PFIE-01; WT-REL-09 | Run ablation by factor and context with independent human ratings; preserve manual fields and no-guess behavior. |
| WT-PFIE-03 | P0 | WT-PFIE-01; WT-REL-09 | Phase 1 three populated occasion UI round-trip passed. Still independently validate hard dress-code and strict eligibility cases. |
| WT-PFIE-04 | P0 | WT-PFIE-01 | Retest strict footwear exhaustion with v2/v3 and independently labeled scenarios; do not silently relax constraints. |
| WT-PFIE-05 | P0 | WT-PFIE-01 | Physical run with remaining-only, exhausted, saved Today and strict season cases. |
| WT-PFIE-06 | P0 | WT-PFIE-05; WT-UX-08 | Phase 1 trousers lock survives populated replacement and candidate choice. Exercise multi-item locks, release, invalid lock and assistive action. |
| WT-PFIE-07 | P0 | WT-PFIE-03; WT-PFIE-06 | Phase 1 passed choosing from a populated replacement list with trousers locked. Remaining explicit-save, cancel/no-write and eligibility persistence matrix. |
| WT-PFIE-08 | P1 | WT-PFIE-05; WT-PFIE-06 | Phase 1 exact simulator assertion and physical synthetic comparison passed. Still verify real-photo wardrobes, datastore compare/cancel manifest and distinct explicit wear path. |
| WT-PFIE-09 | P1 | WT-PFIE-05; WT-PFIE-06 | Exercise intent states and undo in Light/Dark using known and unknown metadata; preserve saved look. |
| WT-PFIE-10 | P0 | WT-PFIE-01; WT-REL-09 | Compare repetition and acceptance under same scenario order, constraints and wardrobes; explain strict scarcity without lowering constraints. |
| WT-PFIE-11 | P0 | WT-PI-03 | Capture repeat/reverse-date scenarios and manifest round-trip on frozen candidate. |
| WT-PFIE-12 | P1 | WT-PFIE-01; WT-REL-09 | Audit reason provenance with unknown metadata, empty results and low quality across five real wardrobes. |
| WT-PFIE-13 | P2 | WT-PFIE-01; WT-REL-06; WT-REL-09 | Test supported phone and unavailable locale/settings plus app cancellation; compare blind rerank arm before promoting. |
| WT-PFIE-14 | P2 | WT-PFIE-01; WT-REL-01; WT-REL-02; WT-REL-08; WT-REL-09 | Do not turn on production scoring; evaluate isolated human-rated candidate arm after provenance and resource gates. |
| WT-PFIE-15 | P2 | WT-PFIE-04; WT-REL-05 | Keep disabled; request owner scope only if forecast becomes a release requirement. |

### Personal intelligence

| ID | Priority | Dependencies | Action and acceptance |
| --- | --- | --- | --- |
| WT-PI-01 | P0 | WT-PI-05 | Run full active/reversed/undo path in isolated populated device wardrobe; fail if duplicate writes. |
| WT-PI-02 | P0 | WT-PI-01; WT-PI-07 | Verify offline context switch and add held-out context labels to chronological protocol. |
| WT-PI-03 | P0 | WT-PI-01; WT-WARD-09 | Run one actual isolated wear, repeat tap, plan, compare and undo with event counts before/after. |
| WT-PI-04 | P1 | WT-PI-05; WT-PI-07 | Validate zero/sparse/mature profiles on consented wardrobes and ensure accessibility and truthful copy. |
| WT-PI-05 | P0 | WT-REL-07; WT-REL-08 | Repeat recovery fixture and measure actual phone responsiveness and storage; watch cancellation race with reset. |
| WT-PI-06 | P0 | WT-PI-05; WT-REL-07 | Run disable, relaunch, undo/reset and independent correction-setting checks on isolated data. |
| WT-PI-07 | P0 | WT-PI-01; WT-REL-09 | Collect deidentified dated preference pairs; freeze candidate and evaluate using existing protocol with no leakage. |

### Advanced tools

| ID | Priority | Dependencies | Action and acceptance |
| --- | --- | --- | --- |
| WT-TOOL-01 | P1 | WT-PFIE-01; WT-UX-07 | Exercise optimizer on small/large consented physical QA wardrobe with measured coverage and proper empty state. |
| WT-TOOL-02 | P1 | WT-PFIE-01; WT-REL-07 | Native add/discard with duplicate attempt and manifests; compare populated result visually using consented sample. |
| WT-TOOL-03 | P1 | WT-PFIE-01; WT-TOOL-05; WT-REL-08 | Rerun feasible and impossible trips, laundry/limits, conflict retry, reopen and data integrity on current device. |
| WT-TOOL-04 | P1 | WT-PFIE-05; WT-PFIE-06 | Exercise multiple true roles and unavailable item with real-photo device wardrobe. |
| WT-TOOL-05 | P0 | WT-REL-07; WT-PFIE-05 | Validate draft/save/move/conflict and exact unaffected dates with native relaunch and DST fixture. |
| WT-TOOL-06 | P1 | WT-TOOL-05; WT-REL-06 | Native notification run with isolated schedule and device owner consent; test DST and denial. |

### UX

| ID | Priority | Dependencies | Action and acceptance |
| --- | --- | --- | --- |
| WT-UX-01 | P1 | — | Review representative true-photo states against editorial intent, not screenshot counts; remediate only observed differences. |
| WT-UX-02 | P1 | WT-UX-01 | Run all-route physical Light/Dark pass and maintain screenshots without personal fixtures. |
| WT-UX-03 | P1 | WT-PFIE-07; WT-UX-01; WT-UX-08 | Review populated photo boards at multiple sizes, including missing crops and comparison. |
| WT-UX-04 | P1 | WT-PFIE-01 | Run clean-app, zero/partial/complete, photo denial/retry and first look on isolated phone. |
| WT-UX-05 | P1 | WT-REL-07 | Finish native latest batch selective save, partial failures and undo, plus compact wear with VoiceOver. |
| WT-UX-06 | P1 | WT-UX-04; WT-TOOL-01; WT-TOOL-02; WT-TOOL-03 | Walk empty, partial and populated result states in all tools and verify CTA returns correctly. |
| WT-UX-07 | P1 | WT-UX-01 | Run copy inventory and human Romanian walkthrough; log every unlocalized error or overflow. |
| WT-UX-08 | P1 | WT-UX-01; WT-UX-02; WT-UX-05 | Walk every core/advanced flow with VoiceOver, 2 sizes and both modes; investigate any recurring selector hittability. |
| WT-UX-09 | P2 | WT-UX-08 | Verify no distracting animation when Reduce Motion enabled; scope remaining swipe/haptics only after P0/P1. |
| WT-UX-10 | P1 | WT-REL-09; WT-UX-01 | Collect real task metrics using controlled starts and report verified duration plus blocked/completed state. |

### Release

| ID | Priority | Dependencies | Action and acceptance |
| --- | --- | --- | --- |
| WT-REL-01 | P0 | WT-REL-02 | Validate candidate artifact checksums and runtime fallback; seal release exclusion until approval. |
| WT-REL-02 | P0 | — | Keep weights out of production until upstream/notice and owner approval; avoid circular gate by approving rights before model packaging. |
| WT-REL-03 | P0 | — | Run full local RC matrix and perform artifact comparisons; no hosted CI spend without owner authorization. |
| WT-REL-04 | P0 | WT-REL-03; WT-REL-07 | Check release signing/deployment profiles and exact addresses privately; no production overwrite. |
| WT-REL-05 | P0 | WT-REL-03 | Audit default and optional network behavior, permissions, model license and app privacy declarations on frozen release. |
| WT-REL-06 | P0 | WT-REL-04 | Obtain safe additional physical devices and validate feature/fallback matrix. Do not equate simulator with hardware. |
| WT-REL-07 | P0 | — | Freeze snapshots and exercise older supported migrations, damage/recovery and no unrelated writes on authorized isolated store. Test downgrade with additive subtype cases first; block unsafe restore/reopen rather than claiming backward readability. |
| WT-REL-08 | P0 | WT-REL-03; WT-REL-06 | Run repeatable physical benchmarks and compare slow-path gates to release budgets; archive full conditions. |
| WT-REL-09 | P0 | — | Ask owner for consented local wardrobe study and independent reviewers; archive protocol labels/decisions privately without fixtures in Git. |
| WT-REL-10 | P0 | WT-REL-02; WT-REL-03; WT-REL-04; WT-REL-05; WT-REL-06; WT-REL-07; WT-REL-08; WT-REL-09 | Prepare an offline distribution checklist and validation; no upload or shipping until approved. |
| WT-REL-11 | P2 | WT-REL-05 | Retain historical decision in registry, do not implement sync/server or purchase APIs this cycle. |

## AI Engine Finalization

See [Finalization evidence](AI_ENGINE_FINALIZATION.md). Existing experimental flags stay off by default; no promotion. Marqo stays research-only, mixed INT8 was not optimized further, and BiRefNet remains the existing benchmark adapter.
