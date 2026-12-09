# Smart Import P0 — WearThis 1.0 private Beta build 2

**Problem (WT-QA-002):** physical release build 1 produced the right Marqo category for a real white shirt in airplane mode, but required a manual category choice and hid its alternatives below a disclosure.

## Product behavior

- The locked **original Marqo FP16** encoder and matching semantic catalog populate the *draft* category, primary color, and category-valid subtype. The editable values are directly under the preview. Users can change them from the ranked options and full taxonomy. The final **Adaugă în dulap** action confirms exactly the displayed draft; no automatic writes.
- Low/no separation and missing fields are called out. The provisional review margin is not a calibrated probability or a release accuracy claim. A batch displays all draft values in its cards; uncertain items have a row-level review action and are excluded from bulk Save until reviewed, while ordinary ready rows do not require individual confirmation. Thermal backpressure, duplicates, cancellation and the 24-item cap continue to apply.
- Camera and Photos share this import route. Before You Buy uses the same canonical-photo provider and editable draft before comparison or Add. Existing garment analysis presents ranked proposals under the preview; edits stay draft-only until explicit Save. Manual or previously confirmed attributes are protected from later analysis or mask edits.
- The active catalog previously had 10 color families although the manual palette had 11. The pinned v2 adds **yellow**, with 110 scope/family records total and all 100 v1 records unchanged; `other` stays unknown. No training, no change to the encoder or its weight SHA. See [color taxonomy](PRIVATE_BETA_COLOR_TAXONOMY.md).
- No change to Vision segmentation, including its known hanger-retention issue (WT-QA-001). Original and QA are not installed over, migrated, or altered.

## Verification gates

Record model/asset checks, simulator unit/batch purchase/migration evidence and iPhone 13 Pro results separately. An app launch and a signed build are not evidence of physical suggestion display, native Photos batch, pigment calibration, or user acceptance. On a device, test one light shirt (category/white), one genuinely yellow item, manual correction plus reanalysis, existing garment explicit Save, Before You Buy, and the 24-photo review/confirmation boundary.
