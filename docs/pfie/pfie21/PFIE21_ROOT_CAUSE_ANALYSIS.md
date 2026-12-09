# PFIE 2.1: winter office replay and root cause

Baseline: personal-release `62302659215bf284091e493fcb05158df2c1d0a5`; physical Beta 14 identity is pinned in the [release evidence](../../release/PHYSICAL_BETA14_EVIDENCE.md). Implementation tested in simulator: `b18305e09a2139cd01e3df9e4a73cdad57bc6136`. The current seven-record wardrobe was read from the protected snapshot; it was not rewritten. Historical screenshots do not capture exact date, weather inputs, locks, wear history or candidate cache, so the replay below is not a reconstruction of every original input.

## What was reproduced

The photos from the current snapshot correspond visually to a beige knit, pink cardigan, charcoal tailored jacket, wide-leg gray trousers and colorful chunky trainers. The unconstrained mixed-exposure Winter Office replay with an explicit 2 °C commute context selected those five photos as its top result; this is a controlled reproduction of the combination. Without explicit temperature it instead started from the blouse, but stacked the cardigan and outer layer anyway. The fixture contains no alternate footwear. In the replay the documented five-piece occurrence used no locks; the separate locks regression keeps the selected knit and trousers, and the two-knit lock case preserves both and warns.

| Photo / garment | Saved PFIE facts | Consequence |
|---|---|---|
| Beige knit | legacy `sweater`, brown, warmth 2 | top; precise cut and fiber not established |
| Pink cardigan | legacy `cardigan`, pink/red, warmth 2 | mid layer |
| Dark tailored jacket | legacy `coat`, gray, warmth 3 | treated as substantial outerwear, even though the photo looks tailored |
| Wide-leg gray trousers | legacy `wideLegTrousers`, gray | bottom; no evidence of actual fit |
| Colorful trainers | legacy `sneakers`, pink/white, warmth 0 | only footwear; no verified canonical running-shoe type |

These individual records have no stored canonical ontology record. The legacy type, category and primary color come from confirmed import fields with original model provenance; warmth came from confirmed rule-derived fields where present. Confirmation is not proof the stored label is visually correct. No change was made to the user's labels. Raw IDs, original photographs and editable wardrobe records are not in Git.

## Candidate path and evidence

Legacy `FashionSearch` composes a complete top/bottom/footwear base, inserts mid layer, outerwear, then accessories. A non-accessory optional can advance for an increase of only **0.004** in overall rank (accessory: 0.02). The optional comparison includes existing average style/color quality, seasonal and thermal priors, preferences and rotation; it does not demand independent role benefit or score the removal of an overlapping optional. In the commute replay one base ranked 0.796511, with the cardigan 0.844516, with the outerwear too 0.884998. The shorter alternative returned by diversity ranked 0.837562. These are legacy ranking scores, not subjective ratings. In the returned top five, one pair had an explicit compatibility lookup (0.87); nine were unscored by that lookup. There were eight style affinity observations of 0.94 and two of 0.80. Missing pair compatibility is not evidence that a pair works. User-facing reasons praised season, temperature, coordination and the added layer, without considering the overlapping styling role or putting the sole shoes in context.

There are two contributing problems: the saved “coat / warmth 3” interpretation affected functional scoring; and the permissive insertion/rank path rewarded the extra cardigan before counterfactual critique. The prior knowledge pipeline was observational in ordinary recommendation. The old 1,440 critic evaluations returned 351 no-hits, 1,087 unknown and 2 hits. The 735 historical + holdout proposed edits yielded one historical shadow admission, no holdout admission and zero confirmed user-facing results; see [refiner admission funnel](../FASHION_REFINER_DIAGNOSTICS.md). Missing wearer-dependent evidence is not an engine failure by itself.

The full arm returns four photos for the commute, removing the cardigan, keeping the shoes and explicitly noting the more relaxed footwear. For the indoor variant it does not elevate the heavy layer over a cardigan. The older red-cardigan/white-blouse/grey trousers/blazer/trainers report has an executable controlled regression (no original historical state claimed); it preserves a locked cardigan and does not add a competing structurally overlapping blazer. These are behavioral results, not human acceptance.
