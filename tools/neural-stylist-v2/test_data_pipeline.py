"""Executable regression tests for v2.0.2. No private assets required."""
import json
import tempfile
import unittest
from pathlib import Path
from copy import deepcopy

from migrate import attrs, SCHEMA, FIELDS, TYPES, COLORS, pair, vote
from data_contract import normalize_attrs, normalize_state, normalize_evidence, normalize_context
from library_import import import_library
from dataset_audit import audit_records
from corpus_review import review_training
from features import encode, feature_names
from train import check_partitions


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
