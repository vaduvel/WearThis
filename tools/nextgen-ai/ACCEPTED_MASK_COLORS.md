# Accepted-mask color review

Use the existing alpha-aware `AdaptivePhotoStudio.Candidate.palette` once per accepted image; the module does not reopen the derived or original image, rerun segmentation, change the standard import policy, or calibrate on the 27-photo development set.

1. Complete deliberate cutout Apply in the host (or complete staging for an unsaved draft). Only then mint a review UUID and call `AcceptedMaskColors.evaluate` with that exact candidate's measured palette and the post-commit garment. Pass the original photo ID/revision for attribution.
2. Keep the token scoped to the current accepted derivative. Undo, replacing the source, dismissing, or any mask change invalidates the token. Never swap in a later palette for an earlier token.
3. Show independent primary/accent changes. Both controls start unchecked. A separate confirm calls `applying`. No selected change, stale gesture/photo/field state, or an accidental duplicate with an existing accent yields no write. Primary and accent decisions can be approved together atomically, each explicitly selected.
4. Save only the returned field-level change. Retain the protected manually confirmed and legacy values; regular standalone edit still lets the owner choose value intentionally. A persisted `userConfirmed` value records its measured prior `colorAnalysis` proposal. Never convert whole-item model suggestions into accepted changes.
5. Empty/other foreground abstains. The shipped separated rule is unchanged. For explicit footwear pairs, changed accents are review-withheld because shadows/edges can look like new accents. No accent proposal is not evidence that a stored accent is absent. A gray result on known denim without other sufficient rule evidence abstains instead of inventing blue; a navy result remains navy, not converted to improve scores.

Six XCTest cases type-check against the real iOS 26 target and cover accept/reject, independent selections, stale tokens/Undo and revision identity, protected legacy/manual entries, transparent and low-alpha derived PNG, and development-risk decisions. This is not a report of test execution; the integration owner runs the suites.

## Supplemental archive audit (not fresh iPhone evidence)

On macOS, the production palette extractor and separated decision logic were run on full-frame blends of the existing seven Phase 1 device mask PNGs and approved original bytes. This is not a new inference, native UI acceptance result, or exactly the crop-based UI route; use as a small exploratory diagnostic. WT005 stayed white; WT016 stayed neutral gray and review abstained; WT018 returned navy rather than exact blue; WT019 yielded blue. WT021–023 primary results brown/white/black were unchanged from the assisted pair investigation; measured extra beige/gray/gray were withheld rather than reported as confirmed accents. Do not treat withheld values as correct predictions, dense masks, or independent validation.
