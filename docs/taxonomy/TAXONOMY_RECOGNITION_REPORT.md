# Taxonomy 2.0 recognition: measured shadow evaluation

## Decision

Do not promote the broader prototype bank over the proven Semantic Color or legacy subtype banks. Place the new vocabulary behind an opt-in BetaDebug flag; suggestions are evidence for explicit review, not accepted values and not required corrections. The larger ontology can represent more pieces; this does not demonstrate that the model recognizes them more accurately.

| Historical cohort / raw ranks | Current top 1 / top 3 | Shadow top 1 / top 3 |
|---|---:|---:|
| Vinted category, 89 verified | 82 / 89 | 82 / 89 (unchanged output) |
| Vinted legacy subtype, 56 verified | 47 / 52 | 47 / 52 (unchanged output) |
| Vinted primary color, 81 verified | 69 / 80 | 69 / 80 (unchanged output) |
| Vinted type, 48 exact legacy-to-canonical ground-truth projections | 42 / 46 | 24 / 32 |
| Vinted color-family candidate, 81 verified | 69 / 80 | 70 / 77 |
| Guided category, 10 verified | 10 / 10 | 10 / 10 (unchanged output) |
| Guided legacy subtype, 6 verified | 4 / 6 | 4 / 6 (unchanged output) |
| Guided primary, 11 verified | 11 / 11 | 11 / 11 (unchanged output) |
| Guided type, 5 exact projections | 3 / 5 | 3 / 4 |
| Guided color-family candidate, 11 verified | 11 / 11 | 11 / 11 |

An integer is the number correct on that row's denominator. The type candidate shows 18 Vinted regressions and zero recoveries; guided has one regression and one recovery. Raw family top-1 recovers one white article, but top-3 loses three Vinted correct inclusions overall. In Vinted raw top-1, black 17/19 stays 17/19, white 15/17 becomes 16/17, beige 6/10 stays 6/10, navy 3/3 stays 3/3, and gray 3/5 stays 3/5. Guided black 1/1, white 1/1, beige 2/2 and gray 1/1 stay unchanged; no guided navy or yellow truth in this replay. A descriptive 0.015 raw margin would flag 70/113 types and 28/113 families as uncertain; this is neither a calibration nor a measured manual correction rate.

All 99 archived Vinted and 14 guided images are represented by pinned historical Marqo embeddings from a measured MPS run. The two banks score the *same* image embeddings. Broad category and legacy subtype/color outputs remain identical because the original banks and acceptance code paths are unchanged. Strict canonical truth includes only exact legacy identity mappings; unmapped ranks do not shift up. There are no independent new guided photos, validated new attribute/rare type/shade labels, live Gemini calls, or observed manual corrections in this report. Report the two cohorts separately and prioritize fresh guided labels for acceptance. The CSV contains fixture IDs and raw top 3, not images; the JSON includes confusion counts and recovery/regression totals. Median matrix scoring on the Mac was about 0.05 ms legacy plus 0.14 ms overlay; excludes image decoding, forward pass, graph load, signing, UI, and runtime Swift serialization. Do not extrapolate that cost to a physical device.

## Integration and rollback

- The original Marqo FashionSigLIP c56244c FP16 Core ML image encoder, Vision segmentation, 67 prototype records, 110 Semantic Color vectors, and integrity manifest are unchanged. The application uses 50 category/subtype records and 11 generic color vectors from those verified banks.
- The separate 1,667,420-byte overlay contains 202 text vectors: 152 canonical types, 16 color families and 34 shades. It uses the official frozen text tower/tokenizer at c56244cc94f92419e8369fa71efdaf403b124ce8 with a 0.9999999999994937 minimum cosine across two legacy anchors. No weights or templates were selected on the benchmark. The type rank is conditioned on the stable broad category; shade rank is conditioned on the stable primary color. The raw candidate family rank does not override the latter.
- Opt in by copying **only** the generated MarqoTaxonomy-v2-shadow.json into `.build/taxonomy-shadow`, then build BetaDebug with `WEARTHIS_STAGE_TAXONOMY_SHADOW=1` and launch with `-wearthis-taxonomy-recognition-shadow`. Staging verifies the separate byte/digest lock, and the Swift runtime checks the immutable digest, exactly matching canonical taxonomy and color document digests, pinned references, count, finite values and unit norms. Missing, invalid or unconfigured overlay leaves the stable engine intact. Ordinary Beta builds do not stage the overlay and ordinary launches ignore it.
- Optional structured Flash fields are derived directly from canonical definitions in the existing consent-gated request; no additional call is made. For example, eyewear and cargo trousers are valid machine identities. Only the exact piece-count/category-compatible response, applicable visible construction and family-compatible shades can enter shadow draft evidence; Decision 1's existing arbitration is unchanged. No exact fibres, body fit or functional performance are requested for these candidate fields. Shadow evidence is never auto-applied or persisted as wardrobe data. Verified user identity and color values remain protected even where the compatible legacy projection is Other.
- `-wearthis-taxonomy-qa-native-marqo` disables Enhanced transport configuration in BetaDebug, irrespective of saved settings, for a local QA run.
- Roll back by omitting the launch flag and staging flag. This reverts the ranking surface immediately without altering manual canonical choices or any existing wardrobe data. Calibration, physical delta measurements, and independent new guided set are separate gates.

## Reproduction

Use `tools/beta/build-marqo-taxonomy-shadow.py` with the verified upstream assets, the unchanged runtime recognition and color banks, and the canonical taxonomy/color JSON files. The script refuses changed dependencies, stale canonical documents or file overwrites. Python package versions, official hashes and output digest are in `tools/beta/taxonomy-v2-shadow-lock.json`. Use `tools/beta/benchmark-taxonomy-shadow.py --help` for the cached embedding, labeled truth, legacy category scope and output parameters. The evidence JSON records the input digests. Frozen output bytes may be archived in private build storage, not bound to a shipping build. 
