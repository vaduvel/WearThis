# SAM 2.1 Tiny: Phase 2 refinement isolation and evidence contract

This code does not install models, open a wardrobe store, or change Release import defaults. Load the Phase 1 checksum-verified Apple triplet only after a user asks for guided SAM in the research build. The host owns consent, the original-file identity, and the explicit Apply/Cancel UI. Persist a cutout only through the existing Adaptive derivative-apply path. Model output carries no editable garment fields and never changes the original source or a manually confirmed attribute.

## Sessions

`SAMRefinementSession.prepare` takes an upright *original* CGImage, not a crop. It makes no Core ML call. The private serial engine loads lazily and encodes once per source generation, which is invalidated on replacement/dismissal. Send the entire current point list, positive first for comparison to Apple's iterative API. Multiple includes mean explicit region selection, never an inferred footwear pair. All UI mark locations are original-frame normalized top-left; ignore the aspect-fit letterbox. The established Adaptive Apple iterative route performs its own y-flip internally. Preview-sized sampled logits are bilinear-resized before a zero threshold. SAM is binary here, not a translucency/edge-alpha model.

A bounded history of eight successful candidates stores only 256 × 256 Swift logits and user marks, not Core ML tensors. The host controls whether to display/reset the points for the returned Undo value. `cancel()` invalidates the displayed result immediately; synchronous native work already underway cannot be force-interrupted but cannot publish or start a later model stage once canceled. New requests supersede queued requests. Call `await release()` when leaving the research surface (and after an app-lifecycle memory/thermal stop) to drop session ownership of the source, embedding, history and models. Core ML may retain process/system caches; resource release is not a promise of zero process RSS.

## Measurement

- The matched device test pairs identical original input (oriented at 1536-side cap), point signs/order and scoring locations for initial/signed/repeated stages. Same exact two positive points drive the separate three-case footwear comparison. These do not combine with the signed points table.
- The Apple iterative result is unavailable if OS assets are not ready. An attempt duration or failure is not latency for a usable correction.
- SAM stage timings split model load, source decode, preprocess, encode, prompt and actual Adaptive cutout renderer. This is not a direct latency comparison to Apple E2E unless the timing boundaries are explicitly aligned. Report usability and same-embedding latency separately, plus whether Apple re-decodes on each existing route.
- The bounded sustained probe on the physical test target requests CPU+GPU, alternates two prompt arities on one already-embedded sealed development photo, renders previews, checks thermal and process physical footprint before each iteration, and stops after 120 seconds or on serious/critical thermal or 650 MiB cap. This is a bounded session workload and does not measure battery power. It is not production resource-service policy.
- Report only independently selected non-prompt anchors in quality figures. Existing development IDs are not independent holdout; no claims about dense masks, translucent edge quality, or garment palette correctness.

## Verification so far

Swift 6 strict typechecked on the macOS and arm64 iPhoneOS SDKs. The real iMac synthetic smoke passed lazy load, one fresh encode per source, signed inputs, two-object selection with non-square geometry, exact prior-adapter logits, Undo exactness, invalid-input recovery, cancellation before work, cancellation after a request entered pending state without canceling the Swift task itself, retry parity, source reset, unload status and missing-model fallback. It also checked the supplied source CGImage bytes remained unchanged. This host evidence says nothing about native phone latency, allocator caches, or on-device UI persistence.
