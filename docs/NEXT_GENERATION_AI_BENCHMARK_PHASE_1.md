# WearThis Next Generation AI Lab: Phase 1 benchmark

**Result: keep FashionCLIP INT8 + Apple Vision as the default.** Marqo FP16 is a promising recognition research candidate, but it did not clear the frozen native parity gate under the tested compute request. SAM 2.1 Tiny is promising for *assisted* correction, not an unattended replacement. BiRefNet Lite has no default path given cost and lack of independently confirmed quality. No candidate stage ships with the app.

## Method and evidence boundary

- Physical iPhone 13 Pro, iOS 27.2.1, 8 December 2026. A hosted native XCTest probe linked the exact standard app code at `6019097d8f4979a3d91c05ffe802a0a3bc8b7acb`, replaced only the scratch app entry with a non-persistent blank root, and loaded one research experiment at a time under the existing development Lab identity. No optimizer, recommendation model or manually confirmed attribute was altered. No physical iPhone 17 Pro was attached; simulators were not used for device numbers.
- The same original bytes were checked against the sealed 27-image development manifest on the device. Manifest SHA-256 `6dd533c5919d50368c4684306ae49c8c2c4d10b7730b5dbcd7a6559c7d7083b0`; private label sheet SHA-256 `286cd35766b06acb83163a807d3b9404c0add83c34f712d24832b5d8d6d9c348`. This is a development corpus, **not an independent holdout**. There are 27 category, 22 subtype, 20 primary color and 22 secondary-set labels, but no complete independent visible-attribute labels or dense masks. Keep unknown fields ungraded.
- The baseline full-import metric includes actual local preparation, Vision, palette, encoder and proposals. Marqo deliberately used preprocessed tensors produced by the exact offline Pillow/OpenCLIP transform (EXIF orientation, RGB bicubic square squash, (pixel/255 - .5)/.5), not a different native resizer. Only compare model-invocation times to FashionCLIP's isolated encoder, not to full import. No product threshold was fitted or transferred to Marqo. Dot score is cosine of 768-D unit vectors, not confidence probability; the official corresponding tokenizer and text tower generated 67 compatible prototypes offline, not FashionCLIP vectors.
- p95 uses nearest rank; the encoder-only sampling drops the first input after load. First-use loads in a test process include Core ML caches, not a fully reboot-cold OS. Same-run v3 followed v2, so the two first-observe times and E2E timing differences should not be attributed to prototype compute cost. CPU/GPU/ANE compute settings report requested configuration, not actual per-op placement.
- All inference and scoring were local and models were already staged; no cloud inference or paid API was called. The phone's connectivity settings were left untouched, so airplane-mode behavior is not separately verified. Nominal thermal snapshots and process peak readings are not a sustained energy or thermal qualification. A separate physical preflight/cancellation-and-retry test passed: FashionCLIP absent image, canceled observe and valid retry; SAM invalid prompt, canceled predict and identical same-embedding redo; BiRefNet missing model, canceled predict and valid CPU retry; Marqo FP16 truncated tensor, cancellation in a scratch caller before prediction and valid CPU retry. In-flight synchronous Core ML calls were not interrupted; runtime overload, app lifecycle recovery and INT8-specific cancellation remain separate gates.

## 1. Fashion recognition

| Method | Category raw top-1 | Category accepted: correct / wrong / abstained | Subtype result | Warm encoder p50/p95 | Decision |
|---|---:|---|---|---:|---|
| A. FashionCLIP INT8 + v2 | 25/27 | 22 / 0 / 5 | 10/22 raw; 9 accepted correct, 5 wrong, 8 abstained | 3.48 / 3.79 ms (shared encoder) | Incumbent control |
| B. FashionCLIP INT8 + v3 | 25/27 | 22 / 0 / 5 | 19/22 raw; 16 accepted correct, 0 wrong, 6 abstained | Same encoder | Incumbent Lab reference |
| C. Marqo FP16 | 27/27 | No promotion/calibrated acceptance rule | 22/22 raw top-1 given raw category | 8.76 / 9.04 ms | **PROMISING**, parity and holdout open |
| D. Marqo INT8-weight-only | 27/27 | No promotion/calibrated acceptance rule | 22/22 raw top-1 given raw category | 6.85 / 7.01 ms | **QUALITY_REGRESSION** in conversion parity |

All raw subtype rows use the same WearThis label/category eligibility rule conditioned on each model’s raw category, before any abstention. V2 lacks the expanded v3 vocabulary. FashionCLIP’s path uses a prepared original; Marqo tensors use approved original bytes with its native reference preprocessing. In raw category, both FashionCLIP controls missed one of four outerwear and one of five trousers; no other raw category errors. The same 27 category references comprise dress 2, outerwear 4, shirts 6, shoes 4, skirts 2, sweaters 4 and trousers 5. Both Marqo configurations got each class correct on this development sample. The private evidence includes per-class raw/gated outcomes and each incorrect prediction or abstention. The incumbent expanded v3 prototype design and known-case prompts may reflect development knowledge; keep any holdout disjoint.

For both controls, default color produced 6/20 correct primary (11 wrong, 3 abstained) and 16/22 exact secondary sets (5 wrong, 1 abstained). Secondary sets with no proposal serialize as the empty set under the previous replay's empty-set convention. The earlier **separated-color** 15/20 and 17/22 used a different policy and are not a regression comparator. Marqo never proposed new colors in this benchmark. WT016 and WT018 remain explicit blue-denim checks; no new color fix is claimed. Development per-fixture errors, absence of proposals and regressions are in private structured evidence.

- FashionCLIP standalone warm input preparation 41.99/53.02 ms p50/p95; application full-import v2 208.47/341.72 ms, v3 179.64/231.43 ms. First full provider observe 5296.78 ms for v2 starting the process's model work vs 81.70 ms for v3 after v2. First standalone load after both 31.32 ms. Whole probe peak RSS 514,146,304 bytes, not a variant-specific model-only reading.
- Marqo first local model load: FP16 3349.23 ms, INT8 2619.35 ms. First encoder calls 15.07 and 10.40 ms. Host-tensor read, validation and tensor load medians 0.55 and 0.41 ms; prototype dot/rank 3.62 and 3.52 ms. Full photo-to-output path was **not** ported or timed. Shared process high-water RSS 434,176,000 bytes; the second value is not an isolated INT8 peak.
- Same synthetic RGB parity against upstream OpenCLIP: macOS FP16 worst cosine across eight synthetics .99994242, INT8 .87939274; on iPhone `.all` for one frozen case FP16 .99841273 (max element error .01022141), INT8 .87894315 (max .12069129). The existing FP16 >.999 assertion failed, while all 54 exploratory native rows were exported. Separate native FP16 diagnostics with the exact same synthetic pixels yielded .99996638 on CPU-only and .99999952 on CPU+GPU, each clearing the unchanged gate on that one case. Do not waive the all-compute failure or certify the alternate paths from one synthetic match. Mixed-INT8 is a separate host diagnostic, .99986434 minimum on eight synthetics, not device-verified or a replacement for D.
- No trusted calibration curve for Marqo was established. Rank coverage on this set is not abstention compatibility; quoted scores are uncalibrated. Additional labels and a frozen independent operating point are required before drawing conclusions about visible attributes or an acceptance threshold.

## 2. Promptable masks: Apple SAM 2.1 Tiny

**PROMISING for manual correction only.** The three official FP16 packages loaded and ran on 27/27 inputs using CPU+GPU requested. On seven priority cases the final pass used selected positive, negative and, where relevant, paired points; the other 20 used a center-seed for workload coverage only. Across identical scored anchors (excluding neighborhoods close to any submitted point), the final assisted mask kept 41/41 garment samples and retained 1/40 background samples. Unattended Vision kept 41/41 and retained 15/40; on WT019 bedding specifically, 0/6 vs 6/6. This is assisted-vs-unattended behavior, not an equivalent-input win. The binary output is not an alpha matte, so translucency and fine-edge quality remain ungraded.

| SAM stage | Physical result |
|---|---:|
| Triplet cold load (once) | 478.71 ms |
| First decode + encode + three prompts + mask report | 6993.56 ms |
| Warm encoder p50/p95 | 325.07 / 326.90 ms |
| Warm first prompt p50/p95 | 63.29 / 147.28 ms |
| Same-points warm prompt redo p50/p95 | 30.49 / 32.57 ms |
| Seven priority first multi-point passes p50/p95 | 103.36 / 773.15 ms |
| Seven priority same-points redo p50/p95 | 30.59 / 37.91 ms |
| Decode, fresh embedding, three prompt passes and mask rendering p50/p95 | 995.24 / 1188.07 ms |
| Lifetime physical footprint peak | 417.66 MiB |

Unattended Vision on the same inputs returned 24 single-instance and three two-instance observations. Its isolated warm request p50/p95 was 16.65/17.86 ms. That excludes input decode, optional preview rendering, and segmentation proposals in the full import. Do not directly compare this request time with SAM's three-interaction E2E. No figure here assumes a hardware Neural Engine route.

### Adaptive Photo Studio comparator

The shipped component code was invoked directly without enabling a runtime flag. High-resolution Vision produced 4/7 priority previews and rejected the three two-instance footwear cases as single-subject outputs. Explicit pair selection accepted 3/3 with both positive points; on those exact three cases, pair, SAM, unattended Vision union, and BiRefNet each kept 18/18 foreground anchors and retained 0/18 background anchors. The component's public iOS iterative route returned local assets not ready on all 7 attempts; no download was requested, and missing masks are unavailable, not zero retained background. High-res preview E2E for four successes was 171.04/341.08 ms p50/p95; explicit pairs 174.60/216.57 ms for three. These application routes include diagnostic render/palette and cannot be equated to raw mask prediction.

## 3. Automatic mask: BiRefNet Lite

**PERFORMANCE_REGRESSION for an automatic second pass.** The pinned FP16-compute/FP32-I/O third-party release ran CPU-only on iPhone 13 Pro, first with a separate WT005 smoke and then a guarded run of all 27. Warm model p50/p95 1474.22/1498.39 ms; warm complete segmentation path with source validation and postprocessing 2049.95/2112.41 ms. Cold model load (after the earlier smoke and fresh process) 3603.82 ms. Peak physical footprint 605,128,976 bytes (577.10 MiB); peak process RSS 843,497,472 bytes (804.42 MiB), distinct metrics. Thermal state went from nominal to fair. The earlier smoke passed with 1.99 s elapsed segmentation and 553.08 MiB peak physical footprint. This is not a sustained energy/power test.

Unattended BiRefNet kept 41/41 garment samples and retained 2/40 background samples, versus Vision's 41/41 and 15/40; on WT019 both it and assisted SAM rejected all six sampled bedding points. BiRefNet retained one sampled background point on the WT005 clean control, where Vision and SAM retained none, and one on WT016. Do not apply a suspicious-mask fallback by default. An optional manual review is worth studying only after a common-resolution and dense-mask edge benchmark. In the separate iMac CPU-only synthetic parity control against the independently pinned FP32 Core ML export, thresholded pixel agreement was 99.983692%, alpha MAE .00018672, max alpha difference .12936106. The publisher warned of accelerator memory pressure, and a separate iMac all-compute process did not finish in its exploratory window. No non-CPU physical BiRefNet numbers were collected or inferred.

### Same seven-case sparse anchor rubric

Normalized top-left original-frame anchors were selected blind to model outputs. Exclude samples within .03 normalized units of any assistance mark from **all** comparisons; classify opacity ≥ .5 using each route's 3×3 median sample. Positive preservation and background contamination are separate denominators. Crop-only previews are not sampled as full frame: the Adaptive renderer supplied its in-frame pre-crop review alphas. Output scales differ, so small edge comparisons are material for the next dense-mask test, not precision claims. The seven cases are development observations, not a population-level mask result, IoU, edge F-score, or proof that visible material/color and footwear are consistently recovered.

| Method | Scope | Foreground preserved | Background retained |
|---|---|---:|---:|
| Unattended Vision union | Full seven | 41/41 | 15/40 |
| Unattended BiRefNet | Full seven | 41/41 | 2/40 |
| Assisted SAM (positive/negative/pair) | Full seven | 41/41 | 1/40 |
| Adaptive high-resolution Vision | Four single-subject successes | 23/23 | 15/22 |
| Adaptive explicit pair | Three footwear pairs | 18/18 | 0/18 |
| Adaptive system iterative segmentation | Seven asset-not-ready results | Unavailable | Unavailable |

## Artifact provenance and size

Sizes below are logical file bytes. App bundle bytes include fixtures and test code; actual iOS allocation, thinning, caches and released installed delta are not measured. No model or media is checked into this branch. See the [actual compiled artifact manifests](../tools/nextgen-ai/compiled-model-manifests.json) for each engine's exact compiled file hashes.

| Artifact | Source/package bytes | Compiled model bytes | Signed scratch bundle |
|---|---:|---:|---:|
| FashionCLIP INT8 (MIT), v2/v3 differ only by prototypes | FP16 not re-exported in this run | 88,319,437 | 127,041,435 |
| Marqo FP16 (Apache-2.0) | 184,716,272 | 184,740,123 | 422,951,311 (both variants + private inputs) |
| Marqo INT8-weight-only | 92,755,943 | 92,787,953 | Same bundle |
| Apple SAM triplet FLOAT16 (Apache-2.0) | 79,644,968 | 79,707,212 | 207,730,439 |
| BiRefNet Lite FP16 compute / FP32 I/O (MIT; third-party conversion) | 95,375,730 extracted; 82,250,830 archive | 96,163,315 | 224,282,956 (smoke harness) |

FashionCLIP checksum: [exact compiled file lock](../tools/pfie-model/smart_import_qa_lock.json), v3 `5d911678a3c05406776e9f3f042a2fac476552996e36a0d62f6beaa49a968c90`. Marqo [conversion and pinned hashes](../tools/nextgen-ai/marqo/README.md); Apple SAM [frozen revision and individual SHA-256s](../tools/nextgen-ai/sam/SAM_README.md); BiRefNet [pin, checksums and licensing](../tools/nextgen-ai/birefnet/birefnet-lite-manifest.json). These are engineering provenance checks, not redistribution approval for weights, training sets, third-party demo media or user photographs.

## Next gates

- Marqo: freeze the viable compute profile and test parity across substantially more varied reference inputs, then label an independent garment/session-disjoint evaluation set, calibrate acceptance/abstention, and measure canonical native preprocessing and full-import behavior; independently profile compute placement.
- SAM: test equivalent scripted/human correction workloads against Adaptive, measure removal and false cuts with dense unprompted holdout masks, collect energy and fail-closed/cancel-recovery under sustained use, and grade translucency, fine edges and palette changes separately.
- BiRefNet: no default second pass. Retain the portable CPU-only implementation as a benchmark, guard resource/thermal ceilings, and re-test the clean-control background regression and edge mattes on dense, consented examples before a user-driven review proposal.
- Missing today: independent holdout/dense masks, new physical iPhone 17 Pro control, throughput under extended battery/thermal load, measured installed OS allocation, in-flight cancellation/lifecycle recovery and disconnected-network persistence. No branch or model promotion clears on this evidence.

## Protected storage and handback

The signed prior clean Adaptive Lab build 3 was reinstalled after each scratch stage and verified in the final device inventory. WearThis original build 8 and QA build 20271211 were neither launched nor replaced. Before/after SHA-256 file and directory manifests for the three existing wardrobe storage roots matched exactly: Original 13 files, QA 61, Lab 11 (85 total). The scratch host does not initialize wardrobe storage; bundled test media and model assets were removed when the exact prior clean build was restored. The private evidence includes aggregate integrity hashes and actual native masks/metrics, not raw user files or device identifiers.
