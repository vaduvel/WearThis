# Family-conditioned Marqo diagnostic

The private BetaDebug route uses the frozen Marqo garment image embedding and the previously locked Taxonomy V2 text bank. Within the legacy broad category it scores unit-normalized, equally weighted centroids of the nonrestricted type vectors for each garment family. It then scores only nonrestricted types inside the leading compatible family. This adds no model, training, network request, or image-encoder pass. Color-family scoring is separate. A tie, nonpositive score, absent bank, or invalid category produces no routed evidence rather than a guessed identity.

With the verified bank staged and the private debug launch opt-in, a ready legacy category can automatically populate a garment family when the route agrees with a trusted exact legacy subtype or the legacy broad category has only one compatible display family. A canonical type is populated only when its routed winner independently agrees with the trusted exact legacy subtype. This is additive metadata on a draft, not automatic wardrobe saving. Incompatible, unvalidated new identities still abstain; legacy category, subtype, color and review rules are retained. User-confirmed family/type is authoritative.

## Fixed historical replay

The two-stage algorithm was not fitted to these fixtures. This reuses the known frozen image vectors (99 Vinted and 14 guided) and verified legacy labels; it is not a new independent dataset or device inference. Family truth below is an exact projection from known legacy subtype labels. No labeled accuracy for newly added type IDs is available.

| Measure | Vinted | Guided |
| --- | ---: | ---: |
| Legacy category raw top 1, unchanged | 82/89 | 10/10 |
| Legacy subtype raw top 1, unchanged | 47/56 | 4/6 |
| Legacy primary color raw top 1, unchanged | 69/81 | 11/11 |
| Raw garment-family top 1, legacy exact projection → centroid route | 44/48 → 43/48 | 4/5 → 5/5 |
| Raw canonical type top 1, flat overlay → family-conditioned overlay | 24/48 → 23/48 | 3/5 → 3/5 |
| Simulated automatic family coverage, all fixtures | 62/99 | 6/14 |
| Simulated automatic type coverage, all fixtures | 36/99 | 2/14 |
| Family correct among labeled automatic prefills | 31/31 | 4/4 |
| Type correct among labeled automatic prefills | 18/19 | 2/2 |

The raw route did not improve type accuracy here. One corroborated Vinted type was still wrong: the two scores share one encoder and can agree on an incorrect class. Keep exact corroboration opt-in, do not claim new-class accuracy, and do not replace the proven runtime ranks. Independent examples across narrow/confusable families and unsupported legacy types are needed before expanding auto-acceptance. This report does not imply a native latency or import-success result; the raw score-only macro benchmark is not suitable for mobile timing conclusions.

The adjacent CSV records the anonymized per-fixture outcomes and the JSON carries the exact input hashes and counts.
