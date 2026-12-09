# PFIE 2.1: physical QA status

The signed Debug test build compiled for the paired physical iPhone 13 Pro. Installation of its isolated test bundle was rejected by iOS: all three free developer app slots are in use (Original, Beta 14, and the MobAI control runner). The isolated identifier did not become installed. No app was removed, no protected data was overwritten, and the installed Beta 14 was not replaced. All 36 files in the scoped live wardrobe directory matched their pre-attempt SHA-256 hashes, and the installed app list was unchanged.

The simulator test result has 228 logical tests passed, zero failed or skipped; 230 executions include parameter variations. That is not physical validation. The 54-scenario, 216-row simulator replay covered the same 30 historical cases, 17 independent holdout cases and 7 real-wardrobe cases across four arms. It yielded 51 feasible outfits and 3 matched refusals in every arm with zero hard constraint violations in the tested rows.

Physical median, p95, memory, temperature, airplane-mode execution, repetition and post-test data integrity are **not measured** for PFIE 2.1. Simulator test host process high-water RSS (359,956,480 bytes) is not per-arm attributable or transferable to iPhone. The historical simulator median/p95 was 207.80/258.52 ms for A and 274.12/339.35 ms for D, with the full per-scenario table linked in this directory.

An isolated device test needs a free developer slot. Do not remove any installed app without direction; do not activate PFIE 2.1 by default before physical and blinded-human acceptance.
