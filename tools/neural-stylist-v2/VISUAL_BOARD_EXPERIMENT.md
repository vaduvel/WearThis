# WearThis visual board learning experiment (V0.1)

**Research only.** Isolated from PR #8 application changes. No new iOS target, runtime
flag, production model, or modification to the existing Marqo encoder. No source
images, labels, embeddings, or trained weights are tracked.

## Why this exists

Existing Neural Stylist V2 consumes a set of garment slots, not a PNG/JPG outfit
board. Its pairwise loss requires explicit supervision. We need to preserve the
visual signal in the owner's 81 hand-selected Pinterest boards without treating
the entire infographic as a garment or using a generated replacement image.

The new offline runner reads the actual source pixels, crops one reviewed outfit
panel per side, preserves the full silhouette with deterministic letterboxing,
extracts visual features using a frozen locally supplied ImageNet ResNet18
backbone, and learns a shared ranking head with the existing overall + 12
dimension preference loss. The separate backbone is an experimental training
teacher; it is **not** a replacement for Marqo or a runtime dependency. Freezing
it is deliberate for a small pilot. This is not end-to-end VLM fine-tuning.

Optionally, a paired student uses the existing OutfitRanker contract, with
Marqo garment vectors (hybrid) or a metadata-only diagnostic arm. Compare
identically seeded student baseline and student with masked teacher margin
distillation. The student does not receive whole-outfit images, on-body geometry,
answers, explanation text, or teacher features at inference. The current native
context keys are whitelisted. Existing source/provenance input columns are masked.
No visual vector is synthesized. The original source images are never rewritten.

## Local Mac workflow

Use an isolated worktree of this branch. Python 3.10+ and an environment with
numpy, Pillow, PyTorch and compatible torchvision are required. No package,
model weight or image is downloaded by the runner. Use CPU initially; MPS is an
optional experiment. Obtain an authorized official torchvision ResNet18 state
dictionary (including original classification head), then record and verify
its SHA-256. Do not supply random weights for the actual experiment. The SHA
comparison detects byte mismatch; it does not independently establish provenance.

Keep output outside Git and use fresh output directories. Run from
tools/neural-stylist-v2:

    python3 -m unittest -v test_visual_board_experiment
    python3 visual_board_experiment.py inventory \
        --images /private/local/Pinterest81 \
        --out /private/local/pinterest81_inventory.jsonl

Inventory hashes and decodes each file without modification. Inventory alone
does not invent supervision or declare that the boards are usable.

## Minimal review manifest

A multimodal curator (or the owner) must inspect the boards and identify the
actual outfit panels and what the source demonstrates. For each comparison
provide:

- id, group, split (train / validation / test); related_groups for creator,
  wardrobe, wearer, session and source lineage shared across boards.
- a_panel and b_panel with relative file, full original SHA-256, bbox in
  oriented source-image pixel coordinates [left, top, right, bottom] (exclusive
  right/bottom), and reviewed_clean=true only after ensuring the crop contains
  one outfit and excludes verdict text, checkmarks, arrows and graphics.
- evidence_kind: photograph, illustration or unknown. Illustration remains
  illustration, not independently verified photographic evidence.
- label_origin: author_preference, human_preference, human_expert or ai_teacher.
- context: only genuinely requested conditions; unknown fields absent.
- targets: actual explicit A/B/tie (or unknown) per head, exactly the existing
  train.py target schema. Do not invent preferences when the board simply shows
  multiple equally unspecified valid looks.

Illustrative manifest row (NOT collected evidence, NOT a valid ready-made
dataset; replace file hash, crop coordinates and labels after visual review):

    {"id":"example-pair","group":"creator-wardrobe-01","split":"train",
     "evidence_kind":"illustration","label_origin":"author_preference",
     "a_panel":{"file":"board.png","sha256":"REPLACE_WITH_ACTUAL_SHA256",
                "bbox":[12,30,310,650],"reviewed_clean":true},
     "b_panel":{"file":"board.png","sha256":"REPLACE_WITH_ACTUAL_SHA256",
                "bbox":[325,30,625,650],"reviewed_clean":true},
     "context":{"occasion":"office"},
     "targets":{"overall":"A","dimensions":{"waist_definition":"A"}}}

JSONL is one object per line. All references from a board and any related
source/wearer/wardrobe must stay in the same partition. The runner rejects
exact board/panel reuse across partitions, reversed pair duplicates in the
same context and candidate cross-partition near-duplicates (dHash threshold 4).
This heuristic does not certify that all perceptual duplicates are excluded.
Manually review near-duplicates and common creators; never bypass the guard by
renaming files.

A board with only independent outfit formulas is still valuable knowledge,
but is not a pairwise example. Do not create artificial opponents. Keep these
boards in the inventory/knowledge corpus for a later absolute-suitability
objective. Never fabricate scores from checkmarks or treat a style choice as
a universal rule.

## Run 1 — direct visual learning

    python3 visual_board_experiment.py train \
        --dataset /private/local/pinterest81_reviewed_pairs.jsonl \
        --image-root /private/local/Pinterest81 \
        --encoder-weights /private/local/resnet18-f37072fd.pth \
        --encoder-sha256 ACTUAL_FULL_SHA256 \
        --out /private/local/pinterest81_teacher_v01 \
        --epochs 20 --seed 42 --device cpu

The teacher reads panel pixels and fits its head on actual labels. It does not
replace the images with text. Both train and validation must contain overall
supervision. Unknown heads are masked by the existing BCE. Test rows are read
only for source/panel identity checks; their labels are not consumed and no
test scores are computed here.

Output: pixel_teacher.pt and experiment_report.json. Report includes observed
and decisive label counts, per-head validation accuracy and BCE, validation
history, evidence origins and diagnostic limitations. All outputs are research
only; no release or model staging is performed.

## Run 2 — paired transfer to the existing runtime-shaped model

Where panel outfits can be mapped to actual garment items, add reviewed "a" /
"b" item arrays in the existing normalized schema and student_reviewed=true.
Reuse the existing pinned Marqo extraction and migration tools for actual
garment embeddings and lineage (see DATA_PIPELINE_V202.md). The hybrid path
requires every garment vector and photo/encoder-input hash. This experiment
checks the normalized contract and split identities, not the original
Marqo receipt independently; the existing cache validation must precede it.

Use the same command with a fresh --out and:

    --student hybrid_relational

For metadata-only diagnostic transfer, use --student metadata_relational.
Do not claim this is a visual student: only the teacher saw pixels.

It trains two existing OutfitRanker instances using the same rows,
initialization, seed and optimization: direct supervision versus direct
supervision plus teacher preference probabilities on observed heads only.
No unknown head is filled with a pseudo-label. The teacher probabilities are
in-sample; this is a preliminary ablation, not independent evidence of benefit.

Both student checkpoints have the current schema hash, model_spec, state_dict
and head_names used by export.py, but are explicitly diagnostic=true. Do not
stage them. Existing export.py can attempt an explicit diagnostic conversion
with matching normalized data; conversion, numerical parity, iPhone latency
and held-out aesthetic quality are separate checks. No production checkpoint
selection receipt is written.

## What counts as a successful pilot

1. All 81 source files inventoried; actual counts, not assumed.
2. Each admitted comparison tied to original pixels and explicit source label.
3. No cross-partition source/garment/board/near-duplicate leakage found.
4. Actual teacher training completes, including observed coverage by head.
5. Where possible, baseline versus distilled student on the same validation
   partition. If no useful student mapping exists, report teacher-only.
6. Evaluate separately on a fresh unseen real-garment/wardrobe cohort after
   choosing a frozen research configuration. User's wife's preferences are a
   meaningful personal acceptance criterion, not a universal aesthetic truth.

The 81-board pilot may be too small, too correlated, or predominantly
illustrated. Do not claim generalization from training loss or validation
scores alone. No automatic expansion, fabricated comparisons, image
regeneration, external service, or production switch is permitted.

## Current limitations

This initial extension does not automatically segment panels, read their text
as a VLM, derive labels without review, or implement an absolute suitability
head. Whole board diagrams are preserved as reference material. The experiment
has no native wiring and must be run locally with the owner's actual files and
verified weights. The test module uses generated mechanical fixtures only;
these are not part of the private training corpus.
