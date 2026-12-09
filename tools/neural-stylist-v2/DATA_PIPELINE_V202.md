# Neural Stylist v2.0.2 data-pipeline correction

Experimental only. The existing model, tensor schema and Swift encoder are unchanged.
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
