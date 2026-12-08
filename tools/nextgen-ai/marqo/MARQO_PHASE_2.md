# Marqo Phase 2 test lane, development only

The Phase 1 FP16 and mixed-INT8 diagnostic packages were read back and
verified against their exact package-file manifest. No thresholds, model
weights or product configuration were changed. Mixed INT8 means weight-only
compression of selected internal transformer linears: stem and first/last
eight linears remain FP16. This is not the first-phase global INT8 artifact.

## Contracts and evidence

- `freeze_marqo_parity.py` reproduces 56 generated references in a private
  staging folder using the same explicitly pinned Phase 1 Python environment
  and source hashes. The generator writes a source lock before running a
  model. Geometry encompasses thin, odd-dimension, square, tall, wide, small
  and large frames, eight EXIF orientations; content includes flat colors,
  soft variations, structured and random textures, and asymmetric patterns.
  See `marqo-phase2-manifest.json` for hashes. Inputs are never garment labels.
- `MarqoNativePreprocessor.swift` uses UIImage-free public ImageIO
  orientation and a separable antialiased fixed-point bicubic implementation
  compatible with pinned PIL, followed by float32 RGB normalization. It
  accepts bounded, opaque 8-bit RGB. Current decoder/ICC coverage does not
  establish parity for HEIC, CMYK, alpha, HDR or arbitrary color spaces.
  The end-to-end proposal harness uses the same opaque canonical JPEG that
  incumbent product preparation supplies.
- `MarqoPhase2Probe.swift` times image preparation, canonical bytes staging,
  native preprocessing, encoder, ranking and proposal. Both candidates and
  FashionCLIP v3 use the same full source preparation and explicit
  measured separated-color policy. Subtype eligibility is scoped by predicted
  category, ties use lexical label ordering, and corrections are disabled
  in this no-persistence harness. Raw ranks do not imply acceptance.
- The frozen embedding gate is strictly cosine > .999 on every exact and
  native input. Pixel tolerance is a separate assertion, not a way to waive the
  embedding gate. PNG was bit-exact on host; ImageIO JPEG differed from PIL
  by at most 3 levels in the larger suite. Both FP16 and mixed passed all 56
  synthetic exact-tensor host checks and only 55/56 native-tensor checks.
  `mx50` (2×3 JPEG, orientation 3) failed both native routes (.9980756/.99806136).
  Existing app source shows no minimum-photo dimension rule to exclude it.
  `check_marqo_jpeg_decode.py` only diagnoses this on the host: the already
  installed libjpeg-turbo 3.1.4.1 decoded all 16 generated JPEGs bit-for-bit
  against Pillow's 3.1.0, including mx50. It is not linked into the native probe,
  an approved iOS dependency, or a justification for relaxing the gate.
  [Official licensing](https://github.com/libjpeg-turbo/libjpeg-turbo/blob/3.1.4.1/LICENSE.md).
- Each 90-second sustained test repeats complete prepare → proposal, records
  per-iteration thermal and sampled memory, stops at serious/critical state,
  and saves no garments. Run separately per variant to avoid mixing process
  high-water histories. This is a bounded stress comparison, not device energy
  or battery-life qualification. Compute configuration is requested placement.

## Independent calibration and holdout: blocked until genuine labels exist

Recruit and consent independent wardrobe/photo donors. Hold calibration and
holdout apart by opaque garment *and session* IDs, independently annotate
category and nullable subtype with agreement/adjudication notes, then seal
the two inventories before annotation is revealed to the benchmarking
operator. Crop variants and duplicate/re-encoded originals stay grouped.
Capture normal phone photos including household lighting, hangers, textured
bedding, pair footwear, translucent fabric and diverse garment categories;
dense segmentation annotation is a separate blinded lane. Store original and
annotation bytes privately, never in the repository. Do not mix in WT001–027
or generated probes. Require both the consent and chronology records outside
of the evaluator; hashes alone cannot prove them.

Stage local photo data as a **private** `MarqoIndependent` bundle resource and
run the matching independent XCTest one model/partition at a time; it does not
consume answer labels. Provide each row's ID, input SHA-256, garmentGroup,
sessionGroup, provenance (`independent-consented`), category and eligible
nullable subtype in a protected separate adjudication manifest. Use the same
split and acceptance protocol for each eligible model, keeping the shipped
FashionCLIP policy visible as its separate baseline. Threshold *scales* need
not match across different embedding spaces.

`calibrate_marqo_acceptance.py` uses only the independent calibration ranks
and labels to choose per-stage minimum cosine and top-two margin. It
maximizes accepted coverage subject to at least 30 accepted calibration samples,
observed precision ≥ .95 and one-sided Wilson 95% precision lower bound ≥ .90.
These are screening criteria, not a family-wise statistical confidence claim
after tuning thresholds. Require model/revision/precision/compute/preprocessing
and test settings in the artifact lock; prevent rule changes between fitting
and holdout. The research utility hashes that lock, artifact evidence,
calibration labels and predictions; holdout predictions are sealed against the
frozen fit before the evaluator opens independent labels, then group
disjointness is enforced again. Null acceptance gates always abstain.
Condition subtype on accepted category, and count an accepted proposal under
the wrong category as wrong. Report raw top-1, accepted correct and wrong,
abstained, precision and coverage separately. No independent labels, no
calibrated acceptance; runtime Marqo proposals remain fail-closed.
