# Physical device validation: Taxonomy 2.0

## Before taxonomy changes: verified regression on Beta 11

- Hardware: iPhone 13 Pro, iOS 27.2.1, WearThis 1.0 Private Beta build 11 from the PFIE experiment. Original was not changed. Physical runs predate any taxonomy candidate and are not candidate acceptance.
- Mixed real-photo lot: same previously saved coat signaled possible duplicate; new gray trousers were ready. Bulk action saved only the trousers. Primary review for remaining item opened **Editează piesa** and exposed **Înapoi la lot** only; no **Verifică mai târziu** or **Confirmă și adaugă**. A controlled three-photo lot reproduced the fallback twice. Causal interpretation for new testing: wrong presented mode, not failed garment recognition.
- App relaunch preserved four saved pieces and byte-identical unresolved draft in the real mixed regression. Existing offline outfit generation, anchored item, alternative comparison without applying, and missing footwear message were reported by the owner on hardware.
- Smart Review fix checkpoint `495e170`: targeted simulator native flow passed; actual first-open review title, Skip/Confirm text, 1→2 skip, partial save, close/reopen, dark resume, final 3 saved and 0 pending. This does not substitute for physical data.

## Candidate gates

Run the candidate with the same eligible photos and starting conditions as the comparator. Use optional isolated QA fixture storage and check no writes to the personal container; never replace the whole wardrobe or import over user records.

1. Preflight bundle signature, model/asset checksums and data backup. Record exact commit/build, hardware and OS.
2. First-open physical mixed lot: one ready/new, one ambiguous, one known duplicate. Save only ready; open unresolved card via primary CTA; verify title and actionable labels even on first opening. Verify meaningful correction, skip/reopen, duplicate avoidance, accurate final counts. Compare snapshots of untouched garments and photos.
3. Native camera and Photos, immediate suggestions, editable localized type and shades, optional fields not blocking, no private/human image transfer. Pick garments from the guided set; report Vinted separately.
4. Testing with no network: locked-item outfit, missing footwear, specialized excluded, verified layering, before-buy/packing smoke, relaunch.
5. Collect model/application sizes, app launch, native batch wall time, process peak footprint, thermal start/end and stability. Report timings measured on the device separately from simulator or Mac. Do not copy fixture wardrobe onto personal storage.

## Beta 12: physical outcomes, 9 December 2026

**Device and version:** iPhone 13 Pro, iOS 27.2.1, private BetaDebug 12. Signed in-place update after a verified local backup; WearThis Original remained installed at its original version. The personal wardrobe JSON was identical byte-for-byte before installation, after installation and after all isolated QA. The phone was returned to ordinary Beta without QA or overlay launch flags. These receipts cover Beta 12's integrated code, not later source-only changes.

- **Actual Smart Review fixed on real images:** 14 hash-matched guided photo inputs in a temporary QA store. The grid showed 11 ready and three requiring review. Kept only the 11 ready in the first save. Primary review opened **Verifică piesa** on first try, with actual **Confirmă și adaugă** and **Verifică mai târziu** actions. Skip advanced 1→2. Confirm saved exactly one and advanced to the next unresolved item. The isolated file contained 12 distinct saved garment records and two pending entries. On relaunch, opening the same lot showed 1 of 2 in review mode again, with both actions still present.
- **Manual ontology editing:** in a second isolated run, opened the blue jacket, browsed its scoped type picker, selected **Geacă de blugi** and confirmed the displayed draft. The local wardrobe stored exactly one `denim_jacket` type as user-confirmed among 11 bulk-saved pieces; the remaining three stayed in that temporary lot.
- **No external inference for either run.** Tested consent and ordinary Enhanced transport behavior are separate. Native Camera shutter flow, full photo permission variants, newly collected independent photos and complete accessory/rare-type recognition acceptance remain separate gates.
- **Measured import processing on hardware, not score accuracy:** same 14 files and same app build, two independent isolated starts. Overlay disabled: **5.082 s**, maximum process physical footprint **287,688,904 bytes**. Overlay enabled: **5.023 s**, maximum **283,936,968 bytes**. Both reported nominal thermal state before and after and the same 11 ready / three review split. These are one measured run per condition; they do not establish a speed or memory improvement. Timing is in-app asset loading, image preparation and batch analysis together. Cold model loading and individual inference were not separated.
- **Build size:** signed local uncompressed Beta 11 was 213,672,845 bytes vs Beta 12 217,902,062 bytes, a **4,229,217-byte** increase (~4.0 MiB); the optional overlay itself is 1,667,420 bytes (~1.59 MiB). This is not a shipping IPA or App Store download comparison.
- **Simulator build on the same core source:** 179 checks passed (172 Swift Testing, six existing XCTest unit cases, one complete Smart Review XCUITest); zero failed or skipped.

**Acceptance:** the first-open/resume workflow and manual canonical persistence are verified on hardware. Recognition overlay promotion is blocked by the measured historical regressions and missing new guided ground truth, not by whether types can be saved. Source changes after this device build require their own physical retest. Existing verified build facts must not be used as evidence for unrelated physical functionality.
