# PFIE × Garment Taxonomy V2 — integration receipt

## Boundary and rollout

The existing PFIE search, quality formula, demand for a complete outfit, compatibility matrix, cache semantics, taste profile, weather rules, and confirmed legacy types are preserved. No new score weights are active. A verified canonical identity can provide a primary role when there is no explicit legacy subtype; the ordinary role vocabulary remains bounded. A persisted restricted or set-reference identity is never a complete outfit slot. This same role boundary is consulted by the wardrobe's minimum-wardrobe check, the outfit editor, recommendation generation and Smart Packing. Unknown or invalid canonical data fail closed to the legacy wardrobe representation, not to an invented garment.

The local expert path carries the exact new identity and reconciles verified pattern, silhouette, length, warmth, and rain protection with old metadata without silently overriding a conflicting field. Verified facts must be applicable to the canonical type. An unknown source or model suggestion cannot establish a capacity, a physical fit conflict or weather protection. Exact fiber content and fit on the wearer are never asserted by this bridge. Where an old rule still consumes legacy subtype vocabulary, its matching remains unchanged. This does not claim that every new type activates a tailored rule, boosts personalization, or automatically changes Timeless selection.

Contextual layering runs in the debug-only expert shadow (no score contribution): a bounded role assignment considers the same pieces, never adds a garment and never discards a locked garment. Confirmed construction permits alternative placements: compatible front opening/closure can support an overshirt as an outer layer, explicitly known capacity can allow a sweater or knit vest over a top, and a buttoned front can make a cardigan a primary top only with known coverage. Underlying garments and actual fit are not certified. A verified zero capacity can mark a conflict if the item is assigned above another piece; a missing capacity does not mean conflict. The common hard constraints of existing PFIE suggestions, respecting availability, dress code, strict season, wardrobe pool and user-locked IDs, still apply.

## Expert rule capability audit

The original 16 critic rules and 16 styling actions were inspected against keys the actual adapter populates, including exception predicates (an omitted exception is **not** known false). This audit distinguishes absence of an input from an ordinary candidate that correctly does not trigger a rule.

| Rule(s) | Before this integration | With V2 |
|---|---|---|
| C01, C09, C10 | Missing focal weight, pattern dominance/anchor, or confirmed intent/complexity. | Still abstains. A fabric or pattern class is not measured worn prominence or an intended statement. |
| C02 | Needs explicit thermal need and request for a layer. | Still abstains. Warmth is not the wearer's current thermal need. |
| C03 | Missing physical layer conflict evidence. | Can report a verified capacity conflict, with a compatible role assignment; does not report wearer fit without data. |
| C04 | Decidable given strict dress code and verified shoe formality, but violating candidates should already be excluded. | Unchanged; diagnosis not a second penalty. |
| C05, C11, C12 | Needs contrast, volume, accessory purpose and/or intentional styling. | Still abstains where the user's intent or purpose is missing. |
| C06 | Decidable for explicit rain/outdoor exposure and known false protection or no outer layer. | Confirmed capacity endpoints for rain can supply missing protection evidence; contradictory endpoints abstain. |
| C07, C08 | Wearer's current thermal feedback not provided. | Still abstains. |
| C13 | Availability is present, but ordinary search already excludes unavailable pieces. | Unchanged; no duplicate penalty. |
| C14 | Needs a user's actual coverage requirement. | Still abstains; garment coverage != wearer requirement. |
| C15 | Needs duration/walking intent and confirmed shoe comfort. | Still abstains. |
| C16 | No explicit complete style intent and support model in this request. | Still abstains. |
| A01–A14, A16 | At least one required evidence key missing per action. | Opening/closure, cut, or item availability does not prove a styling action is viable on the wearer. Retained abstentions; don't present conjecture as advice. |
| A15 | Optional, unlocked accessory can be removed. | Unchanged, and cannot remove a lock. |

On the prior baseline (independent of this implementation), D evaluated 1,440 critic predicates across the historical outfits: 1,087 unknown, 351 no-hits and 2 hits. On the separate 40-item photo holdout: 525 unknown and 147 no-hits, no hits. The sparse evidence is not a reason to default attributes to false. These totals count rule evaluations, not garments.

## Validation scope

A paired replay checks identical archived inputs with the actual Swift sources and canonical resources loaded, network denied. Legacy output identities, scores and hard constraints are compared, not outfit aesthetics. The older enriched historical fixture and verified-attribute holdout proxy remain distinct. Targeted Swift tests exercise structural placement, physical-capacity abstention, user-confirmed versus suggested construction, legacy cardigan role, incompatible locked slots and restricted identities. New physical fit, ranking promotion, model recognition and validation on the phone are separate acceptance gates.

| Frozen cohort | Mode | Scored scenarios | Valid outfit | Ranking, scores or fallback changed vs same baseline mode | Hard or shadow violations |
|---|---:|---:|---:|---:|---:|
| Historical, 80 garments | Ordinary / expert shadow | 30 each | 30 each | 0 / 0 | 0 / 0 |
| Garment-disjoint CC0 holdout, 40 garments | Ordinary / expert shadow | 17 each | 14 each | 0 / 0 | 0 / 0 |

All three expected negative controls stayed negative. The expert shadow's measured score delta was zero throughout. Preserved critic counts match the baseline above. Inputs lack confirmed V2 construction and therefore measure backward compatibility, not the aesthetic benefit of contextual layering. No historical outcomes were tuned or changed.

## First-class family input

A verified family can now fill a real PFIE slot when all of its canonical types share the same ordinary primary role, even if there is no exact type or old explicit subtype. The bundled mapping is the authority: for example, tailoring supplies a structured mid-layer and coats supply outerwear. A garment with only a family does not acquire a synthetic subtype, secondary placement, warmth, or fit evidence. Existing explicit legacy subtypes keep their role; ambiguous, unverified, or invalid family evidence does not replace legacy behavior. A verified family whose members are all restricted or reference-only (e.g. coordinated sets) does not fill an ordinary slot. The expert report records separate `canonicalFamily` and `canonicalType` evidence; no new family-specific weights are enabled.

The focused locked-item test places both a family-only tailoring item and a coat in a five-piece outfit; downgrading the tailoring family to a suggestion does not override the legacy role, so the two locks conflict. This covers actual outfit generation, not merely display or scoring inputs. Mixed footwear and specialist, category-mismatch, and legacy precedence cases separately exercise the guardrails.

Follow-up offline replay compiled the updated Swift sources with the bundled taxonomy and network access denied. Relative to the pre-family bridge, both ordinary and critic-shadow runs preserved all 30 historical outcomes and all 17 holdout outcomes (14 complete, 3 expected negatives), with no changes in IDs, scores, issue, recipes, edits or diagnostics and no hard/shadow violations. The two targeted locked-item runs produced a complete five-piece outfit for verified tailoring and the overlapping-role issue with no result when changed to suggested-only.
