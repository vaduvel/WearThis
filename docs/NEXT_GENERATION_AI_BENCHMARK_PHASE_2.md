# WearThis Next Generation AI Lab — Phase 2

**Keep FashionCLIP v3, automatic Apple Vision and the existing separated-color policy.** Marqo remains fail-closed and SAM is manual, separately opted-in Lab research. BiRefNet remains the Phase 1 benchmark adapter only. No promotion or change to Product Completion/main.

## Evidence scope

Phase 1 source pin: `bdc03dfee6640ba545f904b468b4671b95520487`. Target: physical iPhone 13 Pro, iOS 27.2.1, 8 December 2026. A hosted native XCTest build and a scratch UI host used the existing signed development Lab identity and passed checked fixtures to the actual component/store. No production application was installed, no paid/cloud inference or network fallback was called, and no experimental weight is checked into this branch. Standard unsigned Release built and standard simulator units passed 118/118; the standard binary was checked to be free of guided feature symbols/launch string. These do not replace the device results.

The original 27 images remain development-only. They were not used to fit thresholds, and their category, subtype and color labels are not a benchmark of broadly visible attributes. The distinct 56 generated pattern/orientation references test numerical implementation only, not garment recognition, and contain no semantic ground truth. Neither set is a consented, garment/session-disjoint calibration or holdout.

## Marqo FashionSigLIP: canonical native path and frozen artifacts

Reused Phase 1's pinned FP16 and mixed-INT8-weight artifacts, official OpenCLIP transform and compatible 67-prototype catalog, with no FashionCLIP vectors in the Marqo space. The native Swift path implements EXIF orientation, Pillow-compatible antialiased bicubic square squash and normalized planar RGB. PNG geometry matched byte-for-byte in the host probe. Native platform JPEG decode can differ from Pillow, even after getting geometry and channel order right.

The parity gate stays **cosine > .999 on every input**, both from frozen reference pixels and from its native Swift decode path. Do not waive an outlier or substitute an average. On M1 macOS CPU-only, both artifacts passed 56/56 from exact tensors (minima FP16 .9998024, mixed .9996479), but only 55/56 from native decoded tensors. Generated tiny JPEG `mx50` produced FP16 .9980756 and mixed .99806136. A separately installed host libjpeg-turbo diagnostic matched pinned Pillow RGB on all 16 JPEGs, including mx50; it is **not integrated into iOS**, not bundled and not a passed native release path.

Exact input byte hashes, [actual compiled artifact manifests](../tools/nextgen-ai/phase2-compiled-manifests.json), source, full checkpoint/prototype identities and Core ML package files: [Phase 2 pinned manifest](../tools/nextgen-ai/marqo/marqo-phase2-manifest.json), [reference generator](../tools/nextgen-ai/marqo/freeze_marqo_parity.py) and [implementation notes](../tools/nextgen-ai/marqo/MARQO_PHASE_2.md). Assertions compare frozen RGB tensors and embeddings before class ranking. These are engineering provenance checks, not redistribution terms for checkpoints or input images.

The phone photo-to-proposal benchmark uses identical normalized originals produced by `GarmentImages.prepare(at:)`, the same category/subtype eligibility rule, palette extraction with the existing separated color policy, and raw labels/ranks for each arm. Incumbent accepted outcomes use its existing gate. Marqo acceptance is deliberately separate and remains 0 accepted until calibration, not equivalent to raw top-1 accuracy. The labels do not establish precision at a deployable threshold.

### Physical numerical gate

| Model, Core ML request | Exact tensor: cases > .999 / min cosine | Swift decode: cases > .999 / min cosine | Result |
|---|---:|---:|---|
| FP16, CPU+GPU | 56/56 / .99999642 | 55/56 / .99746817 | Native gate fails only `mx50` |
| FP16, CPU only | 56/56 / .99980289 | 55/56 / .99830413 | Native gate fails only `mx50` |
| Mixed INT8, CPU+GPU | 56/56 / .99981284 | 55/56 / .99703622 | Native gate fails only `mx50` |
| Mixed INT8, CPU only | 56/56 / .99964803 | 55/56 / .99796849 | Native gate fails only `mx50` |

All 40 PNGs and one of 16 JPEGs matched the exact OpenCLIP tensor on device. The native JPEG tensor tolerance passed on all 56, including `mx50`; the unchanged embedding gate did not. This isolates a decode-propagation discrepancy across both compute types, not an encoder mismatch on the exact frozen pixels. Mixed INT8 uses the better-preserved middle-layer-only quantization design, not Phase 1's failed full quantization. It is not marked drop-in compatible.

The first full native attempt correctly rejected an unsupported prepared layout. Metadata inspection isolated a supported contract gap: nine prepared development JPEGs retain Display P3. Phase 2 now explicitly preserves the numeric colorants for opaque Display P3 **prepared JPEGs** by drawing into the same profile, rather than silently converting to sRGB; it still rejects unsupported alpha, non-RGB, and wrong layouts. A real phone synthetic numeric-colorant test matched the equivalent opaque sRGB JPEG exactly (max and mean normalized tensor delta **0**). The strict raw 56-case references did not use this bypass, and the `mx50` decode parity failure remains.

### Actual complete photo-to-proposal results

All three repaired runs processed 27 originals offline in separate phone XCTest processes; these are signed Debug scratch measurements, not production release timing. No saving or UI was timed. p95 uses nearest rank; the first entire photo is excluded from warm metrics. First provider recognition is not an isolated v3 model initialization; the same prepared JPEGs continue to feed the unchanged production reference.

| Model | Raw category / eligible subtype | Accepted category / subtype | Warm whole path p50/p95 | Explicit model init | Peak RSS / maximum sampled physical footprint |
|---|---:|---|---:|---:|---:|
| FashionCLIP v3, unchanged provider | 25/27; 19/22 | 22/27 and 16/22, all accepted correct; 5 and 6 abstain | 258.70 / 320.36 ms | 6342.51 ms first lazy recognition, includes other work | 266.03 / 62.75 MiB |
| Marqo FP16, CPU+GPU requested | 27/27; 22/22 | 0/27 and 0/22: all abstain, no calibrated gate | 671.18 / 765.94 ms | 306.42 ms | 430.48 / 92.72 MiB |
| Marqo mixed INT8, CPU+GPU requested | 27/27; 22/22 | 0/27 and 0/22: all abstain, no calibrated gate | 891.71 / 994.97 ms | 245.29 ms | 372.08 / 84.63 MiB |

Warm native preprocessing p50/p95: FP16 528.43/554.73 ms; mixed 538.41/561.02 ms. Warm encoder invocation: FP16 38.39/40.53 ms; mixed 203.73/207.00 ms. Reduced model storage did **not** make this profile faster. This is measured configuration, not operation placement. Per-fixture incorrect/abstained outcomes and class-wise breakdown are available in the private evidence; categories and subtypes marked unknown in the sealed truth remain ungraded.

The delivered input SHA, prepared JPEG SHA, primary/secondary proposal values and palette-estimate indicators matched across all three runs for **27/27** fixtures. All three independently reproduced the separated-color policy's **15/20 correct primary** and **17/22 exact secondary sets**, with 2/5 wrong and 3/1 abstained respectively. Marqo produced no color classifier result, did not enable a product color flag and cannot change the measured-color policy. Once a user explicitly applies a guided segmentation to a photo, that cutout action does not reclassify the colors.

### Bounded sustained recognition trials

The first sequential stress group reached serious: the initial candidate stress runs either failed the unsupported-layout boundary or were stopped/skipped by the thermal guard. The repaired runner checks thermal state **before loading any model**, and early preflights for FP16 and mixed both skipped on a hot phone. One idle-cooled retry was allowed per candidate. We did not change battery/network/charging settings to force an outcome. These trials have different initial thermal states and are not an energy-efficiency ranking.

| Arm | Observed time | Rows | Thermal start → end | Warm whole path p50/p95 | Max sampled physical footprint | Lifetime process RSS | Result |
|---|---:|---:|---|---:|---:|---:|---|
| FashionCLIP v3, repaired standard-logic trial | 58.95 s | 292 | fair → serious | 181.02 / 228.93 ms | 58.27 MiB | 1402.33 MiB | stopped at serious (guard) |
| Marqo FP16, sole cooled retry | 89.15 s | 148 | nominal → serious | 691.65 / 782.13 ms | 88.33 MiB | 972.30 MiB | stopped at serious (guard) |
| Marqo mixed, sole cooled retry | 72.87 s | 90 | nominal → serious | 892.52 / 987.29 ms | 84.08 MiB | 650.97 MiB | stopped at serious (guard) |

No 90-second duration is imputed to a stopped or skipped run. Reaching serious is a measured operational limitation. RSS and periodically sampled physical footprint represent different accounting, not two estimates of the same memory.

## SAM 2.1 Tiny: real Adaptive Photo Studio integration

`Îmbunătățește decupajul` is exposed only when the compile-time Debug/Lab research gate and both Lab launch opt-ins are present. The same existing Adaptive Photo Studio handles imported drafts and saved garments; it displays ordinary positive/negative, explicit footwear pair, undo, cancel and apply controls, not model names. A first mark loads the staged three-model set lazily. Subsequent points reuse the image embedding. Original bytes and prior measured colors are never changed by this path. Only explicit Apply can change the derivative; it does not refresh accepted suggestions, wardrobe category or manually confirmed attributes. Estimates from a binary mask are not translucency preservation.

The actor serializes requests, invalidates stale/canceled results, retains bounded detached-mask history, and drops source, model and embedding after exit or memory warning. It does not claim release of OS-managed caches or interrupt a synchronous Core ML kernel mid-invocation. Device results distinguish guided same-point comparisons from ordinary unattended Vision.

On seven priority fixtures: SAM returned 7/7 initial, 7/7 signed and 7/7 repeated-signed previews. The final signed stages kept 41/41 independently marked foreground samples and retained 1/40 background samples (near-prompt samples excluded); initial positive-only stages kept 32/42 and retained 1/42. The iOS iterative route returned locally unavailable assets for all 21 matching attempts, so **there is no signed guided quality or latency comparison against that route**. No OS model download was requested.

Explicit footwear comparison was independent of the three-tap signed comparison. Both SAM and the current Adaptive pair route got the **same two positive points** on each of three footwear fixtures: each returned 3/3 previews, kept 18/18 foreground anchors and retained 0/18 background points. Existing Adaptive pair median 129.34 ms including decode; cached SAM median 471.04 ms including prompt/render, excluding the previous source decode/embedding. This is a Stage 2 reason to retain the faster existing footwear route, not evidence of equivalent overall mask quality. SAM signed-prompt proposal plus rendering median 249.57 ms, exact repeated signed proposal 177.94 ms; repeated prompt core alone 30.54 ms. No dense masks or blinded human task rates are implied.

The WT005 first guided cold-use observation was 51.28 ms source decode, 359.45 ms triplet load, 27.40 ms model preprocessing, 404.51 ms encode, 151.96 ms prompt and 264.15 ms render; overall 1259.94 ms. These are one process observation, not an OS-reboot cold guarantee.

Sustained native test: 120.08 s and 320/320 refinements reused the embedding. Alternating guided prompt core p50/p95 94.69/102.39 ms; prompt plus full candidate rendering p50/p95 375.52/391.10 ms. Maximum sampled physical footprint 387.74 MiB; final sample 259.86 MiB before release; thermal nominal → fair, no guard fired, no energy measurement. Session state verified source and model references released after completion; OS cache retention was not measured.

Actual native UI: flag-off build did not show the guided control; explicit flags exposed it. An approved blouse was previewed after a positive mark, corrected with a negative mark, and returned to the prior preview with Undo. Apply affected only the review draft until Save; force relaunch reopened it. Native footwear UI required two explicit touches before a proposal and Cancel left zero saved garments. A later saved-item walkthrough used the same Adaptive component and file-backed store, applied a new immutable PNG revision and force-relaunched. The fixture's original SHA-256, canonical identity, manual name/category/green, provenance and measured-color profile all matched before/after. Both scratch fixture namespaces were explicitly cleaned, with no user wardrobe records involved.

## Artifacts and bounded decisions

Logical compiled bytes observed in the scratch bundles: FashionCLIP INT8 **88,319,437**; Marqo FP16 **184,740,123** (184,716,272 source package bytes); Marqo mixed INT8 **121,185,617** (121,156,130 source package bytes); official SAM triplet **79,707,212**. Mixed saves about 34% of FP16 compiled storage but was slower in this native Debug CPU+GPU experiment. See the [compiled manifest](../tools/nextgen-ai/phase2-compiled-manifests.json) for exact per-file and canonical tree hashes; [Phase 1](NEXT_GENERATION_AI_BENCHMARK_PHASE_1.md) carries upstream license/pin evidence for all these artifacts. Mixed INT8 is not an integer-only inference claim and the requested Core ML mode is not operation-level placement.

| Component | Phase 2 decision |
|---|---|
| FashionCLIP v3, automatic Vision, existing measured colors | Retain unchanged. They are the reference, not a release conclusion from these trials. |
| Marqo FP16 | **PROMISING for investigation only:** better raw development ranks and exact-tensor encoder parity, but fails the native numerical gate on the reference set, is slower end to end and has no independent acceptance policy. |
| Marqo mixed INT8 | **PERFORMANCE REGRESSION on this path**, with unresolved native parity; smaller storage and promising exact-tensor parity do not justify promotion. |
| SAM 2.1 Tiny | **PROMISING** for optional manual positive/negative retouch only; keep disabled by default. Existing Adaptive pair is faster on three matched development pairs. No automatic replacement. |
| BiRefNet Lite | Retain the benchmark adapter only; no runtime integration or refreshed performance decision. |

## Independent evaluation and next action

No rights-cleared, independently annotated collection exists for this task. The [intake protocol and tool](../tools/nextgen-ai/evaluation/PROTOCOL.md) specify provisional consented household strata (ordinary hangers, textured backgrounds, footwear pairs, translucent cloth), garment/session/household separation, blinded review and dense masks; proposal targets 40 calibration + 60 holdout pending owner approval and access. Keep the 27 development hashes on a denylist. The [calibration tool and synthetic contracts](../tools/nextgen-ai/marqo/calibrate_marqo_acceptance.py) separate ranking, acceptance, and class-wise abstention; calibration fails closed if suitable adjudicated data or requested precision/coverage is absent. Freeze only after a real approved calibration run, then evaluate once on the sequestered holdout. No thresholds were learned, frozen or promoted here.

BiRefNet is retained. Do not attach it to the automatic import or fallback path. Model footprint uses logical artifact sizes (not iOS installation allocation); memory metrics are process peak RSS and sampled physical footprint. Repetition measures a bounded short thermal trial, not system energy, powered-down-device cold latency, long use or a guarantee for other hardware. iPhone 17 Pro was not physically available. No Photoshop-style detail, translucency fidelity or safe release recommendation is inferred from sample points alone.

## Protected storage, publication and handback

Only the authorized development Lab was temporarily restaged. The exact prior signed clean Adaptive Lab build 3 was restored after the last device test; Original build 8 and QA build 20271211 were neither launched nor replaced. Both research UI fixture namespaces were removed. The three before/after SHA-256 file and directory manifests for existing wardrobes matched: Original 13 files, QA 61, Lab 11, **85/85 total**. The private evidence includes those aggregate hashes, raw measurements, exit statuses and native screenshots; no original photo, weight, app bundle, device ID or existing wardrobe data is included. This research branch publishes source, reproducibility scripts, manifests and this report to the authorized private repository only. No PR, merge or promotion changed main, Product Completion or the Phase 1 research branch.
