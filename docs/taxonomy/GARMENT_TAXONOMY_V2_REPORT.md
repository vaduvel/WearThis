# WearThis Taxonomy 2.0: experimental integration

## What was implemented

1. **Smart Review release gate** (`495e170`): a single identified sheet payload carries both garment ID and review mode. The edit-only fallback no longer shares Skip's accessibility identifier. The targeted XCUITest passed on first open, after partial saving, and after reopening in Dark mode (three saved, none pending).
2. **Domain and additive migration** (`df7bdb7`): 152 original machine-readable types within 16 families, 40 typed attributes with per-type applicability, 16 color families including Other, and 34 shades. Eight compact wardrobe groupings retain their wire representation. Thirty of the 42 legacy subtype codes admit exact identity projection; 12 retain their ambiguity. Projects old data read-only; invalid optional ontology values do not erase existing garment, photo, availability, user correction, outfit or history.
3. **Recognition and careful rollout** (`35725db`): the existing encoder and original banks are unchanged. A signed-resource-compatible, SHA-checked 202-vector overlay scores localized canonical candidates under a BetaDebug flag; no autonomous promotion. Existing consent-gated Gemini request can return scoped visual evidence without an extra call. Manual confirmation wins; model evidence is not silently persisted. No new training or live API calls. The optional overlay remains an experiment.
4. **PFIE integration** (`e2d501a`): verified canonical evidence can assign a role or exclude a private/specialized item from everyday recommendations. Outfit layering checks use explicit evidence instead of guessing fit. Experiment stays in the existing shadow surface. The actual historical 30 scenarios and separate 40-item replay (14 feasible, three expected negatives) retained identical pre-taxonomy order, scores and hard constraints.
5. **Minimal editing UX** (`6705497`): category-scoped, searchable Romanian/English type picker and a warehouse type filter, explicit primary family and shade, and optional applicable construction, fit, material, patterns and functional details. Unknown optional answers never add a required tap. A manually confirmed valid ontology color does not block import solely because its older color projection is Other.

## Real recognition result

The [measured replay](TAXONOMY_RECOGNITION_REPORT.md) used the same archived embeddings for 99 Vinted photographs and 14 guided photographs. It does **not** justify auto-replacing the default subtype bank. On the strict Vinted exact mapping subset, the old bank got 42/48 canonical identities right; the candidate got 24/48. On the five guided exact identities, both got 3/5 with different errors. Primary color uses the same validated legacy path and retained 69/81 scorable Vinted and 11/11 guided. New shade and unfamiliar type accuracy is **not established**. The report and [CSV](TAXONOMY_RECOGNITION_BENCHMARK.csv) disclose separate denominators and raw ranks; no seller-only labels were promoted to new ground truth.

## Where the files are

- `WearThis/Fashion/TaxonomyAssets`: seven production-independent canonical data files; the Swift registry validates their shared version and references.
- [Source policy and decisions](GARMENT_TAXONOMY_V2_AUDIT.md), [structural validation](TAXONOMY_STRUCTURAL_VALIDATION.json) and offline validation script `tools/taxonomy/validate_catalog.py`.
- [PFIE role and rule integration](../pfie/PFIE_TAXONOMY_INTEGRATION_REPORT.md), [physical QA ledger](PHYSICAL_DEVICE_VALIDATION_REPORT.md).
- No new Google billing, external weight/data import, remote push or integration into main. Do not copy a personal wardrobe to a fresh device to run validation.

## Rollback and launch defaults

The branch `codex/wearthis-taxonomy-v2` starts from `020fc64`; source commits above are independent rollback checkpoints. This does not require migrating individual wardrobe files eagerly. Omit the taxonomy recognition flag and bundle staging switch to remove all expanded model evidence while retaining every user-entered value. The pre-taxonomy app ignores additive fields, but a downgrade that saves a legacy file can naturally drop those fields; keep a verified current backup before reverting a device that has received taxonomy edits.

## Acceptance not inferred

Native integrated tests, physical evidence, and visual evidence are reported separately. An independent newly photographed guided set and human judgments are still needed to promote the recognition overlay or alter ranking. Timeless/Your Signature Looks were not found in the pinned app baseline, so no standalone implementation or compatibility verification of those named features is claimed. Outfit refinement and conditional layer evidence were not used to rewrite the main recommendation engine.

## First-class families and linked sets follow-up

- The 16 families are direct category choices in Smart Import (including the first photo preset, focused review and the bulk picker). Wardrobe has a direct horizontally scrollable family filter. The eight older persistent buckets remain a reversible compatibility projection, not the available vocabulary. A confirmed family may be saved without inventing a detailed type.
- Independent family/source metadata preserves known family when type is unknown. A category-incompatible old suggestion is suppressed in the resolved view, without overwriting the old raw record. Coordinated sets edit only references to valid existing garments; members can still be selected individually. Choosing a family alone no longer drops valid set references.
- The second recognition stage compares types within the plausible family. The frozen replay found guided family top-1 improved from 4/5 to 5/5, Vinted family was 43/48 versus legacy 44/48, and routed type was 23/48 versus prior expanded flat scoring 24/48 on Vinted. Conservative family prefills matched 35/35 labeled fixtures where the rule admitted a prefill; type prefills matched 20/21. These coverage-conditioned counts do not measure comprehensive new-type recognition. This new experimental path does not displace trusted legacy output or automatically accept unvalidated new identities. See [family replay](TAXONOMY_RECOGNITION_FAMILY_REPLAY.md).
- PFIE uses confirmed, unanimous family-only roles when no legacy subtype already provides one. On an offline positive fixture, a locked tailoring item and coat both fit the intended roles; the unverified control abstained. All 47 frozen scenario outcomes remained identical in ordinary and shadow modes, with no violations. That validates backwards compatibility, not a population-wide fashion-quality win.
