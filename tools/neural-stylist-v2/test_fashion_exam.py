import unittest

from fashion_exam import assert_independent, score


class FashionExamTests(unittest.TestCase):
    def setUp(self):
        self.exam = {"id": "exam-example", "group": "private-exam", "split": "exam",
                     "source_hashes": ["5" * 64], "evidence_kind": "human_preference",
                     "context": {"occasion": "office"}, "labels": {"overall": "B", "focal_point": "tie"}}

    def test_related_and_parent_images_are_blocked(self):
        with self.assertRaisesRegex(ValueError, "image_hash"):
            assert_independent([self.exam], [{"id": "fit", "a_panel": {"original_sha256": "5" * 64}}])
        with self.assertRaisesRegex(ValueError, "related_group"):
            assert_independent([dict(self.exam, related_groups=["family"])],
                               [{"id": "fit", "related_groups": ["family"]}])
        assert_independent([self.exam], [{"id": "fit", "group": "independent-test-fixture"}])

    def test_reports_abstention_and_exact_head_coverage(self):
        r = score([self.exam], [{"id": self.exam["id"], "margins": {"overall": -0.5}}],
                  {"overall", "focal_point"}, .1)
        self.assertEqual(r["evidence:human_preference/occasion:office"]["overall"],
                         {"labeled": 1, "abstained": 0, "correct": 1})
        self.assertEqual(r["evidence:human_preference"]["focal_point"],
                         {"labeled": 1, "abstained": 1, "correct": 0})

    def test_refuses_missing_provenance(self):
        with self.assertRaisesRegex(ValueError, "hashes"):
            assert_independent([dict(self.exam, source_hashes=[])], [])
