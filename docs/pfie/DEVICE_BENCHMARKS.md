# PFIE v1.1 device and runtime evidence

## Physical iPhone 13 Pro

On 6 December 2026, MobAI installed and verified version `0.1.0`, build `5`, over the existing installation. The signed app was built from commit `910e0ab1e7120b994aa7ab0af896b069dae97fae`. The phone ran iOS 27.2.1 using USB transport. The IPA SHA-256 is `c5a26cb87bd493fcfeb5ce7d3b37bbfab6cd4521a89bfa20f053d7dc323f3fd8`. The iPhone 17 Pro devices visible during the run were simulators.

| Workflow | Direct observation |
|---|---|
| Offline conditions | Verified Airplane Mode on and the Wi-Fi switch off in iOS Settings. Restarted the app in this state. |
| Wardrobe and Today | Six existing garments opened. Today initially showed the existing planned outfit. |
| Generation and editor | Anchored the business shirt from the wardrobe. Regeneration kept the shirt and changed the skirt and shoes. The undo control appeared. |
| Structured feedback | Chose the color reason, observed the selected vote and stored reason, then confirmed undo removed both. |
| Wardrobe optimizer | Opened the known shirt and saw four real qualifying combinations in the offline search. |
| Purchase | Selected a preloaded local phone photo and found four qualifying combinations involving four owned pieces. Discard cleared the preview and kept the wardrobe count at six after relaunch. |
| Packing | The planner covered three of three dates with four pieces. |
| Calendar | Packing review showed two existing dates and one available date. Explicit confirmation added only the available date. Removed the test entry and verified the existing next date remained. |
| Restart and handback | Force-quit and relaunched offline. The wardrobe and Today loaded again. No new WearThis crash reports during the recorded window. Airplane Mode and the connected Wi-Fi state matched their original settings. Left WearThis open on Today and released the MobAI lease. |

The bridge hit the persistent wear button during the first scroll-assisted tap. The undo action removed that test wear. The generation and feedback checks were repeated from stable on-screen controls. Evidence is under `.build/validation/pfie/v1_1/phone13/` in `mobai-evidence.json`, `installed-app.json` and `build.log`. Model inference and sustained performance were outside this device run.

The final accessibility correction expanded the actual tap regions for voting and undo. Signed build `6` from `87aedc69fb944b5511f3837dc3d1c40cbf436033` was installed and launched on the same phone through its paired Xcode network connection after USB disappeared from MobAI. The app inventory confirmed 0.1.0 build 6. The signed IPA checksum is `bc08d54dc52d098f895d515be6dceefd1a5c449f15a930917d9a6cbe0f6979d3`. Build 6 reused the validated engine, storage and navigation from the offline build 5. The final hit-target and large-text checks ran on Simulator. Evidence is in `phone13/build6/`.

The installed build is now `0.1.0 (7)` from app commit `1b3f547f587584afb3623f593197f5ce3731b4e9`. Xcode verified the inventory and foreground launch. The update keeps optional model vectors transient. Its signed IPA SHA-256 is `2436909663e3c4c4480f94e8e7d1d3b79f97ccca057132a261602880249afbc0`. The development signing profile expires on 13 December 2026. Evidence is in `phone13/build7/`.

## Simulator and Mac samples

iPhone 17 Pro Simulator, iOS 26.5, Xcode 27.2, Debug. Each recommendation metric uses 12 samples, packing uses eight and color enrichment uses 20 local fixture photos. The baseline overlapped a host build. The v1.1 column comes from the isolated runtime suite for build 7.

| Operation | Baseline p95 | v1.1 p95 | Physical target |
|---|---:|---:|---:|
| Today with 100 pieces | 105.15 ms | 117.08 ms | ≤ 1 s |
| Today with 500 pieces | 401.77 ms | 139.72 ms | ≤ 2 s |
| Style This Item with 100 pieces | 106.21 ms | 159.20 ms | ≤ 1 s |
| Packing seven days with 100 pieces | 1,179.49 ms | 1,306.30 ms | ≤ 3 s |
| Local color enrichment | 13.59 ms | 7.31 ms | ≤ 1.5 s |

The isolated replay test started with a 353.67 MB process high-water RSS. It measured 359.35 MB after the 100-event sample, 362.28 MB after 1,000 and 375.90 MB after 10,000. Those figures include the simulator host process and allocations shared with the test case. They are high-water observations across the sequence, with a 22.23 MB increase from its starting mark. The 10,000-event archive occupied 1,512,308 bytes. Time in the table compares canonical replay and restoration from a valid prefix.

| Events | Cold | Warm | Archive |
|---:|---:|---:|---:|
| 100 | 2.03 ms | 1.77 ms | Replays in memory |
| 1,000 | 53.91 ms | 19.55 ms | 148,548 bytes |
| 10,000 | 386.73 ms | 172.89 ms | 1,512,308 bytes |

Simulator color measurements used the fallback palette path, yielding 20 estimated palettes. Mac FashionCLIP cold load, preprocessing, warm predictions and package size are separately documented. Neither set of simulator and host measurements substitutes for physical performance acceptance. [Model evidence](MODEL_AND_LICENSES.md).

The generic Release app occupied 8,496 KiB on disk versus the 7,940 KiB baseline, an increase of 556 KiB. No Core ML model or prototypes were bundled. The signed development IPA for the phone was measured separately.

## Reproducible evidence

Use the full test commands, then search the log for `PFIE_BENCH` and `PFIE_TASTE`. The exact local outputs include `P0-baseline.xcresult`, `P2-isolated-replay.xcresult`, `P8-runtime-isolated.xcresult`, `P8-release-candidate.xcresult` and `P8-release-candidate-build.log` under `.build/validation/pfie/v1_1/`. The iPhone 17 Pro latency, peak memory, sustained thermal/energy and device cancellation runs remain open pending the physical device. [Test commands](QA.md), [owner actions](OWNER_ACTIONS_REQUIRED.md).
