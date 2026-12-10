"""Mechanical tests only: generated pixel fixtures are not fashion training data."""
import copy
from pathlib import Path
import tempfile
import unittest

import numpy as np
from PIL import Image
import torch
from torch import nn

from features import load_schema
from visual_board_experiment import (PixelTeacher, embed_panels, fit, inventory,
                                    pack, prepare, read_panel, sha_file)


class VisualBoardExperimentTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.schema = load_schema()
        self.rows = []
        for i, split in enumerate(("train", "train", "validation", "test")):
            # Noise creates disjoint perceptual identities for mechanical checks.
            arr = np.random.default_rng(42 + i).integers(0, 256, (96, 192, 3), dtype=np.uint8)
            path = self.root / f"{i}.png"
            Image.fromarray(arr).save(path)
            common = {"file": path.name, "sha256": sha_file(path), "reviewed_clean": True}
            self.rows.append({"id": f"pair-{i}", "group": f"group-{i}", "split": split,
                              "label_origin": "human_preference", "evidence_kind": "illustration",
                              "context": {"occasion": "office"},
                              "a_panel": {**common, "bbox": [0, 0, 96, 96]},
                              "b_panel": {**common, "bbox": [96, 0, 192, 96]},
                              "targets": {"overall": "A", "dimensions": {"volume_balance": "B"}}})
        torch.set_num_threads(1)

    def tearDown(self):
        self.temp.cleanup()

    def test_inventory_preserves_original(self):
        before = sha_file(self.root / "0.png")
        self.assertEqual(inventory(self.root, self.root / "inventory.jsonl"), 4)
        self.assertEqual(before, sha_file(self.root / "0.png"))

    def test_crop_and_mask(self):
        batch, images = prepare(self.rows, self.root, self.schema)
        self.assertEqual(len(images), 6)  # sealed test panels not embedded
        self.assertEqual(tuple(next(iter(images.values())).shape), (3, 224, 224))
        self.assertEqual(sum(batch["train"][0]["mask"]), 2)
        self.assertEqual(batch["train"][0]["y"][:2], [1., 0.])

    def test_bad_hash(self):
        bad = {**self.rows[0]["a_panel"], "sha256": "0" * 64}
        with self.assertRaisesRegex(ValueError, "SHA-256"):
            read_panel(self.root, bad)

    def test_reject_unreviewed_board(self):
        bad = {**self.rows[0]["a_panel"], "reviewed_clean": False}
        with self.assertRaisesRegex(ValueError, "reviewed"):
            read_panel(self.root, bad)

    def test_no_board_cross_split(self):
        rows = copy.deepcopy(self.rows)
        rows[2]["a_panel"] = rows[0]["a_panel"]
        with self.assertRaisesRegex(ValueError, "crosses partitions"):
            prepare(rows, self.root, self.schema)

    def test_no_reversed_duplicate(self):
        row = copy.deepcopy(self.rows[0])
        row["id"] = "reversed"
        row["a_panel"], row["b_panel"] = row["b_panel"], row["a_panel"]
        with self.assertRaisesRegex(ValueError, "duplicate"):
            prepare([*self.rows, row], self.root, self.schema)

    def test_test_targets_never_consumed(self):
        rows = copy.deepcopy(self.rows)
        rows[-1]["targets"] = {"overall": "invalid-sealed-target"}
        prepare(rows, self.root, self.schema)

    def test_pixel_teacher_and_student_smoke(self):
        rows = copy.deepcopy(self.rows)
        for i, row in enumerate(rows):
            row["student_reviewed"] = True
            row["a"] = [{"id": f"{i}-a", "role": "top", "attrs": {"primary_color": "red"}}]
            row["b"] = [{"id": f"{i}-b", "role": "top", "attrs": {"primary_color": "blue"}}]
        batch, images = prepare(rows, self.root, self.schema, "metadata_relational")
        # Small frozen test backbone, not an actual pretrained encoder.
        backbone = nn.Sequential(nn.AdaptiveAvgPool2d((2, 2)), nn.Flatten())
        vectors = embed_panels(images, backbone, torch.device("cpu"))
        tr, va = (pack(batch[s], vectors, torch.device("cpu")) for s in ("train", "validation"))
        names = ["overall", *self.schema["dimensions"]]
        model, metrics = fit(lambda: PixelTeacher(12, tr[0][1].shape[-1], 13),
                             tr, va, names, 2, 42, torch.device("cpu"))
        self.assertTrue(np.isfinite(metrics["validation"]["loss"]))
        self.assertEqual(metrics["validation"]["heads"]["waist_definition"]["observed"], 0)
        from visual_board_experiment import margins
        from model import OutfitRanker
        from features import width
        from train import role_indices, source_feature_indices
        st, sv = (pack(batch[s], vectors, torch.device("cpu"), student=True) for s in ("train", "validation"))
        schema = self.schema
        factory = lambda: OutfitRanker("metadata_relational", metadata_width=width(schema["item_fields"]),
                                      context_width=width(schema["context_fields"]),
                                      relation_width=width(schema["relation_fields"]),
                                      role_indices=role_indices(schema),
                                      ignored_metadata_indices=source_feature_indices(schema))
        with torch.no_grad():
            soft = margins(model, tr).sigmoid()
        _, student_metrics = fit(factory, st, sv, names, 2, 42, torch.device("cpu"), soft)
        self.assertTrue(np.isfinite(student_metrics["validation"]["loss"]))

    def test_hybrid_requires_embeddings(self):
        rows = copy.deepcopy(self.rows)
        for i, row in enumerate(rows):
            row["student_reviewed"] = True
            row["a"] = [{"id": f"{i}-a", "role": "top", "attrs": {"primary_color": "red"}}]
            row["b"] = [{"id": f"{i}-b", "role": "top", "attrs": {"primary_color": "blue"}}]
        with self.assertRaisesRegex(ValueError, "complete validated garment embeddings"):
            prepare(rows, self.root, self.schema, "hybrid_relational")


if __name__ == "__main__":
    unittest.main()
