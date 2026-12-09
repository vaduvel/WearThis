# Neural Stylist v2.0.2 data-pipeline correction

Experimental only. The model architecture and visual encoder are unchanged. The feature schema is now v2.0.2: 26 controlled context style goals were added after a real corpus audit exposed context collisions. The generic Swift encoder accepts the new version. Old v2.0.1 checkpoints must not be used with this schema; retrain and export anew.
No private images, embeddings, weights or datasets are checked in.

## Run locally (Codex on Mac)

From tools/neural-stylist-v2, with a Python environment containing numpy and torch:

    python3 -m unittest -v test_data_pipeline
    PYTHON=python3 bash run_contract_checks.sh /private/local/contract_v202

Extract the Academy / Visual Library ZIPs into separate local directories. Existing
migrate.py --dot, --library3, --academy1, --academy2, --academic switches still work.
For new libraries use the repeatable --library directory switch:

    python3 migrate.py --library /private/local/WTV04 --library /private/local/WTV05 \
      --academy2 /private/local/Academy02.zip --out /private/local/migrated_v202

Do not import the same W03 data with both --library3 and --library. Generic libraries
are training-only source cohorts. Preserve separate held-out real data. By default
the importer uses metadata only, even when valid image files exist. The field_coverage.json
report counts actual encoded known masks and labels; inspect rejected fields and
conflicts before training. Unmapped information remains in the source audit.

### Visual cache for new libraries

Use --library-cache path/to/cache.jsonl (repeatable) only after running the pinned
Marqo extractor locally. One row per garment:
- id, values (768 finite numbers)
- source_photo_sha256, sha256 (the exact prepared encoder input)
- encoder_input_path (relative to that library directory)
- encoder_revision, preprocessing_revision, coreml_weight_sha256 (match feature_schema.json)

The importer verifies file hashes and exact declared revision pins. It does not
independently prove that a cache vector was computed from that image. Generate
receipts using the existing native extractor, never invent embeddings. Uncached
items retain visual-present=0. Existing legacy loaders still follow their original
cache formats. Keep raw images and vectors private.

### Relation evidence

Optional a_evidence/b_evidence on a comparison, or relation_evidence on an outfit:
{"kind":"declared_garment_estimate","source_id":"lesson-001","values":{"top_volume":0.8}}

Allowed kinds: declared_garment_estimate (only top_volume, bottom_volume, shoe_mass),
observed_on_body, verified_measurement. Values and source IDs must come from actual
observations or explicitly declared estimates, not the preferred outcome. A claim
of observed_on_body must be checked against its actual reference by the data curator.
Do not invent body geometry from isolated images. Unavailable fields stay masked.
A raw Pinterest board is not a garment embedding or a validated label. Use original
structured lessons, authorized imagery and clearly identified AI teacher annotations.

### Training experiments

Use identical visual development/validation cohorts for two runs; create a fresh,
independent real test cohort and reserve it until selection is frozen.
First run the baseline without pretraining:

    python3 train.py --dataset /private/local/migrated_v202/corpus.jsonl \
      --dataset /private/local/development_validation.jsonl \
      --out /private/local/baseline_v202 --epochs 24 --patience 5

Then run staged metadata pretraining using the separately audited Academy02 corpus:

    python3 train.py --dataset /private/local/migrated_v202/corpus.jsonl \
      --dataset /private/local/development_validation.jsonl \
      --pretrain-dataset /private/local/migrated_v202/diagnostic_metadata.jsonl \
      --pretrain-epochs 20 --out /private/local/pretrained_v202 --epochs 24 --patience 5

Check that diagnostic_metadata contains only eligible metadata-only data. The runner
requires disjoint garment IDs, source groups across fit/evaluation partitions, and
exact photo/input hashes. It trains the same architecture first with missing visual
inputs, then initializes its visual-stage run from that state. It does not create
fake visual vectors. Marqo-only arm skips metadata pretraining. Compare baseline and
staged results separately; use fresh test only after choices are frozen. Use --device
mps only if supported. No production checkpoint is justified by a smoke test.

The corpus review removes exact duplicate input/target pairs (including A/B swaps)
and masks contradictory heads for identical identified inputs. It reports affected
IDs. It is not a perceptual near-duplicate detector or expert label-quality judge.
The selection/validation logic is inherited from v2; a reused development set
remains development, not new independent evidence. Do not tune on historical test.

## Remaining Mac work

Run actual local datasets through migration, verify coverage, inspect conflicts,
create a larger source-disjoint evaluation cohort, perform baseline/staged training,
export Core ML and check real-device performance. Existing PFIE runtime remains
experimental and default-off; no new iOS deployment is included.

## Executed independent host checks (2026-12-09)

Tested against owner-provided W03 Visual Library (57 comparisons, 16 garments)
and WT04 Synthetic Styling Pilot (60 comparisons, 52 referenced garments).
Both were imported without Marqo embeddings. This verifies migration and the
metadata training path, not visual generalization.

- 8/8 data pipeline unit tests passed.
- 12/12 mechanical dimension traces had nonzero input gradients.
- Python–Swift trace parity: 13 records, 449748 numeric values, maximum
  absolute delta 2.1475982658891724e-08 (tolerance 1e-06).
- Additional Swift parity: 14 records, 484344 numeric values, maximum
  absolute delta 2.384185793236071e-08 (tolerance 1e-06).
- Diagnostic training on CPU (PyTorch 2.10.0+cpu): four model arms, two epochs,
  one seed, 56 supervised W03 rows, three applicable arms pretrained on 57
  WT04 metadata rows for two epochs. No validation cohort, no selected checkpoint.
  All four runs completed. No improvement or independent quality claim.
- Before adding context goals and legacy tuck/untuck aliases, corpus review
  retained only 54 W03 and 45 WT04 rows. After this correction, it retained
  56 and 57 respectively. The four remaining rows have no supervised target.
  The original apparent contradictions were caused by distinct declared style
  briefs collapsing to the same encoded context; two WT04 styling-action pairs
  were also previously indistinguishable.

Style goals are controlled descriptions of the requested outfit, not teacher
verdicts. At runtime the future PFIE caller must provide only actual user or
request goals; otherwise the field remains unknown. Do not copy an outfit's
desired training label into its inference context.

The full 3132-row Academy02 archive and historical real-photo challenge were
not available to the independent host smoke test. Mac/Core ML export and
physical device evaluation remain to be executed. Existing historical results
apply to the old schema only.
