# PFIE v1.1 quality evaluation

## Evidence available

The local candidate search produced valid outfits on automated fixtures with explicit season, formality, locks, available wardrobe items and bounded generation. A paired synthetic garment fixture demonstrated that repeated likes moved the corresponding outfit to rank one and subsequent dislikes reversed that result with unchanged compatibility. The packing refinement reduced a four-item bag to three for two covered days with a mean quality change of −0.03037 and 14 total transitions. These results verify behavior on controlled inputs.

The external semantic diagnostic used 114 public garment crops with attribution and confirmed dataset labels. The category-constrained FashionCLIP filter suggested 53 out of 78 labeled subtypes and got 50 of the 53 suggestions right. The tested labels and preprocessing parity are documented separately. [Model and licenses](MODEL_AND_LICENSES.md).

Blind outfit acceptance, real pairwise preference accuracy, the five-wardrobe sample and the changes versus random, simple ranking and v1.0 require human judgments. Status is **BLOCKED** pending consented wardrobes and reviewers. There are zero human outfit ratings or real withheld preference pairs in this branch.

## Local study protocol

1. Prepare at least five distinct wardrobe snapshots and a minimum of 100 lawful, owner-approved or individually licensed garment photographs. Prefer real phone photos with varied categories, styles, backgrounds and lighting. Obtain independent wardrobe participant approval and use pseudonymous IDs. Keep this data outside Git.
2. Select at least nine cases across these wardrobes and include office, social, event and travel use. Include different temperatures and seasons, a locked item, a strict dress code and excluded pieces. Use cases with a workable wardrobe so each strategy can produce three real choices. Record incomplete cases before excluding them from paired comparison.
3. Generate the packet below. The evaluator compiles the original audited commit and the current Swift engine. It also produces seeded eligible and simple color/formality baselines on the same core-template pool, with all explicit locks and exclusions. These two comparators consider up to 600 bases per template and preserve locked accessories or layers. The core-only baselines omit elective accessories and layers. The original engine receives its schema-compatible version of the same inputs, including the older general pattern label. Repeated copies of an identical look receive one blinded rating per reviewer and case. The packet uses opaque identifiers and stripped JPEG derivatives, and keeps the strategy key outside the review folder.
4. Give each reviewer a copy of the `review` subdirectory and an anonymous reviewer ID. Use a fresh packet seed if counterbalancing the order across separate reviewer groups. Ask reviewers whether they would actually wear each outfit. Record context, color, stylistic coherence and usefulness on a 1–5 scale, plus hard violations. Assess all visible cards for each included case. Get at least 100 independent ratings across the five wardrobes.
5. Reveal the strategy only after ratings are recorded. Inspect matched-case top-three acceptance, zero hard violations, mean distinct sets, repeated sets, average suitability and median candidate-generation latency. Require at least +10 points versus random and no degradation versus simple color/formality. Compare with audited PFIE and explain any failure to improve, including baseline differences in template selection. Collect optional FashionCLIP-enhanced arm ratings only after the hardware and semantic promotion review.
6. If dated real preference pairs are available, supply them as `holdout` decisions. The tool uses only events recorded before the decision with a target date at or before that case. Reports compare quality-only against the local preference score, with half credit for ties. Reject cases that reuse a resulting decision as prior evidence and keep tuning cases distinct from acceptance cases.

## Reproducible tooling

```sh
PFIE_PY=.build/validation/pfie/fashionclip/venv/bin/python
"$PFIE_PY" tools/pfie-eval/prepare_review.py /path/to/approved-study/study.json \
  --output .build/validation/pfie/v1_1/review/approved-packet
python3 tools/pfie-eval/score_reviews.py /path/to/completed-blind-ratings.csv \
  --private-key .build/validation/pfie/v1_1/review/approved-packet/private-key.json
```

`study.json` contains `wardrobes` and `cases`. Each wardrobe has a short `id`, a `garments` array copied from the approved canonical export, a `photos` dictionary keyed by garment ID with paths relative to the study folder, and optional canonical `profiles`, `wear` and `taste` values. Each case has an `id`, a `wardrobe` ID, a context such as `{"day":{"year":2027,"month":1,"day":12},"occasion":"office","conditions":{"temperatureCelsius":8,"rain":true,"exposure":"outdoor"}}`, and optional `requiredIDs` and `excludedIDs` arrays. A chronological `holdout` decision has `caseID`, a canonical Swift `timestamp` in seconds from 2001-01-01 UTC, and `chosen` and `declined` arrays of garment IDs. Wear history, taste weights and source paths stay outside the reviewer folder.

The generated packet and key belong in the ignored local output directory. Reviewers receive only the review pages and blank rating sheet. [Candidate exporter](../../tools/pfie-eval/export_candidates.swift), [blind packet builder](../../tools/pfie-eval/prepare_review.py), [rating reducer](../../tools/pfie-eval/score_reviews.py).

The end-to-end software smoke compiled both Swift revisions, generated one complete four-arm packet, checked that the strategy key stayed outside the review folder and revealed the results from a synthetic table. It counted one case in one wardrobe with seven synthetic garment images and correctly failed the five-wardrobe and 100-photo thresholds. Logs are in `.build/validation/pfie/v1_1/review/smoke-final.log` and `review/smoke-final/synthetic-scoring.json`.
