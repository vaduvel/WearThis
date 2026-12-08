import copy
import hashlib
import tempfile
import unittest
from pathlib import Path

from intake import sealed_partition, validate

class FormatTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.addCleanup(self.temp.cleanup)
        def asset(name, payload):
            (self.root / name).write_bytes(payload)
            return {"path": name, "bytes": len(payload), "sha256": hashlib.sha256(payload).hexdigest()}
        row = dict(sample_id="format-a", household_id="household-a", session_id="session-a",
                   duplicate_cluster="cluster-a", source_item_id="source-a", rights_evidence_id="format-only",
                   rights_status="owner_consent_verified", source_type="synthetic", domains=["household","translucent"],
                   garment_ids=["garment-a"], pair_truth="not_applicable", annotation_blind=True, width=2, height=2,
                   mask_kind="tri_state", photo_orientation=1, reference_frame="upright_full_image",
                   category="format-only", subtype="unknown", primary_color="unknown", secondary_colors=None,
                   annotator_1_id="annotator-a", annotator_2_id="annotator-b", adjudicator_id="annotator-c",
                   original=asset("original.raw", b"synthetic-format-bytes-not-an-image"),
                   mask=asset("mask.pgm", b"P5\n2 2\n255\n"+bytes([0,128,255,255])))
        self.manifest = dict(schema_version=2, purpose="synthetic_format_test", corpus_id="format-only-corpus",
                             split_salt_id="format-test-salt", custody={"custodian_role_id":"custodian",
                                 "evaluator_role_id":"evaluator", "candidate_operator_role_id":"operator",
                                 "holdout_labels_withheld":True, "holdout_locations_withheld":True}, samples=[row])
        row["split"] = sealed_partition([row], self.manifest["split_salt_id"])[row["sample_id"]]

    def test_format_passes_but_does_not_count_as_evidence(self):
        self.assertEqual(validate(self.manifest, self.root, set())["purpose"], "synthetic_format_test")
        with self.assertRaisesRegex(ValueError, "synthetic"):
            validate(self.manifest, self.root, set(), True)

    def test_content_tampering(self):
        raw = self.root / "original.raw"
        raw.write_bytes(b"X"+raw.read_bytes()[1:])
        with self.assertRaisesRegex(ValueError, "SHA-256"):
            validate(self.manifest, self.root, set())

    def test_duplicate_hash_or_development_hash(self):
        with self.assertRaisesRegex(ValueError, "development"):
            validate(self.manifest, self.root, {self.manifest["samples"][0]["original"]["sha256"]})

    def test_group_leakage_and_order_invariance(self):
        orig = self.manifest["samples"][0]
        row = copy.deepcopy(orig)
        row["sample_id"] = "format-b"
        b = b"another invented format photo fixture"
        (self.root / "second.raw").write_bytes(b)
        row["original"] = {"path":"second.raw","bytes":len(b),"sha256":hashlib.sha256(b).hexdigest()}
        row["split"] = "calibration" if orig["split"] == "holdout" else "holdout"
        self.manifest["samples"].append(row)
        s = self.manifest["split_salt_id"]
        self.assertEqual(sealed_partition([orig,row],s), sealed_partition([row,orig],s))
        self.assertEqual(len(set(sealed_partition([orig,row],s).values())), 1)
        with self.assertRaisesRegex(ValueError, "leakage"):
            validate(self.manifest, self.root, set())

    def test_wrong_mask_contract(self):
        self.manifest["samples"][0]["mask_kind"] = "dense_binary"
        with self.assertRaisesRegex(ValueError, "translucent"):
            validate(self.manifest, self.root, set())

    def test_no_operator_annotation(self):
        self.manifest["samples"][0]["annotator_1_id"] = "operator"
        with self.assertRaisesRegex(ValueError, "operator"):
            validate(self.manifest, self.root, set())

if __name__ == "__main__":
    unittest.main()
