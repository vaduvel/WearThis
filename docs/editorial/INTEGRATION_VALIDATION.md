# WearThis Editorial 2027 — integration and acceptance

## Scope and reproducibility

This work is isolated on `codex/wearthis-2027-integration`. The original worktrees and the Editorial PR are not used as write targets. No tests should be run against the owner's wardrobe or by updating an existing iPhone installation. Use an isolated simulator or a separately signed QA installation and synthetic or consented fixtures.

| Source | Revision | Relationship |
| --- | --- | --- |
| PFIE v1.1 | `0015a50856079c6ee8f6420f557be4fdee229766` | Ancestor of Smart Import |
| Smart Import | `624d977c47597376db7bc587f941600f8511e633` | Base of Editorial |
| Editorial PR #1 | `5012dba454de04fa51968ac2ff8fa0a7170c8e2a` | Integration starting point |
| PFIE local remediation | `0154a7ff2de9e4c53c0f682495424a534581ecad` | Port of existing local changes, including feedback separation and CI command repair |

Use the shared `WearThis` scheme; it includes both unit and UI test targets. Record the exact source SHA and result bundle for every run. When changing source between runs, do not claim a previous build or test run validates the new commit.

```sh
xcodebuild -project WearThis.xcodeproj -scheme WearThis \
  -configuration Debug -destination 'id=<isolated-simulator-udid>' \
  -parallel-testing-enabled NO -derivedDataPath <scratch>/DerivedData \
  -resultBundlePath <scratch>/WearThis.xcresult CODE_SIGNING_ALLOWED=NO test

xcodebuild -project WearThis.xcodeproj -scheme WearThis \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath <scratch>/Release -resultBundlePath <scratch>/Release.xcresult \
  CODE_SIGNING_ALLOWED=NO build
```

An unsigned Release compile does not prove signing, installation, or physical-device performance. The hosted workflow remains opt-in and was not triggered for this check.

## Evidence and open gates

| Gate | Evidence / remaining work |
| --- | --- |
| Native Debug | Xcode 27.2 `build-for-testing` passed for app revision `81ea3a0` (arm64 simulator). The app installed and launched on the isolated iPhone 17 Pro simulator (iOS 26.5). The earlier purchase photo-picker isolation warning was fixed; the later build only printed the App Intents metadata skip notices. |
| Unit and UI regression | All 97 unit tests passed on `9b05dad`. All 14 UI regression tests passed on `81ea3a0`; application sources are identical through the tested and published revisions. The earlier failed assertion expected a replaced photo to be deleted; the corrected test now verifies archived bytes, independent recovery, invalidated classification evidence, and removal on explicit garment deletion. |
| Native Release | The unsigned Release build for generic iOS succeeded on Xcode 27.2. The Release app passed the clean-bundle check (no FashionCLIP model or Smart Import QA fixtures). Device signing and install are not implied. |
| Editorial visual comparison | All 24 capture routes passed for 12 screens in Light and Dark on the isolated iPhone 17 Pro simulator (iOS 26.5, app/test run `9b05dad`). Each was compared with the approved reference. Follow-up simulator captures verified a generated Plan proposal and three-day Packing coverage, both in Light and Dark. Purchase outcome and visual parity with real garments are still open. |
| Accessibility | Three Light-mode Accessibility XXXL simulator captures reached Today, Wardrobe and Smart Import review. Today’s header pushes the outfit below the initial viewport, and Smart Import needs scrolling to reach the category below the initial review area. These captures do not certify action reachability, VoiceOver, Reduce Motion, contrast, focus or physical haptics. |
| Personal collections | Check existing wardrobes without a collections archive, favorites, rename/delete, UUID-only membership, relaunch, and error handling without replacing incompatible archives. |
| Outfit intents | Check real attribute direction, strict dress/season constraints, locked pieces, undo and an honest no-change state when the closet has no evidence-backed improvement. |
| Photo Studio | Confirm original source retention, old-record and corrupted-derived fallback, replacement/relaunch, Vision failure, same garment identifier, and photo-analysis compatibility. Test real hanger/flat-lay photos on device before approving the migration. |
| Model QA and fallback | Verified the complete pinned local INT8 bundle and compatible prototypes. Staged and verified a separate unsigned Debug QA copy from the compiled integration app. The normal Debug app was verified model-free. Staging is not installation, model activation, model quality, or a license grant. The experimental hybrid ranker is offline-only. |
| Independent household classification | Not measured. Previous public Open Images 114-photo diagnostic overlaps the 20-photo QA sample. Specify a garment/session-level split, freeze tuning on dev, and compare independent held-out precision, coverage, abstention, and correction by photo type. |
| Physical iPhones | Signed Debug from `6bfc10f` installed as a separate WearThis QA app on iPhone 13 Pro (iOS 27.2.1, bundle build `20271207`). Xcode confirmed launch and the process remained running; the original WearThis install was unchanged. This signed QA build has no bundled model, prototypes, or import fixtures. A representative-photo run, on-device model activation, physical performance, and broader device interactions were not validated. |
| Simulator-only performance | On this run, daily recommendation p95 was 241 ms for 100 garments and 714 ms for 500. Seven-day packing (100 garments) was 2,027 ms p95. These are automated fixture timings, not human interaction times or physical-device results. |
| Human UX timings | Not measured. Record task timings for first outfit, swap, import confirmation, search, and Plan separately from automated XCTest elapsed time. |

Do not merge to `main` or describe the app as production-ready on the basis of these partial checks.


### Visual findings

- The two palettes and serif hierarchy carried over. The system floating tab bar and several button placements still differ from the reference.
- The Today and Alternatives fixtures lack garment photos. On Today, the primary wear action stays visible, but secondary actions sit lower than on the design board. Recheck hierarchy with real garment photos and realistic outfit data.
- Plan and Style Journal were captured with empty/sparse evidence. Before You Buy and Smart Packing were captured at entry, while the reference shows result states. Smart Import captured the review state while the reference shows photo entry. These are state-coverage gaps, not evidence that the underlying visuals match or fail.
- Do not promote the draft based on screenshot count. A representative real-photo pass, VoiceOver and broader Dynamic Type coverage, and broader signed physical-device flow validation remain open.
