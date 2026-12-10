"""Executable regression tests for v2.0.2. No private assets required."""
import json
import tempfile
import unittest
from pathlib import Path
from copy import deepcopy

from migrate import attrs, SCHEMA, FIELDS, TYPES, COLORS, pair, vote, academy2_targets
from data_contract import normalize_attrs, normalize_state, normalize_evidence, normalize_context
from library_import import import_library
from dataset_audit import audit_records
from corpus_review import review_training
from features import encode, feature_names
from train import check_partitions, source_feature_indices, build_batches, fully_visual_subset
from model import OutfitRanker
import torch


def garment(ident, **attrs):
    return {"garment_id": ident, "subtype": "sweater", "primary_color": "burgundy",
            "fit": "oversized", "formality": .7, "warmth": 2, "style_tags": ["classic"],
            "construction_attributes": {"waist_rise": "high", "layering_capacity": "medium",
                                        "closure": "buttons", "neckline": "crew_neck"},
            "origin": "synthetic_ai_teacher", "image_path": None, "image_origin": None,
            **attrs}


class DataPipelineTests(unittest.TestCase):
    def test_retention_and_shade(self):
        actual = attrs(garment("g"))
        for k, v in {"fit": "oversized", "formality": .7, "warmth": "medium",
                     "aesthetic": ["classic"], "waist_rise": "high", "layering_capacity": "medium",
                     "closure": "buttons", "neckline": "crew", "primary_color": "red",
                     "primary_shade": "burgundy"}.items():
            self.assertEqual(actual[k], v, k)

    def test_rejected_fields_and_explicit_priority(self):
        g = garment("g", material="cotton", neckline="v_neck", fit="not_a_fit")
        a, audit = normalize_attrs(g, FIELDS, TYPES, COLORS)
        self.assertNotIn("fit", a)
        self.assertEqual(a["neckline"], "v_neck")
        self.assertTrue(any(x["field"] == "neckline" for x in audit["conflicts"]))
        self.assertTrue(any(x["field"] == "material" for x in audit["rejected"]))

    def test_state_and_unknown(self):
        a, _ = normalize_state({"layer_index": 1, "styling_actions": ["half_tuck", "open_front", "unbelted"]}, FIELDS)
        self.assertEqual(a, {"layer_position": 1, "tuck": "half_tucked", "closure": "open", "belted": False})
        self.assertIsNone(vote("uncertain"))
        self.assertEqual(vote({"preferred":"B"}), 0)

    def test_context_and_legacy_actions(self):
        a, _ = normalize_context({"style_intent":"defined_tailoring"}, FIELDS)
        b, _ = normalize_context({"style_intent":"relaxed_tailoring"}, FIELDS)
        self.assertEqual(a["aesthetic_intent"], b["aesthetic_intent"])
        self.assertIn("defined_silhouette", a["style_goals"])
        self.assertIn("relaxed_silhouette", b["style_goals"])
        self.assertNotEqual(a,b)
        a, _ = normalize_state({"styling_actions":["tuck"]}, FIELDS)
        b, _ = normalize_state({"styling_actions":["untuck"]}, FIELDS)
        self.assertEqual(a["tuck"], "tucked")
        self.assertEqual(b["tuck"], "untucked")

    def test_evidence_requires_source_and_scope(self):
        values = {"waist_y": .4, "top_volume": .8, "preference": 1}
        out, _ = normalize_evidence({"kind": "declared_garment_estimate", "source_id":"s", "values":values}, SCHEMA["relation_fields"])
        self.assertEqual(out, {"top_volume": .8})
        self.assertEqual(normalize_evidence(values, SCHEMA["relation_fields"])[0], {})

    def fixture(self, path):
        def dump(name, records):
            (path / (name + ".jsonl")).write_text("".join(json.dumps(r)+"\n" for r in records))
        dump("garments", [garment("t1"), garment("t2", fit="fitted")])
        dump("outfits", [{"outfit_id":"o1", "items":[{"garment_id":"t1","role":"top","styling_actions":["full_tuck"]}]},
                         {"outfit_id":"o2", "items":[{"garment_id":"t2","role":"top"}]}])
        dump("comparisons", [{"comparison_id":"p1","outfit_a_id":"o1","outfit_b_id":"o2",
                              "context":{"occasion":"office"}, "preferred":"A",
                              "dimension_labels":{"volume_balance":"A"},"label_origin":"synthetic_ai_teacher",
                              "a_evidence":{"kind":"declared_garment_estimate","source_id":"s","values":{"top_volume":.8}}}])
        return list(import_library(path))

    def test_import_encode_audit(self):
        with tempfile.TemporaryDirectory() as d:
            rows = self.fixture(Path(d))
            r = rows[0]
            self.assertEqual(r["modality"], "metadata_only")
            self.assertNotIn("embedding", r["a"][0])
            self.assertEqual(r["a_evidence"], {"top_volume":.8})
            e = encode(r, SCHEMA)
            names = feature_names(SCHEMA["item_fields"])
            self.assertEqual(e["a"]["metadata"][0][names.index("attrs.fit=oversized")],1)
            self.assertEqual(e["a"]["metadata"][0][names.index("state.tuck=tucked")],1)
            self.assertFalse(any(e["a"]["visual_present"]))
            result = next(iter(audit_records(rows, SCHEMA).values()))
            self.assertEqual(result["target_counts"]["volume_balance"],1)
            self.assertEqual(result["known_encoded_occurrences"]["relation:top_volume"],1)
            # Changing verdicts cannot affect encoded inputs.
            changed = deepcopy(r); changed["targets"]["overall"] = 0
            self.assertEqual(encode(r, SCHEMA), encode(changed, SCHEMA))

    def test_dedup_and_conflict(self):
        with tempfile.TemporaryDirectory() as d:
            r = self.fixture(Path(d))[0]
            reverse = deepcopy(r); reverse["id"]="p2"
            reverse["a"], reverse["b"] = reverse["b"], reverse["a"]
            reverse["a_evidence"], reverse["b_evidence"] = reverse["b_evidence"], reverse["a_evidence"]
            reverse["targets"]["overall"] = 0
            reverse["targets"]["dimensions"]["volume_balance"] = 0
            filtered, receipt = review_training([r, reverse], SCHEMA, encode)
            self.assertEqual(len(filtered), 1)
            self.assertEqual(receipt["duplicates_removed"], ["p2"])
            reverse["targets"]["overall"] = 1
            filtered, receipt = review_training([r, reverse], SCHEMA, encode)
            self.assertEqual(len(filtered), 1)
            self.assertIsNone(filtered[0]["targets"]["overall"])
            self.assertEqual(filtered[0]["targets"]["dimensions"]["volume_balance"], 1)
            self.assertEqual(receipt["conflicting_heads"][0]["heads"],["overall"])

    def test_academy2_exact_targets_and_alias_conflict(self):
        self.assertEqual(academy2_targets({"volume_balance": "A", "neckline_harmony": {"preferred": "B"},
            "footwear_fit": "A", "visual_hierarchy": "A"}),
            {"volume_balance": 1, "neckline_harmony": 0, "footwear_balance": 1})
        self.assertIsNone(academy2_targets({"footwear_fit": "A", "footwear_balance": "B"})["footwear_balance"])

    def test_distinct_ids_do_not_make_identical_tensors_rankable(self):
        with tempfile.TemporaryDirectory() as d:
            r = self.fixture(Path(d))[0]
            r["b"] = deepcopy(r["a"])
            r["b"][0]["id"] = "different_id"
            r["b_evidence"] = deepcopy(r["a_evidence"])
            r["b"][0]["provenance_kind"] = "observed_image"
            filtered, receipt = review_training([r], SCHEMA, encode, ignored_metadata_indices=source_feature_indices(SCHEMA))
            self.assertEqual(filtered, [])
            self.assertEqual(receipt["identical_input_rows"], [r["id"]])

    def test_model_source_tokens_do_not_change_scores_or_gradients(self):
        with tempfile.TemporaryDirectory() as d:
            r = self.fixture(Path(d))[0]
            encoded = encode(r, SCHEMA)["a"]
            values = [torch.tensor(encoded[k], dtype=torch.float32).unsqueeze(0)
                      for k in ("visual", "metadata", "mask", "context", "relation", "visual_present")]
            indices = source_feature_indices(SCHEMA)
            model = OutfitRanker("hybrid_relational", metadata_width=values[1].shape[-1],
                context_width=values[3].shape[-1], relation_width=values[4].shape[-1],
                ignored_metadata_indices=indices).eval()
            changed = values[1].clone()
            changed[:, :, list(indices)] = 1 - changed[:, :, list(indices)]
            changed.requires_grad_(True)
            self.assertTrue(torch.equal(model(*values), model(values[0], changed, *values[2:])))
            model(values[0], changed, *values[2:]).sum().backward()
            self.assertEqual(torch.count_nonzero(changed.grad[:, :, list(indices)]).item(), 0)

    def test_visual_cohort_requires_real_vectors_and_ranking_supervision(self):
        with tempfile.TemporaryDirectory() as d:
            row = self.fixture(Path(d))[0]
            batches, details = build_batches([row], SCHEMA, encode)
            self.assertIsNone(fully_visual_subset(batches["train"], details["train"], require_overall=True))
            visual = deepcopy(row); visual["id"] = "visual"
            for item in visual["a"] + visual["b"]:
                item["embedding"] = [1.0] + [0.0] * 767
            batches, details = build_batches([row, visual], SCHEMA, encode)
            subset = fully_visual_subset(batches["train"], details["train"], require_overall=True)
            self.assertEqual(len(subset), 1)
            self.assertTrue(bool(subset.a[-1][0, 0]))
            visual["targets"]["overall"] = None
            batches, details = build_batches([visual], SCHEMA, encode)
            self.assertIsNone(fully_visual_subset(batches["train"], details["train"], require_overall=True))

    def test_historical_benchmark_cannot_overlap_validation(self):
        with tempfile.TemporaryDirectory() as d:
            a = self.fixture(Path(d))[0]
            a["split"] = "validation"
            b = deepcopy(a); b["id"] = "historical"; b["split"] = "historical_test"
            with self.assertRaises(ValueError):
                check_partitions([a,b])

    def test_leakage_encoder_hash(self):
        with tempfile.TemporaryDirectory() as d:
            a = self.fixture(Path(d))[0]
            b = deepcopy(a)
            b["id"], b["split"], b["group"] = "p2", "test", "unseen"
            for item in b["a"] + b["b"]:
                item["id"] += "_other"
            a["a"][0]["embedding_input_sha256"] = b["a"][0]["embedding_input_sha256"] = "same"
            with self.assertRaises(ValueError):
                check_partitions([a,b])


if __name__ == "__main__":
    unittest.main(verbosity=2)
