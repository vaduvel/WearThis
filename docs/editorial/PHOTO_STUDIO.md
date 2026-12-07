# WearThis Photo Studio

Photo Studio separates the image used for analysis from the one used for
presentation.

- A new import or replacement saves the orientation-normalized JPEG and
  thumbnail at the original revision paths. Smart Import fingerprints and
  reanalyzes this JPEG, never the processed display variant.
- The exact source rendition delivered to the pipeline is kept as a
  revision-linked, local version-1 asset when it differs from that JPEG.
  PhotosPicker can deliver a compatible rendition. The existing camera
  bridge delivers a normalized JPEG rather than a camera-native capture file.
- A successful single-foreground Vision mask produces a framed RGBA PNG
  and an alpha-preserving thumbnail. Ambiguous or failed masks leave the
  original view available. The clear pixels use the adaptive view background.
- Users can choose Original or Decupată, set a zoom and center for each
  presentation separately, and reset framing. Framing applies at display
  time and never changes image files, fingerprints or FashionCLIP input.
- Replacing the photo leaves the earlier revision and display choices in
  the wardrobe. Restore swaps back to the most recent prior revision and
  clears stale image evidence rather than reusing it. Explicitly deleting
  a garment still removes its unshared photo revisions.
- Legacy wardrobes continue to resolve their existing JPEGs without
  converting or rewriting them. If older code previously saved an
  ivory-backed JPEG without the original source, this change cannot
  reconstruct missing pixels; a new import is necessary.

Unit coverage exercises transparency at full and thumbnail size, raw
source/canonical separation, persisted presentation choices, crop bounds,
and reversible replacement. Real garment segmentation quality, processing
latency, storage growth from retaining previous images and peak memory
require validation on the target iPhones.
