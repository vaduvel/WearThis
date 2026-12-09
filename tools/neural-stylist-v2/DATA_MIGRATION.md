# Neural Stylist v2 private data migration

`migrate.py` normalizes private inputs for the experimental trainer. Pass explicit local paths; it requires no network, does not modify the source datasets, and verifies both original crop hashes and Marqo input hashes before using a cached 768-vector. The Owner Visual Library W03 archive's 16 new vectors were extracted offline with the same pinned Marqo FashionSigLIP FP16 Core ML model (weight SHA-256 `bb462328dbeaf8d162fb62b7ced120548ada28e2e3ee34269d7e0376280e1d6c`) from separately prepared 384×384 JPEGs. Source item and pair IDs, original manifest/label metadata and provenance remain available in the private output. Do not commit the data outputs, personal files or images.

```sh
python3 tools/neural-stylist-v2/migrate.py \
  --dot /path/to/accumulated_W06 \
  --library3 /path/to/extracted_and_encoded_owner_visual_library_W03 \
  --academic /path/to/fashion_dataset_2027/experiment \
  --academy1 /path/to/fashion_academy_v1 \
  --academy2 /path/to/fashion_academy_02.zip \
  --pilot2 /path/to/owner_visual_pilot_W02.zip \
  --out /private/path/v2_data
```

| Feed | Count | Treatment |
|---|---:|---|
| Accumulated Dot W03–W06 | 76 contextual comparisons, 44 garment crops | One synthetic, reused wardrobe. Training only. W04/W05 subsets are not double-counted. Only 33 explicitly grounded axes mapped from their source explanations. |
| Owner Visual Library W03 | 57 contextual comparisons, 16 garment crops | Separate synthetic wardrobe, training only. 51 compare individual visual garment composites; six are hypothetical styling-action comparisons using fixed crops. No rendered body geometry. Standalone suitability labels remain separate and unpaired. |
| Historical test | 14 comparisons, 10 decisive | Retained separately as a known benchmark; no fit/model selection. Real **garment crops** recombined into boards, not real worn outfit pairs. |
| Fashion Dataset 2027 NTNU development and Academy v1 | 11 + 48 comparisons | Diagnostic only; preserve original cohorts and verdicts. Old/ambiguous images are not the v2 training foundation. |
| Academy 02 Critic/Refiner | 3,132 comparisons | One overlapping synthetic metadata-only cohort. Diagnostic only, not thousands of independent visual judgments. Preserve all original axes in audit; adapt the 162 explicit footwear-fit labels as the closest v2 axis. |
| Owner Visual Pilot W02 | 13 candidate garment crops and three numbered outfit references | Quarantined candidates only. No rendered controlled comparison or verified identity match. |

The fitting corpus has 133 rows: 118 decisive overall comparisons, 14 overall ties and one abstention. Each pair has `targets` isolated from the input. Audit rationale, source IDs, changed-side, source paths and original verdict are **not features**. The report lists each axis separately: blank judgments are not negatives, and an overall preference does not default to a dimension label. Product evidence does not establish true on-body fit, thermal performance, fiber composition, visible-at-wear cuffs, hem/ankle geometry or garment length measurements. Pinned attributes use the app vocabulary, including unknown values when evidence or a safe mapping is absent. Duplicated garments or exact image hashes cannot cross the new training and historical-test boundary.

No new independent validation split is claimed: both trusted synthetic training cohorts contribute unique information. The historical corpus is only a known, small regression signal, and it contains no explicit new dimensional judgments. Avoid reusing it for hyperparameter selection or treating any result there as generalization, training readiness, or a release recommendation.
