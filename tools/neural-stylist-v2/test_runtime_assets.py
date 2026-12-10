import json
from pathlib import Path
import tempfile
import unittest
from runtime_assets import MODEL, SCHEMA, RECEIPT, create_receipt, verify, stage


class RuntimeAssetsTests(unittest.TestCase):
    def fixture(self, path):
        (path / MODEL).mkdir()
        (path / MODEL / "data.bin").write_bytes(b"mechanical fixture, not Core ML")
        schema = json.dumps({"version": "wearthis-neural-stylist/features-v2.0.2"}).encode()
        metrics = {"diagnostic_only": False, "numerical_parity_passed": True, "rank_parity_passed": True}
        return schema, metrics

    def test_selected_receipt_and_tamper(self):
        with tempfile.TemporaryDirectory() as d:
            p = Path(d)
            schema, metrics = self.fixture(p)
            receipt = create_receipt(p, schema, metrics, "hybrid_relational", True)
            self.assertEqual(verify(p), receipt)
            (p / MODEL / "data.bin").write_bytes(b"changed")
            with self.assertRaises(ValueError):
                verify(p)

    def test_diagnostic_and_failed_parity_refuse(self):
        with tempfile.TemporaryDirectory() as d:
            p = Path(d)
            schema, metrics = self.fixture(p)
            for selected, bad in [(False, {}), (True, {"diagnostic_only": True}), (True, {"rank_parity_passed": False})]:
                with self.assertRaises(ValueError):
                    create_receipt(p, schema, metrics | bad, "metadata_linear", selected)
            self.assertFalse((p / RECEIPT).exists())

    def test_stage_and_schema_mismatch(self):
        with tempfile.TemporaryDirectory() as d:
            p = Path(d) / "export"; p.mkdir()
            schema, metrics = self.fixture(p)
            create_receipt(p, schema, metrics, "metadata_linear", True)
            destination = Path(d) / "stage"
            stage(p, destination)
            self.assertFalse(verify(destination)["requires_complete_visual"])
            with self.assertRaises(ValueError):
                stage(p, destination)
            (destination / SCHEMA).write_bytes(b"{}")
            with self.assertRaises(ValueError):
                verify(destination)

    def test_model_link_rejected(self):
        with tempfile.TemporaryDirectory() as d:
            p = Path(d)
            schema, metrics = self.fixture(p)
            (p / MODEL / "alias").symlink_to(p / MODEL / "data.bin")
            with self.assertRaises(ValueError):
                create_receipt(p, schema, metrics, "hybrid_relational", True)


if __name__ == "__main__":
    unittest.main()
