# Private Beta: color families and shades

The wardrobe still stores one primary family and optional secondary families. The only new persisted token is `yellow` (Romanian **Galben**). All eleven existing tokens and their relative order stay unchanged. Yellow is available for primary, accents and style filters, with the same canonical gold-yellow swatch in the chooser and outfit scoring. Romanian generated titles inflect it (for example **Bluză galbenă**, **Blugi galbeni**).

| User-facing examples | Taxonomy decision |
| --- | --- |
| Lemon, marigold, mustard | Keep one yellow family; use an actual measured swatch for shade. Muted mustard may require manual choice, not a second token. |
| Denim blue, ice blue | Keep blue; keep the already supported navy distinction. |
| Ivory, cream, sand, olive, burgundy | No new shade tokens. Leave the existing family decisions and any manual override in place. |
| Orange, purple, distinct metallics | Unrepresented in this change, not shades that should silently be folded into yellow. Adding a dedicated family needs examples, adjacent-family holdout coverage, palette/compatibility work, and an independently supported model catalog. |

A narrow positive-pixel rule is used by new measured swatches: OKLab lightness ≥ .70, chroma ≥ .10 and hue from 82° through <112°. Outside this range, existing rules decide. This is a conservative family detector, not white balance, illuminant correction, or evidence that all garments in the family are recognized. Estimate-only palettes still have no automatic secondary accents. Clear and muted cases should both be represented in later photo review. Stored palettes are not rewritten. Existing manually confirmed colors remain authoritative.

The frozen Marqo v1 reference color catalog is unchanged. The Private Beta now loads the separately pinned v2 file for exploratory semantic scores. The measured palette and manually confirmed fields remain independent; no acceptance threshold was added. The generic Marqo color bank covers all selectable canonical colors except the unknown `other` value.

The newer reader accepts existing wardrobe color tokens. An older binary cannot read a newly saved `yellow` token; keep the Beta wardrobe isolated and never copy it back wholesale into an older app. This change does not add cross-build wardrobe migration.

## Separate offline semantic candidate

The v2 catalog keeps its original candidate schema and filename. The Private Beta allowlists these exact bytes for research scoring only; this does not change semantics into authoritative predictions. To reproduce it, use the original pinned OpenCLIP safetensors/config/tokenizer and v1 JSON:

```sh
python3 tools/beta/build-marqo-yellow-candidate.py \
  --assets /private/verified-marqo-assets --reference /private/MarqoColor-v1.json \
  --output /private/MarqoColor-v2-candidate.json --receipt /private/v2-receipt.json
```

The arm64 Mac build retained all 100 v1 records exactly and appended ten unit-length 768-dimensional yellow vectors (one per immutable v1 group). It reused the syntax and weights of the original offline prompts harness: two terms, four templates, unit-normalized mean, equal blend with the generic class centroid, then re-normalization. Ten recomputed black anchors matched v1 (minimum cosine 0.9999999999999996). The new artifact is **1,858,991 bytes**, SHA-256 `2e29e1eae2476c59a6607e4359e96dad6305bb35f589ffe0c0bac3b791a4a610`. The [original generation receipt](../tools/beta/marqo-yellow-v2-candidate-lock.json) records exact inputs and dependency versions. The [Private Beta runtime lock](../tools/beta/model-lock.json) now selects v2 and does not stage v1; all encoder and recognition assets keep their prior hashes. No vectors, photos, new weights or decision thresholds are in Git. Neither a text-embedding parity pass nor an added label establishes yellow accuracy; independently reviewed yellow and neighboring mustard/olive/orange/beige photographs are still needed.
