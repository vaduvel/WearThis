# WearThis PFIE v1.1 implementation report

WearThis retains one local wardrobe manifest, the existing Today and Calendar entry points, the user-entered season tags and the native notification scheduler. The v1.1 rule engine, persisted style profile, wardrobe tools and manual conditions run without a backend, network, or a bundled model.

## Findings, fixes and validation

| Phase | Root cause or missing behavior | Implemented and verified |
|---|---|---|
| 0. Independent audit | Casual apparel was filtered before the engine removed displayed outfits. A valid complete alternative could be hidden. The original engine also shared a single search budget and used the calendar season as a hard gate. | Took a baseline of 52 passing tests and reproduced the search defect with the new regression. Recorded the exact code baseline and device history. [Audit](V1_1_AUDIT.md). |
| 1. Eligibility, search and feedback | Too-early ranking, unbalanced optional budgets, first-pool pruning, strict calendar filtering and indiscriminate dislike updates affected both correctness and trust. | `FashionRecommendation`, `RecommendationCache`, `OutfitRecommender` and `OutfitEditor` preserve locks and exclude old results before retention and max-change ranking. The engine exhausts small core products, partitions beam work, probes the full eligible pools after pruning, and distinguishes missing roles, exclusions and bounded exhaustion. `FashionConditions` and `FashionControls` support strict opt-in, two temperature inputs, warmer/lighter preference and indoor/outdoor context. `FashionTaste` and `FashionTasteViews` store scoped reasons, including rotation, contextual warmth and temporary availability decisions. Old plain dislikes keep their ordinary learning behavior. `WardrobeStore` retains recurring look conditions during repair. |
| 2. Personal learning | Every history load or edit replayed the full log on the store actor. There were no guarded checkpoints or distinct reasons for the contextual contribution. | `TasteReplay` validates canonical prefix fingerprints, configuration/model/policy versions and archive checksums. Historical deletion seeks the nearest valid prefix. Background replay and cancellation prevent old work from restoring disabled or reset weights. Bounded sparse maps keep the existing logistic gradient and key limits while amortizing pruning. Added 100/1,000/10,000-event, idempotency, corrupt checkpoint, reset and restart tests. A controlled fixture verified that preferences changed the first recommendation. |
| 3. Fashion compatibility | Direct style overlap and average formality obscured obvious item mismatches. Generic palettes and lack of confirmed shape information made outfits look interchangeable. | `FashionCompatibility`, `FashionScoring`, `FashionColor` and the garment attributes editor add complementary role/subtype rules, adjacent styles, per-piece context formality, OKLab dominant/secondary accents, pattern balance, documented material/texture pairs and garment proportions where confirmed. Existing free-text material and fit remain readable. No body characteristics are inferred. Research found no additional network with demonstrated better owner-rated results and a verified mobile artifact. [Research and license decisions](MODEL_AND_LICENSES.md). |
| 4. Optional FashionCLIP | The checkpoint was converted in v1.0. Only eight synthetic fixtures had been evaluated, and a photo profile could outlive a semantic category change. | Extended the pinned prototype vocabulary and label checks. `FashionEnrichment`, `FashionImageProfile`, `WardrobeStore` and `WardrobeView` enforce version/photo/category agreement, conservative suggestion thresholds and explicit attribute confirmation. Used 114 attributed photos, matched compiled Swift and Python against original numeric gates and measured real subtype abstention. Actual phone performance, semantic utility beyond category/subtype and redistribution approval remain gates. |
| 5. Wardrobe tools | Optimizer relevance did not account for a narrower seasonal signal. Purchase could report similar items but lacked a calibrated qualitative redundancy summary. Packing lacked laundry and an improvement step. The packing day editor projected an optional binding through a toggle. | Anchored generation keeps the selected item. `FashionToolbox` and `FashionToolViews` add contextual optimizer search, honest counts, actual evidence and owned similarity with explicit discard. `FashionPacking` and its editor support a destination, date-ordered laundry periods, protected items and bounded compaction. SwiftUI uses a guarded reversible binding. `StyleObservation` surfaces repeated owned combinations and occasion differences when enough evidence exists. |
| 6. Weather | A real weather provider requires explicit authorization and provisioning. The prior rain explanation could warn about a missing layer even when a suitable outer layer was present. | `FashionScoring` distinguishes confirmed rain protection, unknown metadata and missing layers. Local weather conditions remain explicit and date-scoped. The native entitlement is absent and the network integration is off. |
| 7. Physical and quality | Prior offline checks on the physical phone covered only a subset. Physical iPhone 17 Pro and blind human ratings were unavailable. | Installed 0.1.0 build 5 on the connected iPhone 13 Pro. Passed the full offline functional scope and verified cleanup. `tools/pfie-eval` builds an anonymized blind packet from both actual Swift versions and the two comparators, then scores independently rated choices and chronological holdout decisions. The tool ran end-to-end on a synthetic smoke with no claim of fashion acceptance. [Device results](DEVICE_BENCHMARKS.md), [quality results](QUALITY_EVALUATION.md). |
| 8. Production readiness | Hosted CI was absent. Some feedback controls reported tap regions smaller than their visual layout. The release needed explicit privacy and acceptance evidence. | Added opt-in GitHub Actions for the private repository. Expanded the Today feedback and undo hit regions and verified them in the final dark UI suite. Two flows also passed with large accessibility text. Model vectors remain transient. Release built successfully at 8,496 KiB. Installed and launched signed build 7 on the iPhone through the local Xcode connection. [Acceptance matrix](ACCEPTANCE_MATRIX.md), [QA commands](QA.md). |

## Migration and privacy

The manifest adds only optional fields for fabric attributes, known formality, context and image-analysis versions. Older values decode with their prior defaults. Explicit multi-season tags, UUIDs, JPEGs, planned looks and confirmed wear records stay in the original store. `taste-checkpoints.plist` is a derived local sidecar excluded from backup after writing, protected by iOS file protection and discarded on reset or disablement. Authoritative evidence remains in `wardrobe.json`. Rules consume known garment data and never fabricate forecast or wardrobe items. The model scripts verify immutable weights and do not read user files except explicitly supplied local inputs. Simulator evidence, approved photos and weights are ignored by Git.

## Configuration and promotion gates

| Flag or service | Status |
|---|---|
| `pfieEnabled` | On, local scoring and outfit search. |
| `personalizationEnabled` | On by default with a user-controlled durable setting. |
| `fashionCLIPEnabled` | Off. Core ML INT8 artifact remains outside the app. |
| `weatherIntegrationEnabled` | Off. Manual conditions remain available. |
| GitHub Actions | Manual dispatch guarded by a private-repository variable. Local equivalent executed. |

Physical iPhone 17 Pro latency and resource measurements, real style/pattern/formality usefulness for model promotion and blind outfit acceptance are open. Simulator timings show some additional cost in small recommendations and packing, with lower latency on the sampled 500-item case. The baseline sample had a concurrent build. The device report preserves the measured values and flags that limitation. [Benchmarks](DEVICE_BENCHMARKS.md), [owner actions](OWNER_ACTIONS_REQUIRED.md).

## Reviewable commits

| Commit | Scope |
|---|---|
| `cafb6f77` | Original audited v1.0 branch point. |
| `b68bc8e` | Preserved physical-device Today occasion-switch fix. |
| `900e951` | Search, season and contextual feedback corrections. |
| `7b41a0f` | Verified checkpoint replay and local learning. |
| `94f96c4` | Compatibility, color and known garment proportions. |
| `579479a` | Optional model integration, public fixture evaluation and license review. |
| `ca9156e` | Wardrobe tools and packing enhancements. |
| `910e0ab` | Manual rain context and source for the physical build 5 offline suite. |
| `87aedc6` | Accessible feedback and undo targets. |
| `1b3f547` | Transient optional model vectors and source for the installed build 7. |

The published review head is `0015a50856079c6ee8f6420f557be4fdee229766` on `codex/pfie-v1-1`. It includes the evaluation tooling, the workflow and this report. [Reviewed branch](https://github.com/vaduvel/WearThis/tree/codex/pfie-v1-1).
