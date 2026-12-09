# WearThis 1.0 (14) — iPhone 13 Pro validation

**Scope:** Physical Private Beta, iPhone 13 Pro, iOS 27.2.1, 9 December 2026. Runtime source `de5b62b0e2516d23eab7a460f04d54437c0218f9`; signed build source `db89d76340374e258d7b080e316dbcd341df01cf`. Private Beta bundle `ro.wearthis.ios.beta`. Code directory hash `dfc0dad5aa751e041e1f0d8834370c5105158638`. Original on-device Marqo FP16 and Semantic Color model lock verified; experimental prototype bank absent. Enhanced was explicitly unavailable in the test launch. No photo left the phone for an AI API. No billing change.

## In-place update and preservation

- Verified Beta 13 before update. Two separate local copies of the Beta Application Support subtree matched across 37 SHA-256 file digests; wardrobe and import draft JSON decoded. Retained the previously signed Beta 13 separately. This was not a full device or Keychain backup, nor a test of a downgrade.
- Installed only the signed Beta 14 with the same bundle and application identity, in place. Verified build 14 after installation. No uninstall and no other app changed. Immediately after installation and again after isolated QA and a normal app launch, all 37 files matched the original manifest; no new Application Support file appeared.
- Native interaction used separate temporary test wardrobes and authorized garment-only test images. No edits to the real wardrobe, stock Photos library, notifications, or global network settings.

## Measured device results

| Scope | Observation |
| --- | --- |
| Real-photo batch | Loaded 14 authorized reference images from the local QA entry point into the actual native Smart Import UI. 11 ready, 3 requiring review. One-tap add saved only the 11 ready items. |
| Selective review and persistence | Opened **Verifică piesa** on first try. Skip advanced to photo 2. Opened the canonical category picker, confirmed a selection, and saved one. After terminating/relaunching, the fixture file contained 12 saves and the batch reopened with the other 2 pending. Confirming both produced **14 saved, 0 removed, 0 remaining**; the final fixture file contained 14 distinct garment IDs. |
| Time, memory, thermal | 4.969 s for one 14-image load, preparation and analysis. 278,431,944 bytes (265.5 MiB) peak sampled physical process footprint; 33,671,008 bytes before start; nominal thermal state before and after. This is one batch, not per-inference latency, stressed operation, or an accuracy score. |
| 24-photo capacity | A separate fixture run loaded 24 distinct input files (14 guided plus 10 catalog references) and finished with 20 ready and 4 to review, no failed imports reported. No garments were saved in this run. Preparation and analysis took 8.747 s, 273,057,944 bytes (260.4 MiB) peak sampled footprint, and nominal-to-nominal thermal state. One run only; do not compare peaks as a scaling trend. |
| Style Builder | Locked two fixture garments; the generated outfit preserved both and showed the white shirt under the sweater, with skirt and shoes. The visualization advises the user to verify ease of fit; no physical fit inferred. |
| Compare and guided recipes | The four-piece fixture showed an honest no-alternative state. A larger fixture presented regular options; explicit style assistance ran and returned no eligible guided candidate for that scenario, without choosing an outfit or recording wear. No aesthetic improvement established. |
| Wear and journal | Explicit wear, then a separate optional **Cum arăt** entry saved without a photo. Scratch save contained a wear record and journal with four garment IDs each. |
| Care | Drying and ironing held concurrently in the fixture; the garment reopened not ready. **Marchează gata de purtat** restored eligibility and the build-outfit action. |
| Favorite outfits and planning entry | Saved a complete fixture outfit and reopened its copy-safe detail without automatic wear. Opened the date selector for planning; left without saving or creating a notification. |
| Timeless and Signature | Opened the actual collection screen. All Black reported no verified combination in the fixture context. Signature produced an owned three-piece look, opened it, and showed the editor entry. |

## Still open

The local QA entry is not a native Camera shutter or system Photos picker test. Actual notification delivery, Camera/Photos permissions, broad accessibility, interruption under load, full file-picker export/restore, and a radio-disabled end-to-end pass are not established. Before You Buy, Smart Packing, Wardrobe Optimizer and personalization have simulator/host evidence but were not completed end-to-end on this phone in this round. Neither subjective outfit quality nor personal release acceptance is claimed. No destructive restore was attempted on the real wardrobe.

Accessibility note: the physical AX frame reported for the secondary “Verifică mai târziu” action was 18 pt high despite a 44 pt outer layout frame in source. The action was functional when tapped; frame coverage and broader VoiceOver/touch-target acceptance remain open.
