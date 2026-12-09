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

**Status:** taxonomy candidate physical results not yet measured. This report will only label them passed after reproducing the device actions and capturing receipts.
