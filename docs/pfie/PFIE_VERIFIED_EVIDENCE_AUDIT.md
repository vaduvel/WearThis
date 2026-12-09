# PFIE/FKE verified-evidence audit

## Experiment boundary

`verifiedOntologyShadow` is separate from the existing PFIE expert modes. It is off by default and can be selected in a Debug run with `-wearthis-pfie2-verified-ontology-shadow`. Production outfit IDs, rank, scores, cache namespace default, locks, eligibility, required slots, availability, and offline behavior are unchanged. Knowledge rows still feed the same FKE and recipe search. New facts and construction observations live only in shadow output, with zero score contribution and no product UI, network, encoder, or model changes.

**Evidence sources:** **P** = explicit PFIE request/eligibility; **O** = canonical ontology field, applicable and user-confirmed or measured; **W** = wearer report or intent captured for this outfit/activity, not stored garment metadata; **M** = purpose-specific measurement or validated pairwise evidence; **L** = backed by saved legacy data. “Missing” here means the feature cannot be established by the current runtime contract, not that every sample is missing an already supported field.

Verified `silhouette` supplies only low/medium/high garment-level visual volume via fitted/straight/voluminous; relaxed, flowing, tailored and A-line are not converted. Conflicting explicit legacy and verified canonical values remain conflicting. Positive inventory facts for a verified belt or scarf apply only within the availability, exclusion, wardrobe pool and context eligibility gates. No identified belt/scarf does not imply non-ownership. Opening, closure, sleeve length, hem, rigidity, silhouette, garment coverage and layer capacity may appear as construction observations; these do not certify mobility, comfort, change someone's coverage preferences, or certify the fit of garments together.

The old critic shadow mapped a structurally restricted zero-capacity layer placement to C03; its historical result is retained only for comparison. The new mode does not produce that physical-fit predicate. A structural capacity warning is not evidence that the actual combination cannot physically fit a wearer. C03 therefore abstains in this mode until independently verified physical fit data exists.

## Critic predicates: exact gaps

| Rule | Currently supported inputs | Missing inputs and what would support them |
|---|---|---|
| C01 | None | `focal_piece_count` (M: intended worn prominence for the actual outfit); `intent`, `intentional_complexity` exception (W). |
| C02 | `exposure`, `optional_layer_count` (P) | `thermal_need_extra_layer`, `user_requests_layer` exception (W: explicit need/request for this look). Indoor is not necessarily warm. |
| C03 | Construction capacity observation (O), not equivalent to predicate | `layer_fit_conflict_verified` (M or W: pairwise clearance measurement or wearer report on the same pieces, garment order and fit). |
| C04 | `shoe_allowed_by_explicit_code` (P strict explicit dress code + L explicit shoe formality) | None for qualifying records; missing formality or non-strict context abstains. Existing hard constraint can preclude violations from ranked outfits. |
| C05 | `formality_gap` (L explicit formality for all core items); `dress_code` exception (P) | `contrast_intent` (W: whether high–low contrast was chosen). |
| C06 | `rain`, `outdoor_exposure` (P); `rain_protection_verified` (O/L, or known absent outer layer) | None when supported; mixed exposure, unknown or intermediate protection do not assert exposure/failure. Disagreement abstains. |
| C07 | None | `wearer_reports_too_warm` (W: direct feedback wearing this outfit in this context, not a forecast). |
| C08 | None | `wearer_reports_too_cold` (W: direct feedback, not temperature or thermal preference). |
| C09 | Garment `pattern` (O/L) is descriptive only | `dominant_pattern_count`, `shared_pattern_anchor` (M: worn prominence/scale and validated shared accent); `intentional_complexity` (W). |
| C10 | Descriptive item color evidence (O/L/M) | `focal_color_count` (M: actual outfit prominence rather than swatch count); `intent`, `intentional_complexity` (W). |
| C11 | `top_volume`, `bottom_volume` (O/L explicit garment silhouette, not wearer fit) | `intent` and `oversized_intent` exception (W); no negative inferred from silence. |
| C12 | `optional_accessory_count` (P locks) | `accessory_purpose_verified`, `intentional_complexity` exception (W: actual purpose/intent; optional is not pointless). |
| C13 | `all_garments_available` (P) | None; precluded by ordinary hard eligibility when false. |
| C14 | `garment_coverage_level` descriptive only (O) | `coverage_requirement_met` (W explicit requirements + M observed outfit-level coverage after closure/layering, on the relevant wearer/arrangement). |
| C15 | Heel, sole and shape data are descriptive only | `long_walk` (W activity duration/intent); `shoe_comfort_confirmed` (W experience with these shoes for the relevant use). |
| C16 | Garment aesthetic tags (O/L) are not outfit consensus | `style_intent_known` (W explicit objective); `style_intent_supported` (M: independent evidence connecting the specific outfit to that objective). |

## Styling-action gates: exact gaps

| Action | Supported inputs | Missing inputs and what would support them |
|---|---|---|
| A01 full tuck | Descriptive hem (O) | `tuck_feasible`, `waist_accessible` (W/M confirmation for actual top and bottom; cloth length/rigidity do not prove clearance). |
| A02 partial tuck | Descriptive hem (O) | `tuck_feasible`, `waist_accessible` (W/M confirmation for partial tuck; same predicates in current pack). |
| A03 untucked | Descriptive length/hem/coverage (O) | `untucked_feasible` (W/M actual coverage, intended hem and compatibility). |
| A04 roll sleeves | Descriptive sleeve length/rigidity (O) | `sleeve_roll_feasible` (W/M actual cuff opening, stiffness and safe clearance after rolling). |
| A05 push sleeves | Descriptive sleeve length/rigidity (O) | `sleeve_push_feasible` (W/M actual stretch, shape retention, arm clearance and comfort). |
| A06 jacket open | Verified front construction (O) | `jacket_open_feasible`, `thermal_need_closed` (W/M actual ensemble, opening and weather/comfort requirements). |
| A07 jacket closed | Verified opening/fastener (O) | `jacket_close_feasible` (W/M usable fasteners and confirmed closure over actual layers). |
| A08 cardigan open | Verified cardigan identity/opening (O) | `cardigan_open_feasible`, `thermal_need_closed` (W/M actual underlayer, coverage and context). |
| A09 cardigan buttoned | Verified cardigan/fastener/garment coverage (O) | `cardigan_button_feasible`, `coverage_requirement_met` (W/M closures usable with the actual layers, coverage requirement and matching realized coverage). |
| A10 belt | `belt_available` (verified O identity within P-eligible wardrobe) | `belt_compatible` (W/M belt and waist size, fastening, garment loops/arrangement). |
| A11 cuff trousers | Descriptive hem/rigidity (O) | `cuff_feasible` (W/M actual hem behavior, material, length with footwear and intended setting). |
| A12 drape layer | Descriptive capacity/rigidity (O) | `drape_feasible`, `thermal_need_closed` (W/M actual function, stability and freedom of movement, weather/comfort requirement). |
| A13 show inner edge | Descriptive length/opening (O) | `layer_exposure_feasible` (W/M relative verified dimensions/arrival, projection while worn and feasible clearance). |
| A14 adjust scarf | `scarf_available` (verified O identity within P-eligible wardrobe) | `scarf_placement_feasible` (W/M desired use, coverage and wearer feedback on security and comfort). |
| A15 remove accessory | `accessory_optional`, `accessory_locked` (P; explicit lock always wins) | None for optional accessories. This is not a judgment that a meaningful accessory ought to be removed. |
| A16 add focal accessory | Owned qualified accessory is not automatically a statement item | `statement_accessory_available` (W/M intended focal role plus eligible owned item); `focal_piece_count_zero_verified` (M/W verified worn prominence or explicit outfit focal plan). |

These observations do not make unsupported rules or actions fire. No fitting recommendation, experiential claim, or substitute user preference is invented.

## Measured validation

The actual Swift path loaded the same taxonomy and FKE resources in a native macOS build under an OS network-denial sandbox. Three configurations (ordinary, existing critic shadow, verified-ontology shadow) ran on each unchanged frozen enriched corpus, without tuning any inputs. The garment-disjoint CC0 holdout is independent of the historical 80-garment scenarios; its metadata is an enriched proxy and is not a fresh annotation of canonical construction. A separate three-case synthetic contract check used new fixtures tagged verified, suggested, and excluded. Native iPhone 13 Pro simulator tests exercised the actual recommendation path as well.

| Cohort | Completed / cases, each mode | Rank, score, outcome or search-operation changes vs ordinary | Hard / shadow violations | Existing and new critic decisions, each |
|---|---:|---:|---:|---|
| Historical 80 garments | 30 / 30 | 0 | 0 / 0 | 2 hit; 351 no-hit; 1,087 unknown |
| Disjoint CC0 holdout 40 garments | 14 / 17 (3 expected negative cases) | 0 | 0 / 0 | 0 hit; 147 no-hit; 525 unknown |

Score delta from either shadow was zero. Historical actions: zero. Holdout actions: A15 twice in each shadow, no other action. Neither frozen wardrobe contained the new verified canonical construction observations, so their unchanged critic rate is not a measurement of whether visually compelling outfits improve. The three enriched contract cases each produced one valid outfit. Verified coverage included recorded visual volume, front opening, fastening, capacity and qualified belt ownership; downgrading the evidence to model suggestions removed those facts, and excluding the belt removed only the scoped availability fact. No physical-fit diagnosis or new styling action fired in those cases. The negative behaviors are deliberate. The experiment is not a validation of body fit or independent aesthetic preference.

Simulator: 17/17 targeted tests passed across `PFIEExpertTests` and `PFIETaxonomyLayerPlannerTests`, including the verified-evidence case, outcome equality, scoped inventory and abstention. No physical installation or user-facing enablement was performed. Timing on the macOS replay is not iPhone latency evidence.
