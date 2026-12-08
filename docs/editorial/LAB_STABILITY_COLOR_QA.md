# WearThis Lab stability and Color Intelligence

This checkpoint covers selection stability, a Lab-only color policy, and development diagnostics for masks, classification, and outfits. It starts at Lab v3 commit 5046372fa96adee93b1d9b40ca0c5e0f5aba4390. [PR #6](https://github.com/vaduvel/WearThis/pull/6)

## Selection stability

The earlier XCTest captures show two native pop-up interactions where a tap was synthesized and the expected value failed to reach the underlying selection. Smart Import still showed the category pop-up and its initial value when the test queried the subtype frame. The Today test timed out waiting for the selected occasion after tapping the pop-up option. The Smart Import test's early frame lookup also obscured the failed category selection. The captured sequence implicates the selection handoff and exposes a separate test synchronization gap.

A clean replay of the unmodified commit passed all six repetitions on the iPhone 17 Pro simulator with iOS 26.5. The failures were intermittent in the available evidence. The revised Smart Import fields use the existing accessible selection list for category and subtype at every text size. Today opens the same selection component in a sheet for occasions. The tests verify that the list opened, the option was hittable, the list closed, and the selected value appeared. The Today test also waits for an outfit and reopens its editor.

The revised focused run passed 36 unique tests and all 108 runs over three repetitions, including both UI flows and the color regression cases.

The full standard suite ran on the same isolated simulator using source commit 59dd822741481ac07896cf8f20b4f91646f2e2e6. It passed 129 tests, including 17 UI regressions, with zero failures. The 28 opt-in editorial screenshot tests were skipped by the standard configuration. Four of those routes ran separately in the visual pass below.

The opt-in editorial screenshot run passed all four Today and Smart Import captures in Light and Dark. On Today, the reference includes illustrated garments and the simulator fixture renders its photo-less wardrobe. The Smart Import captures open the photo review while the reference shows photo entry. The captures verify rendering and navigation in the sampled states.

## Color Intelligence

The new policy estimates the primary from weighted OKLab evidence when a confidently gray-majority foreground may contain a muted hue, a dark neutral, or a bright neutral. Agreement across the palette lets an extended shadow or a minority highlight contribute in proportion to its area. Weak warm casts, mixed palettes and estimated foregrounds retain the baseline primary. A missing palette yields no suggestion. The accent extractor keeps the baseline swatch classification and 12% coverage threshold. It removes an accent when the candidate identifies it as the primary.

Activate the policy in the distinct Debug WearThis Lab app with `-wearthis-lab-color-separated`. It uses the Lab wardrobe namespace `v3-color-separated-pair-baseline` when paired previews are off. The separated policy takes priority if both color flags are supplied. Standard QA and Release use the baseline. Lab defaults to baseline colors, and the original color-candidate and paired-preview flags continue to select their existing stores.

### Sealed 27-photo development comparison

The labels were sealed before the model runs. The replay verifies the label seal, all 27 image hashes, the captured hashes and identical raw swatches across the two previous color policies. It replays the app's Swift color policy on those swatches and checks that every previous primary and secondary prediction matches its capture. Seven primary labels and five secondary sets were ambiguous and excluded from their respective accuracy counts. Secondary counts include labeled empty sets.

| Palettes | Policy | Primary correct | Primary wrong | No primary | True gray correct | False gray | Exact secondary sets | Secondary TP / FP / FN |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| iPhone 13 Pro capture | Baseline | 6/20 | 11 | 3 | 4/4 | 11 | 16/22 | 1 / 5 / 1 |
| iPhone 13 Pro capture | Earlier candidate | 12/20 | 5 | 3 | 3/4 | 2 | 9/22 | 1 / 17 / 1 |
| iPhone 13 Pro capture | Separated primary | 15/20 | 2 | 3 | 4/4 | 2 | 17/22 | 1 / 4 / 1 |
| Mac capture | Baseline | 6/20 | 11 | 3 | 4/4 | 11 | 17/22 | 1 / 4 / 1 |
| Mac capture | Earlier candidate | 12/20 | 5 | 3 | 3/4 | 2 | 9/22 | 1 / 15 / 1 |
| Mac capture | Separated primary | 13/20 | 4 | 3 | 4/4 | 4 | 18/22 | 1 / 3 / 1 |

A fresh native Mac run through image preparation, inference and Smart Import drafts reproduced the baseline 6/20 and 17/22 and the separated 13/20 and 18/22. All 27 category and subtype outcomes agreed across the two runs, and the 24 mask PNGs were byte-identical.

A baseline accent threshold sweep at 10%, 12%, and 15% tied at 16/22 exact sets on the phone palettes. At 18% and 20% the phone result rose to 17/22. On the Mac palettes, 20% dropped a true accent and reduced the exact result from 17/22 to 16/22. The candidate kept 12%. The corpus contains two known positive accent labels, so the exact-set metric mostly measures restraint. Dark accents and garment shadows can still be indistinguishable from these swatches. Background-heavy masks can also make a garment's muted hue a minority of the measured area.

Run the paired replay with local capture and corpus paths.

~~~sh
python3 tools/pfie-model/replay_color_policies.py \
  "$CORPUS" "$IPHONE_A_B_CAPTURE_JSON" "$MAC_A_B_CAPTURE_JSON"
~~~

The iPhone figures use saved device palettes. The new policy needs a fresh iPhone run and new independently labeled garments before promotion.

## Photo Studio

Apple Vision produced 24 single-instance outputs on the same 27 photographs in the earlier device run. The three additional outputs were two-instance previews and required a choice in review. Those three remain outside color estimation. [Vision instance masks](https://developer.apple.com/documentation/vision/vninstancemaskobservation)

The local Mac diagnostic compared the full-frame Vision mask against OpenCV GrabCut 4.14 in two modes. One seeded the cut with Vision and eroded or dilated the positive region by 3.5% of the smaller image dimension to define hard foreground and background. The other initialized it from a rectangle inset 6% from each edge. Both ran three iterations at up to 512 pixels on 24 single-instance images. A visual inspection of difficult backgrounds and clean controls found four bedding-heavy denim scenes with visible retained background. Vision-seeded GrabCut mainly adjusted the boundaries and retained contamination accepted inside the Vision mask. Rectangle-seeded GrabCut cleaned one of the four more substantially, retained visible background in the other three, and removed parts of boots and sweater collars in controls. [OpenCV GrabCut tutorial](https://docs.opencv.org/4.14.0/d8/d83/tutorial_py_grabcut.html)

The product uses its existing Vision and review flows. Each local run used the original source bytes. The cutout experiment needs independent mask annotations or blinded ratings of retained background and lost garment area. Mask counts describe availability.

## Classification

The native Mac diagnostic used the pinned 512-dimensional INT8 encoder with verified v2 and v3 prototypes, one embedding per normalized original. An alternate diagnostic input reused a single-instance Vision cutout and the same encoder. Category precision and subtype availability use their own denominators.

- The category gate accepted 22/27 correctly. Of the five abstentions, two original top labels were wrong. An offline margin of 0.028 instead of 0.030 accepted two additional correct categories on this set. One of those rankings disagreed with the alternate cutout. An offline policy requiring agreement between the original and a decisive cutout recovered one category for 23/27, with four abstentions and zero incorrect suggestions. For an original abstention, it requires the same top label, cosine scores of at least 0.16 on both views, and margins of at least 0.025 on the original and 0.030 on the cutout.
- Across 22 subtype-labeled photographs, v3 had 16 matched suggestions and six abstentions end to end. Three abstentions came from the category gate. Across the 19 with a correctly accepted category, v3 matched 16 and abstained on three. Two of those three original subtype leaders were wrong. Lowering the subtype margin to 0.020 recovered none.
- Ranking subtype prototypes across all categories, scored independently on the 22 labeled inputs, yielded 18 matches and four abstentions on this Mac run. This diagnostic can produce a label even when the category gate abstains. The app's import path conditions the subtype on a valid category.
- Standard QA retains the verified v2 baseline. A held-out group with additional garment types and capture conditions is needed before adopting a lower category threshold or an additional inference view.

## Outfit Intelligence

The earlier device diagnostic ran each of the 20 season and occasion contexts independently with the strict season filter, no saved choices, and 22 imported pieces. All contexts produced complete outfits. Seven combinations used 11 pieces. Four imported garments were footwear, three with a cold-season boots subtype and one without a subtype. The latter was the only eligible footwear in spring and summer under the fixture's season metadata and appeared in 16 of 20 outfits. Two pairs never appeared.

The Mac diagnostic rebuilt drafts from the same sealed photographs using the verified encoder and the two prototype sets. It passed the confirmed drafts and prepared palettes to the app's recommendation engine. Four reference images show ankle boots. In the v3 run, all four footwear subtypes were recognized as ankle boots and acquired autumn and winter tags. The strict search therefore exhausted its footwear pool in spring and summer.

| Mac replay policy | Complete | Distinct outfits | Pieces used | Most-used footwear | Outfits with an out-of-season tag |
| --- | ---: | ---: | ---: | ---: | ---: |
| v2, strict season | 20/20 | 6 | 11/22 | 16 | 0 |
| v3, strict season | 10/20 | 3 | 7/22 | 10 | 0 |
| v3, strict season with exact-outfit exclusions | 10/20 | 10 | 14/22 | 8 | 0 |
| v3, relaxed season | 20/20 | 4 | 9/22 | 18 | 10 |

Exact exclusions exercised the engine's existing request option in sequential scenario order. They diversified the available cold-season outfits. The cross-season loss of coverage came from the footwear constraints, and relaxing the season filter admitted tagged mismatches. Human judgments on dress code, compatibility, comfort and style suitability are still needed.

## Release and device handoff

The isolated Lab iOS Debug build compiled and staged using the checked-in QA lock and the existing v3 prototype digest. The standard unsigned iOS Release build compiled with the standard bundle identity. Inspection confirmed that the release package contains neither the INT8 artifact nor the separated-color launch flag. All private photos, original device captures, mask previews, model weights and run logs are local.

For Dot's next iPhone run, compile the exact branch revision using the verified Lab staging procedure. [Lab build and staging procedure](LAB_V3_REAL_PHOTO_QA.md#native-execution-dot-only)

Compare default Lab and `-wearthis-lab-color-separated` on the same images before collecting a new holdout. Exercise category and subtype selection, Today occasion changes, save and relaunch via the native app. Record warm inference time, memory, original-photo retention and the side-by-side QA wardrobe hashes. Physical validation of this revision and independent human outfit ratings remain open.
