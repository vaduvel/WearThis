import json
from pathlib import Path
import tempfile
import unittest

from prepare import partition, corpus


def fixture(directory, name, records):
    path = directory / name
    path.write_text("".join(json.dumps(row) + "\n" for row in records))
    return path


class PrepareTests(unittest.TestCase):
    def test_reserved_source_reaches_duplicates_and_related_group(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            fixture(root, "originals_manifest.jsonl", [
                {"source_image_id": "exam", "sha256": "a"},
                {"source_image_id": "alias", "sha256": "b", "duplicate_of": "exam"},
                {"source_image_id": "shared", "sha256": "c", "source_url": "source"}
            ])
            evaluations = fixture(root, "evaluation.jsonl", [
                {"split": "train", "id": "p", "group": "source-series",
                 "audit": {"source_image_id": "alias", "source_original_sha256": "b"}},
                {"split": "train", "id": "q", "group": "source-series",
                 "audit": {"source_image_id": "shared", "source_original_sha256": "c"}},
                {"split": "test", "id": "t", "audit": {"source_image_id": "test", "source_original_sha256": "d"}}
            ])
            reserved = fixture(root, "exam.jsonl", [{"source_image_id": "exam"}])
            images, hashes, groups, _ = partition([root], [evaluations], [reserved])
            self.assertEqual(images, {"exam", "alias", "shared", "test"})
            self.assertEqual(hashes, {"a", "b", "c", "d"})
            self.assertIn("source-series", groups)

    def test_duplicate_lesson_ids_fail_instead_of_overwriting(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            fixture(root, "outfit_compositions.jsonl", [{"id": "x"}])
            fixture(root, "fashion_principles.jsonl", [{"id": "x"}])
            with self.assertRaisesRegex(ValueError, "duplicate educational identifier"):
                corpus([root])


if __name__ == "__main__":
    unittest.main()
