# WearThis Editorial 2027 — implementation checkpoint

Base: `624d977c47597376db7bc587f941600f8511e633` (codex/smart-import).
Branch: `chatgpt/editorial-2027`.
Visual target: approved WearThis Editorial 2027 Light/Dark contact sheets and original handoff. This is native SwiftUI presentation work, not a new inference engine.

## Implemented source changes

| Screen | Source implementation |
|---|---|
| 01 Today | Adaptive editorial greeting, current date, condition and occasion chips, wardrobe-photo outfit board, existing actual wear/feedback/regeneration, explicit Ajustează control to reveal lock/swap grid. |
| 02 Wardrobe | Photo-first gallery, two columns (one at accessibility sizes), add action, search, horizontal category chips, existing season/wear filters and recent/alphabetical sort. |
| 03 Garment detail | Photo-first hierarchy, actual title and metadata, availability/season chips, primary outfit action, collapsed edit/photo options, existing data/provenance/history/repair/delete behavior retained. |
| 04 Plan | Editorial header, weekly summary, date selection, compact real outfit thumbnails and status, existing drafts/publish/conflicts/schedule/reminders. |
| 05 My Style | Dedicated fourth native tab with profile based on real observations; sparse/disabled state; existing tools and classification settings. |
| 06 Alternatives | Editorial candidate boards, actual reasons, existing guarded selection and preserved locks. |
| 07 Outfit editor | Two-column editable garment grid; explicit adjustment panel on Today; existing lock, swap, regeneration and undo. |
| 08 Smart Import | Retains the Smart Import implementation from the base branch, including its already implemented editorial controls. Shared adaptive palette and button aliases apply. No classification or import workflow changes in this branch. |
| 09 Fashion DNA | Editorial observed profile summary plus existing 30/90-day controls, personalization toggle, feedback and reset. |
| 10 Optimizer | Photo-first opportunity cards, actual wear history summary, existing pinned/hidden suggestions and anchor/versatility routes. |
| 11 Before You Buy | Editorial heading, empty/photo presentation and primary comparison/add actions; existing temporary preview and assessment logic. |
| 12 Packing | Editorial travel summary, real coverage and item counts, primary generation/review actions; existing packing constraints and explicit calendar review. |

## Design system

One adaptive WearStyle palette with existing names as aliases. Warm Ivory / Burgundy in Light and Warm Espresso / Dusty Rose in Dark. Native system serif (New York) and system sans-serif; no new font binary. Shared WearHeader, WearEyebrow, WearCircleAction, WearChipLabel, WearToolRow, WearButton and WearOutfitBoard. 24pt screen gutters, 12pt wardrobe grid gap, 16pt media radii, 24pt feature radii, 56pt primary buttons and 44pt compact targets. Native tab bar and sheets retained. Added DEBUG-only component previews for Light, Dark and accessibility5.

## Compatibility and scope

- Existing store, recommendation algorithm, classification, flags, model, persistence, photo files, schedule and calendar algorithms are not modified.
- No new dependencies, permissions, paid APIs, assets or network calls.
- No production mock data. Board reads actual garment thumbnails; profile uses StyleObservation.
- The previous Wardrobe shortcut to fashion tools is retained as a secondary route. New style tab uses the existing callbacks for anchor and plan routing.
- Native system serif and native tab chrome intentionally differ from illustrative handoff. Clothing photos are not recolored or replaced by mockup illustrations.
- Some secondary settings and detailed input screens retain native Form/List for accessibility and to reduce regression risk; further screenshot-guided visual refinement is required.
- The base branch omits the bundled model; this UI change does not activate FashionCLIP or fix outstanding Smart Import/PFIE issues.
- Codex may have local unpushed remediation work. Integrate with that work by review, not force-push or overwrite.

## Validation status

SOURCE IMPLEMENTED; BUILD NOT RUN; SIMULATOR SCREENSHOTS NOT CAPTURED; PHYSICAL DEVICE NOT RUN.

The GitHub connector can inspect and edit source but does not have the owner's Xcode/MobAI environment. Automated test changes were authored, not executed. No claim is made that the UI compiles, matches every reference pixel, or passes the existing tests. No CI was triggered or paid infrastructure enabled.

Updated existing FashionFlowTests to use the new style tab and adjustment action; added wardrobe detail edit/photo-action coverage. Added DEBUG-only component previews. Run the entire existing test target, not only new UI tests.

## Required local verification

1. Check out the isolated branch in a separate worktree, preserving Codex's local changes and the user's device data.
2. Build the project with the existing scheme; run all unit and UI tests on the available simulator. Verify Light/Dark and accessibility sizes.
3. Capture actual native screenshots for all 12 target screens. Compare the same states to the handoff, especially Today hero/CTA visibility, photo fit, tab bar, large text, empty states and secondary screens.
4. Verify Today feedback, adjustment/lock/swap, regeneration, wear and undo; Wardrobe search/filter/import/edits; Plan schedule/publish/repair; Style routes and profile reset; Smart Import, purchase and packing.
5. On iPhone, verify data preservation, VoiceOver, performance and native appearance. Do not delete the installed wardrobe.
6. Fix compile or UI test regressions, report actual screenshots and results, then reconcile the branch with the latest Codex work. Do not merge until the review gates pass.

Example (choose an available simulator using Xcode's destination list):

```sh
xcodebuild -project WearThis.xcodeproj -scheme WearThis -showdestinations
xcodebuild -project WearThis.xcodeproj -scheme WearThis -destination 'platform=iOS Simulator,name=iPhone 17 Pro' CODE_SIGNING_ALLOWED=NO test
```
