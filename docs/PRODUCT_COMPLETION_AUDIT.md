# WearThis product completion audit

**Decision: continue closure work; do not merge to main or promote experiments.** This is a documentation-only audit, not a consolidated app candidate or a new validation run. Audited product source: Adaptive Photo Studio `0c63cb940d693a520521aa4e1705ba482bc04439`; previous physical stability reference `336ed41d78fcbddf9442c116f572ac7fe2f835bb`. The two commits have separate evidence scopes.

| Deliverable | Use |
| --- | --- |
| [Master feature registry](MASTER_FEATURE_REGISTRY.md) | Source, implementation, flags, evidence, status and acceptance per stable feature ID |
| [Product completion backlog](PRODUCT_COMPLETION_BACKLOG.md) | Ordered work with dependencies and completion tests |
| [Branch reconciliation](BRANCH_RECONCILIATION_REPORT.md) | Historical changes, ancestry and missing or overlapping behavior |
| [Feature flag matrix](FEATURE_FLAG_MATRIX.md) | Build and runtime defaults, release relevance and promotion gates |
| [Validation coverage](VALIDATION_COVERAGE_MATRIX.md) | Exact evidence scope and test plan, including human judgments |

**Coverage:** 87 stable IDs across eight product areas, with 87 backlog actions. The audit indexes 23 historical PFIE/editorial documents or evidence files and all 11 test files. The reconciliation inventory covers 11 remote branch heads and six open PRs as observed before publishing this docs-only branch. No feature is marked release-ready.

## Method and evidence boundary

This phase read pinned sources and tests, cross-checked Git ancestry and PR metadata, and compared the scope of recorded build, unit, simulator, physical and independent-evaluation evidence. It did not build the product, run application tests, modify flags or user data, collect newly consented datasets, or install anything. This audit commits documentation only. A source/test match establishes that a path exists; a dated test result must name the actual revision/mode; older passes are archival and cannot certify a new candidate. The existing physical Lab validation and the older offline broader app smoke are not interchangeable. Hardware compatibility, consent, blind labels and real preferences cannot be obtained from repository inspection.

## Blockers to release

- **Branch behavior and fixture safety:** PR #4's three divergent commit IDs are already represented by carried patches. Keep the existing copies; prove the behavior on the frozen candidate with dedicated regression tests. Do not blanket merge or cherry-pick. Reconcile only after the owner confirms the Adaptive checkpoint is stable.
- **Signed consolidated candidate:** historical passes relate to distinct hashes, flags, and host builds. Run the entire native user path matrix on the frozen candidate with protected data and production-default flags, including all tools, live notification delivery, migrations and rollback. Validate the approved physical-device matrix separately from simulators.
- **Human outfit quality and preference:** technical scoring does not measure wearability. The PFIE protocol needs at least five distinct consented wardrobes, 100 lawful photos, at least nine eligible scenarios and 100 independent ratings. Collect ratings blind, reject hard violations, require the existing random and simple-comparator gates, and use dated real preference pairs if measuring personalization. See [quality protocol](pfie/QUALITY_EVALUATION.md).
- **Vision and Smart Import:** the sealed 27-image lot is development-only. Freeze first, then evaluate on independently labeled new photos with category, subtype and color denominators, abstentions, wrong labels, and annotated/blind segmentation checks. The Adaptive pair experiment does not justify default promotion: it corrected three primary colors but introduced false accents. Iterative assets, independent mask quality, and release model evidence remain open.
- **Accessibility, compatibility, privacy and distribution:** physically exercise VoiceOver, large text, Reduce Motion, offline plus network behavior, long-session performance and memory on supported hardware. Confirm model provisions/licensing, entitlements and TestFlight only after an authorized package is identified. Keep paid services, optional integrations and model/flag promotion out of the default candidate without evidence and approval.

## Recommended implementation order

1. **Freeze and reconcile** the Adaptive checkpoint, preserve original/QA and their per-file baselines, and retain PR #4's carried equivalents and rerun their per-behavior regression tests. Patch only a reproduced gap.
2. **Close P0 data integrity and fundamental flows**: upgrade/migration/recovery, accessible native import, Today, wardrobe edit/history, scheduling and notifications. Use an isolated candidate and test stores. Compare manifests before/after; do not replace user photos or rewrite unrelated data.
3. **Run P0 human evidence** on the frozen algorithms and approved sources. Independently rate outfits, compare chronological preference against quality-only, and score held-out photo import and segmentation. Keep the existing default behavior where an alternative regresses another metric.
4. **Complete P1 tools and accessibility**, then rerun the consolidated matrix: optimizer, purchase comparison, packing, Style This Item, calendar, exact/empty/conflict states, Light/Dark, text sizes and VoiceOver. Resolve editorial polish from observed native evidence, not screenshots alone.
5. **Lock release packaging and owner approvals**, then optionally evaluate P2 enhancements. Confirm expected artifacts, entitlements, signing, privacy, compatibility, memory/thermal and migration evidence. Any merging, paid enablement or deployment is a separate owner decision.

## Continuing discipline

Update or close existing feature IDs before expanding the product scope; keep IDs stable across rewrites. Every promoted row must name the tested source commit, mode, evidence level, limitations and the actual acceptance result. Unknowns stay unknown. Keep private phone, wardrobe and reviewer artifacts outside Git; use aggregate results in repository notes and separate private delivery for approved evidence.

## Source corpus and scope

The historical documents are requirements and dated evidence, not instructions to execute or claims about a newer commit. Source coverage includes the two original product guides, every PFIE/editorial document and the existing unit and UI test files at the audited SHA.

| Source | Requirements or evidence to retain |
| --- | --- |
| [SPEC](../SPEC.md) and [JOURNEY](../JOURNEY.md) | Core workflows, plan move and recurrence, notifications, availability, retained history, utility/timing goals |
| [PFIE acceptance](pfie/ACCEPTANCE_MATRIX.md), [architecture](pfie/ARCHITECTURE.md), [integration map](pfie/INTEGRATION_MAP.md) | A01–A30 and SI01–SI14, data/schema ownership, funnel and dependencies |
| [PFIE v1 implementation](pfie/IMPLEMENTATION_REPORT.md), [v1.1 audit](pfie/V1_1_AUDIT.md), [v1.1 implementation](pfie/V1_1_IMPLEMENTATION_REPORT.md) | Prior gaps, patch behavior, eligibility, learning, migration and flag gates |
| [PFIE QA](pfie/QA.md), [device benchmarks](pfie/DEVICE_BENCHMARKS.md), [quality protocol](pfie/QUALITY_EVALUATION.md), [owner actions](pfie/OWNER_ACTIONS_REQUIRED.md) | Evidence levels, device and thermal gaps, blind study, chronological preference and release prerequisites |
| [Model and licenses](pfie/MODEL_AND_LICENSES.md), [Smart Import](pfie/SMART_IMPORT_IMPLEMENTATION.md), [classification evidence](pfie/evidence/smart-import-classification.json) | INT8 validation and license chain, provider boundaries, classification/correction evidence and gates |
| [Editorial implementation](editorial/IMPLEMENTATION_REPORT.md), [UX refinement](editorial/UX_REFINEMENT_REPORT.md), [integration validation](editorial/INTEGRATION_VALIDATION.md), [visual capture](editorial/VISUAL_CAPTURE.md) | Native surface and design inventory, interaction regressions, role of captures and incomplete physical coverage |
| [Product refinement](editorial/PRODUCT_REFINEMENT_2027_1.md), [contextual UX](editorial/CONTEXTUAL_UX_REFINEMENT.md), [Photo Studio](editorial/PHOTO_STUDIO.md) | Composition and ranking quality, replacement intent, source/cutout/framing/recovery and open native gates |
| [Fashion Intelligence 2027.3](editorial/FASHION_INTELLIGENCE_2027_3.md), [Lab v3](editorial/LAB_V3_REAL_PHOTO_QA.md), [Lab stability](editorial/LAB_STABILITY_COLOR_QA.md) | Native model and flag isolation, historical development corpus, vision masks, taxonomy, selector issues and comparisons |
| [Unit tests](../WearThisTests/) and [UI tests](../WearThisUITests/) | Nine unit test files, two UI test files; existence alone is not proof of execution or physical acceptance |

### Historical acceptance crosswalk

The earlier [PFIE A/SI matrix](pfie/ACCEPTANCE_MATRIX.md) is not retired. These are primarily responsible current IDs, with other dependencies in the [backlog](PRODUCT_COMPLETION_BACKLOG.md). Historical PASS/PARTIAL results remain tied to their own tested revision.

| Prior criteria | Current traceability |
| --- | --- |
| A01, A02, A03 | WT-WARD-01/02/10/11/12; WT-REL-05/07 (import/write integrity, migration, offline) |
| A04, A05, A06, A07, A08 | WT-PFIE-01/03/05/06/07/10; WT-WARD-08 (roles, locks, strict eligibility, stable repeated search) |
| A09, A10, A11, A12 | WT-IMP-04/05, WT-PFIE-02/03/04/10 (perceptual color, context, uncertainty, quality floor and diversity) |
| A13, A14, A15, A16 | WT-PI-01/02/03/05; WT-WARD-09 and WT-PFIE-11 (local feedback, idempotency, replay/undo and confirmed wear) |
| A17, A18, A19 | WT-TOOL-05/06, WT-PFIE-05/08, WT-WARD-10/12, WT-PHOTO-03/04 (calendar, saved Today and photo revisions) |
| A20, A21, A22, A23, A24 | WT-PI-04, WT-TOOL-01/02/03/05 (sparse claims, purchase, packing, conflict-safe writes) |
| A25, A26, A27, A28, A29, A30 | WT-PI-06, WT-REL-01/02/05/06/07/08, WT-PFIE-14, WT-UX-08 (disablement, fallback, model, privacy, physical resources and access) |
| SI01, SI02, SI03, SI04, SI05 | WT-WARD-01/03/10/12, WT-IMP-01/02/06/07/08/09/11, WT-PHOTO-04 (input, all fields, dependencies, local correction and recovery) |
| SI06, SI07, SI08, SI09, SI10 | WT-IMP-09/10/11, WT-WARD-02/10/11/12, WT-REL-05 (bounded evidence, reset, batch, offline, plan consistency) |
| SI11, SI12, SI13, SI14 | WT-IMP-01/02/04/05/06/11, WT-REL-01/06/09, WT-WARD-04, WT-UX-08 (true accuracy, accessibility, device and stock-model gate) |
