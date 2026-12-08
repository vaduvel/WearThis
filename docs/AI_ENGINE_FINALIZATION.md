# WearThis AI Engine Finalization

Accepted baseline: [Phase 2 at 9888971](NEXT_GENERATION_AI_BENCHMARK_PHASE_2.md). This is an isolated research branch. No new model, threshold relaxation, mixed-INT8 optimization, default model promotion, Product Completion changes or main changes. The accepted Phase 2 stress trials were not repeated.

## Marqo FP16

The original 56 frozen references and strict per-input cosine >0.999 requirement remain. The experimental preprocessing path pins libjpeg-turbo for numerical JPEG RGB decoding and uses exact separable fixed-point resizing through a bounded native scratch component. System ImageIO stays in the unchanged product pipeline. Opaque prepared Display P3 JPEGs retain numerical colorants; no attribution of ICC-derived measured garment colors is made to Marqo. See the [reproducible C build](../tools/nextgen-ai/marqo/native/build-native-marqo.sh) and the [pinned model and reference manifest](../tools/nextgen-ai/marqo/marqo-phase2-manifest.json). No archive, checkpoint, reference tensor or photo is committed.

On the physical iPhone 13 Pro, CPU+GPU request, **56/56** frozen tensors were bit-identical and **56/56** native embeddings passed the unchanged gate; minimum **0.9999964237**. The former `mx50` failure is resolved on this pinned set. The tagged prepared Display P3 check also passed. No operation-level accelerator placement is inferred.

| Model | Complete warm p50/p95 | Raw category / subtype | Accepted category / subtype |
|---|---:|---|---|
| FashionCLIP v3, unchanged reference | 169.67 / 223.83 ms | 25/27 and 19/22 | 22/27 and 16/22; 5 and 6 abstain |
| Optimized Marqo FP16 | **170.17 / 213.68 ms** | 27/27 and 22/22 | 0/27 and 0/22: fail closed without calibration |

The 27 checked originals and app-prepared JPEG workflow are development-only, signed Debug tests. Each row uses the same Vision/palette preparation, category-scoped ontology, and separated color measurement. Both arms reproduced 15/20 correct primary and 17/22 exact secondary sets. Warm metrics omit one first photo; Marqo preprocessing was **7.58/10.88 ms** (previously 528 ms median), encoder 36.18/41.34 ms. Whole-path peak RSS was 457,244,672 B for Marqo and 279,445,504 B for v3; this is not isolated model memory. The <400 ms goal is met on this device workload. Numerical parity and comparable latency do not justify substituting Marqo for the incumbent without independent calibrated quality.

## Optional Studio and Color Intelligence

The optional guided route retains lazy model loading, one source embedding, explicit Apply, and bounded cancellation/release. User-facing controls are neutral and footwear pair actions remain scoped to shoes. A movement-aware tap region rejects active/inertial scrolling while preserving photo touch and accessibility actions. Apple Vision remains the automatic default.

An explicitly accepted mask produces alpha-aware foreground measurements and reruns the existing separated palette. Proposed primary and secondary changes are independent and both confirmation toggles start off. Manual/user-confirmed/legacy fields are not replaced; stale proposals cannot overwrite another revision; dark or gray denim is not falsely reclassified as blue. Novel accents from a confirmed footwear pair are withheld; this is a conservative safety decision, not a claim that the mask or latent raw colors are always correct. Declining a color proposal does not revert the accepted image revision or alter the original.

Fresh physical accepted-foreground probe on five pinned originals, with unchanged source SHA and model/embedding references released at end:

| Fixture | Raw mask primary / accents | Reviewed result with no manually locked field |
|---|---|---|
| WT016 denim | gray / none | withheld for ambiguous denim, not corrected to blue |
| WT018 denim | navy / none | navy proposed, **not an exact blue match** |
| WT021 paired footwear | brown / beige | brown proposed; beige withheld |
| WT022 paired footwear | white / gray | white proposed; gray withheld |
| WT023 paired footwear | black / gray | black proposed; gray withheld |

These are sparse development checks, not held-out color accuracy. A withheld pair accent is not proof of correct latent palette or material. No manually confirmed fields were edited by the probe.

Actual native Studio walk-through: a blouse had no footwear control. One guided mark generated a preview; Apply opened the separate color review, which showed measured gray/white without enabling a change to manually confirmed green. Keeping colors, saving and relaunching left one green garment. Refining that existing test item, applying a new cutout and keeping colors again preserved the original-file SHA, manual green and a saved derivative. On WT021 a swipe starting on the marked photograph scrolled the viewport without creating a pair; the second deliberate touch generated a proposal. Undo removed it and returned to one mark, which stayed pixel-identical (680 marker pixels) on a follow-up swipe attempt at the scroll limit. Cancel returned to zero saved footwear. Native cancellation/relaunch and protection passed on these fixtures; an allowed-color toggle was exercised in unit policy tests, not tapped on the phone.

## Thermal-aware import

The default import queue checks ProcessInfo before starting each photo or repeat assessment. Under serious/critical state it waits asynchronously (up to fifteen two-second waits) and checks cancellation and operation identity. Queued and completed photos remain intact; timeout offers explicit resume. This is backpressure, not a dropped-photo or background temperature bypass. An in-flight synchronous decode/inference cannot be preempted by a thermal notification. Deterministic injected state/clock tests cover cooldown between items, timeout/resume without reprocessing successes and interruption of a stale wait. No device was deliberately heated to retest the accepted stress work.

## Independent comparison and handoff

The [40 calibration + 60 holdout protocol](../tools/nextgen-ai/evaluation/finalization/PROTOCOL.md) and its intake/run validators are staged, not populated. Real rights-cleared photos, independent labels/adjudication and representative dense masks are still missing. The 27 development hashes are excluded from both sets; the 56 references are only numerical parity fixtures. Equivalent calibrated acceptance cannot be claimed. Keep FashionCLIP v3, Apple Vision and the current measured-color policy. Reconsider Marqo only against a frozen, legally usable independent evaluation, not this development replay.

Final unflagged simulator unit suite: **127 passed, zero failed/skipped**, including the three deterministic thermal tests and six accepted-color tests. The nine independent protocol contract tests passed on synthetic metadata only. The staged physical probe used no user wardrobe records. Both isolated UI fixture namespaces were removed and the prior signed clean Lab restored. Before/after SHA-256 manifests and directory lists matched **all 85 protected files**: 13 Original, 61 QA, 11 Lab. Original and QA were neither launched nor replaced. Private screenshot and raw-metric evidence are available separately to the owner; no screenshot, photo, tensor, model, signed bundle or wardrobe file was pushed. Phase 2, Product Completion and main remain untouched.
