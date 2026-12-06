# PFIE integration map

## Repository baseline

WearThis is a native SwiftUI app with a minimum deployment target of iOS 26, a shared `WearThis` scheme, and an existing Swift Testing target. XcodeGen reads `project.yml` and generates the tracked Xcode project. The app uses Apple's frameworks and has no external package, server, sync service, weather entitlement, or separate settings tab.

The audit started from commit `f768ba7` and the existing local UX changes in Azi, Dulap, and Plan. The baseline includes those changes. The implementation uses Xcode 27.2 and targets the existing iPhone 17 Pro simulator on iOS 26.5 for automated validation.

## Canonical data and entry points

| Area | Source | Existing behavior and integration |
|---|---|---|
| Wardrobe identity | `Garment.swift`, `WardrobeStore.swift` | `Garment.id` is the canonical UUID. Categories remain persisted under their existing raw values. Availability and sold state affect eligibility. New optional attributes belong to the same garment. |
| Images | `GarmentImages.swift`, `GarmentImport.swift`, `WardrobeImportView.swift` | Camera and Photos produce an orientation-normalized JPEG and an optional Vision cutout. The garment's `photoID` is generated when the saved photo changes and is its revision token. Existing full images and thumbnails stay in the app sandbox. |
| Outfit identity | `Outfit.swift`, `WearHistory.swift` | An outfit holds canonical garment IDs and an occasion. Its piece set identifies a combination in history. Calendar records are keyed by date. Generation returns editable proposals with the original garment IDs. |
| Persistence | `WearThisData` and `WardrobeStore.commit` | The single authoritative manifest is `Application Support/WearThis/wardrobe.json`, written atomically. Optional attributes and keyed derived data can be decoded from or omitted by older versions. The existing dated wear migration stays in place. |
| Dates | `OfficeCalendar.swift` | `CalendarDay` uses Gregorian local calendar components and a Monday-start week. The local date identifies a scheduled outfit. Season is derived from the target date. The user can set independent conditions for a different destination when generating suggestions. |
| Today | `TodayView.swift`, `OutfitEditor.swift`, `WardrobeStore.today` | The app prefers a confirmed or scheduled outfit. Anchors, multiple locked pieces, swaps, regeneration, and undo are already user-facing. The engine is connected to these actions rather than adding a second editor. |
| Calendar | `PlanView.swift`, `WardrobeStore`, `OfficeReminders.swift` | The current draft review, explicit calendar save, conflict checks, recurring plans, notifications, and exact-day launch remain the write paths. Drafts and scheduling do not count as wear. |
| Confirmed wear | `WardrobeStore.chooseToday`, `undoWear`, `WearHistoryView` | A combination is counted once per date. Wear records already retain the original outfit pieces. Preference events can be committed with the wear change and reversed from the same action. |
| App shell and permissions | `WearThisApp.swift`, `Appearance.swift`, `OfficeReminders.swift`, `project.yml` | The tabs are Azi, Dulap, and Plan. Photos uses the system picker, camera has an existing usage description, and notifications use the existing permission flow. New wardrobe tools belong behind one entry in Dulap. Existing design tokens are reused. |
| Optional Apple AI | `AppleOutfitChoice.swift` | Foundation Models can select from validated candidates on compatible devices. The app already has a local fallback. Optional model or weather work must preserve that independent local path. |

## Baseline verification

`xcodebuild -list` and `xcodebuild -showdestinations` confirmed the shared scheme, app and test targets, and iOS 26.5 simulator. The unsigned Release device build succeeded and occupied 5,572 KiB on disk before PFIE. All 22 baseline tests passed in two suites on the iPhone 17 Pro simulator. The result bundle is `.build/validation/pfie/P0-baseline.xcresult`.
