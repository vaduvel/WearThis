# WearThis 1.0 Private Beta — release checkpoint

**Status: signed development candidate, not PRIVATE_BETA_ACCEPTED and not RELEASE_READY.** No distribution or overwrite was performed. The physical installation attempt was rejected before launch. The research cycle is closed.

## Source and package

- Private branch: `codex/wearthis-1-0-private-beta`; base `d3b146e292e722f6b44885e5180b82ebef184e56`. [Consolidation evidence](BETA_CONSOLIDATION_CHECKPOINT.md).
- Signed device build app source: `f6c252b1316eee51f306d114acc80b1a130ae6b2`, scheme **WearThis Private Beta**, configuration **Beta**, version/build **1.0 / 1**, bundle **ro.wearthis.ios.beta**. `c565950ad3ea2605110b81e5192f678157ae915a` supplies the hosted test module search paths without changing the app source or the Beta release target.
- **201,423,309 bytes** app files, including **184,740,123 bytes** of compiled Marqo original FP16. Development signing and all 11 pinned resource hashes verified before the install attempt. Personal Team profile: one registered device, seven-day lifetime. This is not a distributable TestFlight build.
- [Build and resource instructions](BETA_MODEL_PACKAGING.md) · [independent QA handoff](BETA_NATIVE_QA_HANDOFF.md) · [feature registry](MASTER_FEATURE_REGISTRY.md) · [validation matrix](VALIDATION_COVERAGE_MATRIX.md) · [flag matrix](FEATURE_FLAG_MATRIX.md).

The development IPA is retained locally, SHA-256 `edba5d099b7b4505ab9970f48496e51d6d614dc035d98f00c9712dace479a332`. It is bound to the existing Personal Team provisioning profile, which expires **15 December 2026 at 19:49 UTC**. The identical app inside it was rejected on the provisioned phone because of the free-app cap; do not treat the archive as installable on an unregistered device. Do not copy it to a user's phone without an appropriate signing profile.

## Changes included

- Separate Beta bundle and data directory. No change to Main or protected installed product configurations. Existing Today, Wardrobe, PFIE, Personal Intelligence, Before You Buy, Optimizer, Packing, Style This Item, Calendar and Wear History source is retained; Native Beta acceptance is tracked separately for all modules.
- Offline Marqo vision and model-specific color catalog. Bounded reusable decoder; checked artifact, lazy actor/session, thermal and cancellation guards, released on idle and app pressure. Marqo candidates are only explicit user-selected alternatives: no automatic semantic acceptance and no storage of image embeddings. Vision-derived color is separate. Manual import fallback remains available.
- Capture guidance and nonblocking signals for unreadable source, tiny images and near-uniform very dark/bright preview. No implemented blur/framing detector or quality certification. Preserved Photos, camera, batch handling and manual review.
- Named yellow in the taxonomy, picker and measured palette without changing existing raw color values. Semantic yellow is not in the active v1 catalog; the separate v2 candidate is not bundled or calibrated. Do not copy Beta data with yellow to an older binary.
- The Apple Vision Adaptive Studio selection/pair routes and original preservation are retained in Beta; the readiness-dependent iterative zone buttons and SAM research are not enabled. Existing source and protection paths remain. No automatic claim that hangers, clips and jewelry are removed correctly.

## Automated verification

- Hosted BetaDebug on a dedicated iPhone 13 simulator, iOS 26.5, at `c565950ad3ea2605110b81e5192f678157ae915a`: Swift Testing **129 passed**; XCTest policy suite **6 passed**. The hosted check loaded the actual locked Core ML model and ran the app's prepared JPEG path and unload/reload with synthetic input. This proves execution in the Beta simulator bundle, not processing on A15 or operations with the network disabled.
- Follow-up on `63add4ed9e8b4fcf392123ffdc80bc406a62d072`: actual Marqo end-to-end through the hosted simulator's shared batch preparation/analysis/store path, **24 successful observations** after a corrupt-photo retry, over-cap input ignored, duplicate held until explicit choice, category/Yellow corrected manually, **24 exact source JPEGs** recovered under separate photo IDs from a newly opened isolated store. No raw Marqo embeddings persisted. Test elapsed **8.814 s** on the simulator, including setup/inference/save/assertions, not physical throughput or a camera/Photos permission test.
- Initial UI suite: **16/17** runnable scenarios passed; the feedback height assertion exposed a fractional layout frame (43.99999999999994 pt versus 44). The opt-in capture classes were excluded from that pass (28 skipped). The same feedback test **passed** without changing its assertions after increasing the tap target to 46 pt. Do not describe this as a full 17-scenario rerun on the later revision.
- Simulator visual check: **14 Light and 6 Dark routes passed** on the revision with the accessibility fix; screenshots cover the main screen routes and generated Plan/Packing examples. These are native simulator captures using only QA fixtures. Before You Buy is an entry-state capture, not a performed purchase comparison. The capture checks do not replace VoiceOver, Reduce Motion, or inspection on an actual device.
- Synthetic data and earlier research references remain separate. Existing historical mask, fixture persistence and 56/56 reference evidence informed implementation but do not validate device behavior for this build.

## Physical validation and distribution blocker

The connected iPhone 13 Pro refused a **fourth free-profile app**. iOS listed Original, QA and Lab as the three occupied slots. All pre-existing IDs and installed versions matched before/after; none was launched, updated, deleted or offloaded as part of this attempt. No content-level verification is claimed for this session; the Beta never acquired a container on that device. Previous 85-file hash verification belongs to an earlier Lab experiment, not this Beta. The phone did not run the signed Beta or supply Beta timing, screenshots, offline operation or migration evidence.

To continue without touching those installs, use **a compatible second iPhone** (preferably standard iPhone 13 on iOS 26+), or an **existing eligible Apple Developer Program team** authorized for private distribution. Do not buy, enroll, alter app permissions or invite a tester without owner direction. First validate the actual signed Beta on hardware; only then provide the first user's installation/update instructions through the selected method.

## Independent benchmark and remaining acceptance

No independent guided corpus was found. The 14 photos on hangers and Vinted are regression-only, not a held-out test. Request/collect approximately **160 distinct consented home garments** using the existing plan (40 calibration, 120 blind holdout, 48 reference masks); holdout labels reviewed independently and never used to choose policy. No AI accuracy, calibrated automatic acceptance, human outfit quality, production performance or minimum-device compatibility is claimed. Native UI, camera/Photos, full 1/10/20/24 batch, offline, memory/thermal, persistence, migration, supported downgrade boundaries and all core cross-module scenarios remain physical release gates.
