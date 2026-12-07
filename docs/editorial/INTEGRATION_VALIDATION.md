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
| Native Debug baseline | Xcode 27.2 `build-for-testing` succeeded on the iPhone 17 Pro simulator target (iOS 26.5) for `0154a7f`, including test target compilation. The purchase photo-picker isolation warning from that build was fixed after this baseline and needs revalidation. |
| Unit, regression, UI | Use the actual `.xcresult` or XCTest summary at the verified SHA. Do not equate test target compilation with a passing run. |
| Editorial visual comparison | Original spec and 24 reference PNGs recovered. Compare native frames against these references in both modes. Keep fixture-only, real-photo, and physical-device evidence distinct. |
| Accessibility | Verify Dynamic Type, VoiceOver navigation, action reachability, Reduce Motion, contrast and focus. A simulator can verify layout but not physical haptic feedback. |
| Personal collections | Check existing wardrobes without a collections archive, favorites, rename/delete, UUID-only membership, relaunch, and error handling without replacing incompatible archives. |
| Outfit intents | Check real attribute direction, strict dress/season constraints, locked pieces, undo and an honest no-change state when the closet has no evidence-backed improvement. |
| Photo Studio | Confirm original source retention, old-record and corrupted-derived fallback, replacement/relaunch, Vision failure, same garment identifier, and photo-analysis compatibility. Test real hanger/flat-lay photos on device before approving the migration. |
| Model QA and fallback | A pinned local INT8 model and prototypes exist outside Git, but a normal Release is not model-enabled. Model verification and QA staging are not a license grant, release packaging, or deployment evidence. Keep unvalidated prediction paths disabled. |
| Independent household classification | Not measured. Previous public Open Images 114-photo diagnostic overlaps the 20-photo QA sample. Specify a garment/session-level split, freeze tuning on dev, and compare independent held-out precision, coverage, abstention, and correction by photo type. |
| Physical iPhones | The 13 Pro was visible as paired; no physical 17 Pro was visible for this integration pass. Prior 13 Pro one-photo timing was from a different build, not current validation. A separately signed QA install needs explicit authorization if it would replace an existing app or alter its data. |
| Human UX timings | Not measured. Record task timings for first outfit, swap, import confirmation, search, and Plan separately from automated XCTest elapsed time. |

Do not merge to `main` or describe the app as production-ready on the basis of these partial checks.
