# Neural Stylist capacity audit — 2026-12-10

Audit base: PR #8 e4ead84382fc8110167c54f5f7993657091ab174; changes stacked on PR #9 7ee50936c1550476045a6d74fcfeafbc9b2c6e1b. This is an experimental inference-side correction, not a new model or dataset. No training, deployment, model promotion, or changes to the private corpus.

## Findings and changes

| Limitation | Correction |
| --- | --- |
| Ordinary search collapses all outfits sharing a core before the neural ranker sees them. | Keep the ordinary displayed baseline. Build a transient neural candidate pool of up to 12 already eligible outfits, alternating same-core styling variants and new cores. Holistic scoring supplies only its own final eligible candidates. |
| Search top-20 per role is a strong approximate recall restriction. Recovery was primarily used when no result was found. | In the expanded neural route, reuse remaining work reserve to probe outside the top-20 pools even when ordinary search succeeded. No increase to the 2500-operation ceiling. Coverage is still approximate, not exhaustive. |
| The existing experimental runtime protects 5% bins of the legacy heuristic score. | Remove that score barrier in the expanded route, preserve occupied positions of retention, quality and weather bands. The old neural ranking remains available with -wearthis-neural-legacy-ranking. Personal taste and rotation are soft components of the old score; measure their behavior rather than assume that the expanded order is superior. |
| One missing optional visual candidate disabled the entire hybrid ranking. | Omit optional candidates with missing verified cached vectors. Original displayed candidate evidence must still be complete; on failure keep the original baseline. No partially visual inference. |
| Some stored legacy fit, fabric and surface facts were omitted by the neural bridge. | Pass exact schema-compatible tokens for known values, including Romanian aliases. Conflicts with verified canonical facts become unknown. Do not equate silk fiber with satin or infer fabric from appearance. |
| Reported Swift type-check timeout in MarqoAttributeBank.suggest. | Explicit intermediate tuple type; same tie order and calibrated margin. Requires Xcode confirmation. |

## Preserved contracts

- Existing opt-in BetaDebug runtime, bundle ID, checkpoint integrity and experimental/non-diagnostic receipt, thermal/cancellation checks, complete visual evidence, hard locks, exclusions, availability, dress-code and season constraints.
- UI display count, original displayed baseline on any failed neural route, existing non-neural behavior. Ordinary searches do not request the expanded pool.
- Feature schema v2.0.2, 152 canonical garment types, 12 garment slots, 768 Marqo features per item and 13 output heads. The feature_schema.json, taxonomy, features.py, train.py and visual_board_experiment.py blob identities were checked unchanged against PR #9. No relabeling or reprocessing of the 81/480 source boards is required by these code changes.

## Remaining limits — not removed blindly

- Taxonomy is finite, not a natural-language model. Broader recognition taxonomy and attribute-head bank remain experimental; an unknown or low-confidence guess must not become a verified wardrobe fact. The schema contains more labels than the live classifier has demonstrated on real photos. Do not expand vocabulary or change the encoder/checkpoint contract mid-corpus.
- Existing runtime context projection has exact tokens for only some user style directions. Activity, preferences/dislikes, style_goals and worn geometry are not populated by this route. No actual on-body proportions can be inferred from individual closet photos with certainty. Teacher data must not depend solely on unavailable inputs. Synthetic preference examples are not measured visual observations.
- The ordinary template still has at most two accessories, one mid-layer, one outerwear item and legacy role/subtype restrictions; intentional layering has a separate bounded planner. Neural app ranking remains limited to daily and styleItem without explicit layering or refinement. These need explicit generation and ranking tests before expansion.
- The 12-candidate inference cap, 20-item preliminary pool, 40-wide beam, 120 complete-parent bound, 2500 operations and quality floor remain bounded policies, not claims of complete candidate recall. The reserve probe reduces blind spots but cannot eliminate them.
- PFIECheckpoint.score currently uses only the overall output. Other trained heads are not automatically used for diagnosis/corrections. Exposing them requires validated head-specific behavior and a consuming UI/runtime; do not make weakly supervised dimensions authoritative.
- The ordinary PFIE baseline remains available. Do not promote the neural checkpoint until independent evaluation shows improvement in style, personalization, recall and real-world robustness.

## Verification

- Ran a standalone Linux Swift harness reproducing the new candidate-pool helper: 8 assertions passed (capacity, no-op, uniqueness, variant, new core).
- Ran a standalone Linux Swift harness reproducing the existing banded ranker: 4 assertions passed (noncontiguous protected position, missing-evidence fallback, feature-off, infeasible locks).
- Added host PFIEBridgeTests assertions using real FashionSearch for same-core variants, unchanged display baseline, bounded work, eligibility, protected positions, and legacy fit/fabric/surface projection. These were not run against the full repository here.
- Not run: Xcode compile, Apple Core ML inference, actual iPhone timing/thermal behavior, the existing full regression suite, or model-quality comparison. The compiler refactor is not a verified build fix yet.

## Mac verification

Run the existing PFIE host bridge tests, full Swift regression suite and builds for Debug/Release/BetaDebug/Beta. After an independently validated compatible checkpoint is staged locally, compare:
1. PFIE-only (no neural flag).
2. Existing neural control: -wearthis-neural-rank -wearthis-neural-legacy-ranking.
3. Expanded route: -wearthis-neural-rank.

Measure actual pool size, same-core alternatives, out-of-pool item recall, changed order, user locks/exclusions, personalized choices, missing-visual fallbacks, latency, thermal state and identical baseline behavior when ranking cannot run. Keep the 81 and 480 private image lots and experimental training configuration unchanged.
