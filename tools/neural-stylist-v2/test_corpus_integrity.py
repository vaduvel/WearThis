import unittest
from corpus_integrity import assert_partition_integrity, assert_stage_integrity


def row(ident, split, vector=None, group=None, photo=None, evidence=None, source=None):
    item = {"id": ident}
    if vector is not None:
        item["embedding"] = vector
    if photo is not None:
        item["photo_sha256"] = photo
    return {"id": ident, "split": split, "group": group or ident,
            "audit": {"source": source, "evidence_group_id": evidence}, "a": [item], "b": []}


class IntegrityTests(unittest.TestCase):
    def test_exact_normalized_vector_different_id(self):
        a, b = [1.] + [0.] * 767, [2.] + [0.] * 767
        with self.assertRaisesRegex(ValueError, "normalized_vector"):
            assert_partition_integrity([row("a", "train", a), row("b", "test", b)])

    def test_historical_reused_validation_vector(self):
        v = [1.] + [0.] * 767
        with self.assertRaisesRegex(ValueError, "historical normalized_vector"):
            assert_partition_integrity([row("a", "validation", v), row("b", "historical_test", v)])

    def test_separate_namespaces_and_valid_split(self):
        a, b = [1.] + [0.] * 767, [0., 1.] + [0.] * 766
        report = assert_partition_integrity([row("a", "train", a, evidence="lesson", source="first"),
                                             row("b", "validation", b, evidence="lesson", source="second")])
        self.assertEqual(report, {"guarded_normalized_vectors": 2, "guarded_evidence_groups": 2})

    def test_same_evidence_source_cross_split(self):
        with self.assertRaisesRegex(ValueError, "evidence_group"):
            assert_partition_integrity([row("a", "train", evidence="lesson", source="same"),
                                        row("b", "validation", evidence="lesson", source="same")])

    def test_stage_sharing_source_and_photo(self):
        with self.assertRaisesRegex(ValueError, "source_group"):
            assert_stage_integrity([row("a", "train", group="one")], [row("b", "train", group="one")])
        with self.assertRaisesRegex(ValueError, "image_hash"):
            assert_stage_integrity([row("a", "train", photo="same")], [row("b", "train", photo="same")])

    def test_same_partition_reuse_allowed(self):
        v = [1.] + [0.] * 767
        self.assertEqual(assert_partition_integrity([row("a", "train", v), row("b", "train", v)])["guarded_normalized_vectors"], 1)


if __name__ == "__main__":
    unittest.main()
