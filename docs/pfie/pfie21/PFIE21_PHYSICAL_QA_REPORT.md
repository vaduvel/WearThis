# PFIE 2.1: physical QA

## Scope and artifact

Paired physical iPhone 13 Pro, iOS 27.2.1. Device XCTest build from runtime commit `b18305e09a2139cd01e3df9e4a73cdad57bc6136`. The app and its test host used an isolated development identifier; Original and Beta 14 were not rebuilt, upgraded or uninstalled. The first attempt failed because the three development slots were occupied. With owner approval, only the MobAI runner was temporarily removed to free its slot. After the run the test app was removed and the original MobAI runner was reinstalled. The post-run installed app list matched the pre-run list. All 37 files under Beta's Application Support matched their pre-run SHA-256 hashes, including the saved wardrobe and draft data. The test corpus remained local.

## On-device results

5 tests passed, zero failed or skipped. The four targeted tests covered winter knit redundancy and lock exceptions, cold exposure and footwear, deterministic recommendation, and the red cardigan/white blouse case. The fifth ran all 54 scenarios against all four runtime arms: 30 historical, 17 holdout, seven snapshot-based. It executed 216 recommendation calls; each arm returned 51 complete results and the same three expected refusals. The harness asserts eligibility, no duplicate IDs, exclusions, locks, closet membership, full composition and seasonal/dress-code restrictions. The ranked garment ID sequences for every returned option matched the simulator in 216/216 rows. This is cross-device deterministic parity, not a visual preference result.

| Arm | Median | p95 |
|---|---:|---:|
| A: baseline | 155.78 ms | 220.96 ms |
| B: recipes | 171.32 ms | 245.67 ms |
| C: holistic | 168.17 ms | 246.94 ms |
| D: full | 211.70 ms | 283.99 ms |

The [physical benchmark](PFIE21_PHYSICAL_BENCHMARK.csv) includes per-cohort statistics. Process high-water RSS was 104.5 MB for the whole debug test host, not incremental memory per arm. All 216 thermal observations were nominal. The exhaustive test ran synchronously on the host's main thread for about 32 seconds, causing an iOS extended-launch hang log; this is a harness observation, not an ordinary-app UI trace. The ordinary recommendation entry point dispatches the calculation to a detached worker. Timings are synchronous engine call times, not tap-to-render latency or a sustained thermal stress test.

No Gemini, network-backed recognition or external LLM participates in this recommendation path. Radios were not separately disabled on the device; airplane-mode end-to-end testing and native tap-to-render QA remain open. No default activation; the owner blind comparison remains the independent aesthetic acceptance gate.
