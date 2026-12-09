#!/usr/bin/env python3
"""Host Swift checks for encoder invariants; full Python parity is a separate check."""
import json
from pathlib import Path
import subprocess
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
SCHEMA = {
    "version": "wearthis-neural-stylist/features-v2.0.1", "slots": 12, "visual_dim": 768,
    "item_fields": [
        {"key": "role", "kind": "category", "values": ["top", "one_piece", "accessory"]},
        {"key": "attrs.neckline", "kind": "category", "values": ["crew", "v_neck"]},
        {"key": "attrs.palette", "kind": "multi", "values": ["cream", "burgundy"]},
        {"key": "state.layer_position", "kind": "number", "min": 0, "max": 8},
        {"key": "state.belted", "kind": "bool"},
    ],
    "context_fields": [{"key": "temperature", "kind": "number", "min": -20, "max": 40}],
    "relation_fields": [{"key": "waist_observable", "kind": "bool"}],
}


class EncoderTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.folder = Path(cls.tmp.name)
        cls.encoder = cls.folder / "encoder"
        cls.schema = cls.folder / "schema.json"
        cls.schema.write_text(json.dumps(SCHEMA))
        subprocess.run(["swiftc", "-warnings-as-errors", str(HERE / "NeuralStylistFeatureEncoder.swift"),
                        str(HERE / "main.swift"), "-o", str(cls.encoder)], check=True)

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def run_encoder(self, records, check=True):
        source = self.folder / "input.jsonl"
        source.write_text("".join(json.dumps(r) + "\n" for r in records))
        return subprocess.run([self.encoder, self.schema, source], check=check,
                              text=True, capture_output=True)

    def test_numeric_fields_role_order_and_missing_evidence(self):
        one_piece = {"id": "dress-1", "role": "one_piece", "attrs": {"neckline": "v_neck", "palette": ["cream", "unknown"]},
                     "state": {"layer_position": 4, "belted": False}, "embedding": [3, 4] + [0]*766}
        accessory_a = {"id": "bag", "role": "accessory", "state": {"layer_position": True}}
        accessory_b = {"id": "scarf", "role": "accessory", "attrs": {"neckline": "unknown", "palette": []}}
        data = {"id": "known", "a": [one_piece, accessory_a, accessory_b], "b": [one_piece], "context": {"temperature": 50},
                "a_evidence": {"waist_observable": False}, "b_evidence": {"waist_observable": True},
                "targets": {"overall": 0, "dimensions": {"waist_definition": 1}}}
        x = json.loads(self.run_encoder([data]).stdout)
        a, b = [x[k] for k in ("a", "b")]
        self.assertEqual(len(a["visual"]), 12)
        self.assertEqual(len(a["visual"][0]), 768)
        self.assertEqual(a["mask"], [1, 1, 1] + [0]*9)
        self.assertEqual(b["mask"], [1] + [0]*11)
        self.assertEqual(a["visual_present"], [1] + [0]*11)
        self.assertAlmostEqual(a["visual"][0][0], .6)
        self.assertAlmostEqual(a["visual"][0][1], .8)
        self.assertEqual(a["metadata"][0], [0, 1, 0, 1, 0, 1, 1, 1, 0, 1, .5, 1, 0, 1])
        self.assertEqual(a["metadata"][1], [0, 0, 1, 1] + [0]*10)
        self.assertEqual(a["metadata"][2], a["metadata"][1])
        self.assertEqual(a["metadata"][3], [0]*14)
        self.assertEqual(a["context"], [1, 1])
        self.assertEqual(a["relation"], [0, 1])
        self.assertEqual(b["relation"], [1, 1])
        changed_targets = {**data, "targets": {"overall": 1, "dimensions": {"waist_definition": 0}}}
        self.assertEqual(x, json.loads(self.run_encoder([changed_targets]).stdout))

    def test_same_item_with_different_state_not_collapsed(self):
        item = {"id": "same-item", "role": "one_piece"}
        a, b = [{**item, "state": {"belted": v}} for v in (False, True)]
        x = json.loads(self.run_encoder([{"id": "same", "a": [a], "b": [b]}]).stdout)
        self.assertEqual(x["a"]["visual"], x["b"]["visual"])
        self.assertNotEqual(x["a"]["metadata"][0], x["b"]["metadata"][0])
        self.assertEqual(x["a"]["metadata"][0][-2:], [0, 1])
        self.assertEqual(x["b"]["metadata"][0][-2:], [1, 1])
        self.assertEqual(x["b"]["relation"], [0, 0])

    def test_invalid_visual_evidence_fails_closed(self):
        for bad in ([1], [0]*768, [True]+[0]*767):
            obj = {"id": "bad", "a": [{"id": "bad-item", "role": "top", "embedding": bad}], "b": [{"id": "valid", "role": "top"}]}
            r = self.run_encoder([obj], check=False)
            self.assertNotEqual(r.returncode, 0)
            self.assertIn("Invalid visual embedding", r.stderr)
            self.assertEqual(r.stdout, "")

    def test_disallows_invalid_role_duplicate_garment_and_empty_outfit(self):
        item = {"id": "same", "role": "accessory"}
        for bad, error in [([item, item], "duplicate"), ([{"id": "diff", "role": "unknown"}], "invalid role"), ([], "at most 12")]:
            p = self.run_encoder([{"id": "bad", "a": bad, "b": [item]}], check=False)
            self.assertNotEqual(p.returncode, 0)
            self.assertIn(error, p.stderr)

    def test_explicit_capacity_not_silent_truncation(self):
        item = {"id": "same", "role": "accessory"}
        r = self.run_encoder([{"id": "overflow", "a": [item]*13, "b": []}], check=False)
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("at most 12", r.stderr)


if __name__ == "__main__":
    unittest.main()
