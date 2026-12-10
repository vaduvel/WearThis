"""Experimental fixed-shape Core ML conversion and prediction-parity measurement."""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import platform
import resource
import shutil
import statistics
import subprocess
import time

import numpy as np
import torch

from model import OutfitRanker
from train import FEEDS, canonical, read_rows


def files_size(p):
    return sum(f.stat().st_size for f in p.rglob("*") if f.is_file())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--checkpoint", type=Path, required=True)
    parser.add_argument("--metrics", type=Path, help="fit report used to verify that this model was chosen without test information")
    parser.add_argument("--dataset", type=Path, required=True, action="append")
    parser.add_argument("--schema", type=Path)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--allow-diagnostic", action="store_true", help="permit an unvalidated diagnostic package; never means release approval")
    parser.add_argument("--precision", choices=("float32", "float16"), default="float32")
    parser.add_argument("--parity-pairs", type=int, default=8)
    args = parser.parse_args()
    if args.parity_pairs < 1:
        parser.error("parity needs at least one pair")
    import coremltools as ct
    from features import encode, load_schema

    schema = load_schema(args.schema) if args.schema else load_schema()
    schema_hash = hashlib.sha256(canonical(schema).encode()).hexdigest()
    checkpoint = torch.load(args.checkpoint, weights_only=True, map_location="cpu")
    if checkpoint["schema_sha256"] != schema_hash:
        raise ValueError("PyTorch checkpoint was fitted with a different feature schema")
    report = json.loads(args.metrics.read_text()) if args.metrics else {}
    selected = args.checkpoint.name == report.get("selected_checkpoint")
    diagnostic = checkpoint.get("diagnostic", True) or not selected
    if diagnostic and not args.allow_diagnostic:
        parser.error("checkpoint has no validation selection receipt; only an explicit diagnostic export is allowed")

    model = OutfitRanker(**checkpoint["model_spec"])
    model.load_state_dict(checkpoint["state_dict"])
    model.eval()
    torch.set_num_threads(2)
    records = [r for f in args.dataset for r in read_rows(f) if r["split"] in ("train", "validation")]
    # Use both known and masked attributes; a runtime trace is not a quality evaluation.
    records = sorted(records, key=lambda x: (x["split"] != "validation", x.get("modality") == "metadata_only", x["id"]))[:args.parity_pairs]
    if not records:
        raise ValueError("no parity samples")
    packed = [(r, encode(r, schema)) for r in records]

    def example(q):
        return tuple(torch.tensor(q[k], dtype=torch.float32).unsqueeze(0) for k in FEEDS)

    one = example(packed[0][1]["a"])
    traced = torch.jit.trace(model, one, strict=True)
    inputs = [ct.TensorType(name=key, shape=val.shape, dtype=np.float32) for key, val in zip(FEEDS, one)]
    out_dtype = ct.precision.FLOAT32 if args.precision == "float32" else ct.precision.FLOAT16
    converted = ct.convert(
        traced, inputs=inputs, outputs=[ct.TensorType(name="scores", dtype=np.float32)],
        convert_to="mlprogram", minimum_deployment_target=ct.target.iOS16,
        compute_precision=out_dtype, compute_units=ct.ComputeUnit.CPU_ONLY,
    )
    converted.short_description = "Experimental offline WearThis neural ranking head; do not activate for recommendations."
    converted.user_defined_metadata.update({
        "feature_schema_sha256": schema_hash, "heads": json.dumps(checkpoint["head_names"]),
        "experimental_only": "true", "diagnostic": str(bool(diagnostic)).lower(),
    })
    args.out.mkdir(parents=True, exist_ok=True)
    # Never accidentally stage a compiled model from an earlier failed run.
    if (args.out / "compiled").exists() or (args.out / "NeuralStylistV2.mlpackage").exists():
        parser.error("Use a fresh export directory for each checkpoint")
    spec = converted.get_spec()
    actual_names = [a.name for a in spec.description.input]
    arm = checkpoint["model_spec"]["arm"]
    converted.user_defined_metadata.update({
        "model_arm": arm, "input_names": json.dumps(sorted(actual_names)),
        "requires_complete_visual": str(arm in ("marqo_relational", "hybrid_relational")).lower(),
    })
    package = args.out / "NeuralStylistV2.mlpackage"
    converted.save(str(package))
    result = {
        "platform": platform.platform(), "compute_units": "CPU_ONLY", "precision": args.precision,
        "package_bytes": files_size(package), "compiled_bytes": None,
        "actual_input_names": actual_names, "diagnostic_only": diagnostic, "parity_pairs": len(packed),
        "checkpoints_used_for_quality_evaluation": False, "input_floats": "normalized versioned 12-slot features",
    }
    compile_tool = shutil.which("xcrun")
    if compile_tool:
        compiled_dir = args.out / "compiled"
        compiled_dir.mkdir(exist_ok=True)
        cmd = subprocess.run([compile_tool, "coremlcompiler", "compile", str(package), str(compiled_dir)], text=True, capture_output=True)
        compiled = compiled_dir / "NeuralStylistV2.mlmodelc"
        if cmd.returncode == 0 and compiled.exists():
            result["compiled_bytes"] = files_size(compiled)
        else:
            result["compiler_error"] = (cmd.stderr or cmd.stdout).strip()
    errors, timing, parity, usable_swaps = [], [], 0, 0
    golden = []
    try:
        runtime = ct.models.MLModel(str(package), compute_units=ct.ComputeUnit.CPU_ONLY)
        first_features = {k: v.numpy() for k, v in zip(FEEDS, one) if k in actual_names}
        for _ in range(10):
            runtime.predict(first_features)
        for _ in range(50):
            t = time.perf_counter()
            runtime.predict(first_features)
            timing.append(1000 * (time.perf_counter() - t))

        with torch.inference_mode():
            for record, xs in packed:
                item = {"id": record["id"], "partition": record["split"]}
                py, core = {}, {}
                for side in ("a", "b"):
                    vals = example(xs[side])
                    py[side] = model(*vals).cpu().numpy().reshape(-1)
                    ci = {k: v.numpy() for k, v in zip(FEEDS, vals) if k in actual_names}
                    core[side] = np.asarray(runtime.predict(ci)["scores"]).reshape(-1)
                    if py[side].shape != core[side].shape or not np.isfinite(core[side]).all():
                        raise ValueError("Core ML output shape or finite check failed")
                    errors.extend(np.abs(py[side] - core[side]).tolist())
                    item[side] = {"pytorch": py[side].tolist(), "coreml": core[side].tolist()}
                py_margin = float(py["a"][0] - py["b"][0])
                cl_margin = float(core["a"][0] - core["b"][0])
                if abs(py_margin) > 1e-4:
                    usable_swaps += 1
                    parity += int((py_margin > 0) == (cl_margin > 0) and cl_margin != 0)
                item.update(pytorch_margin=py_margin, coreml_margin=cl_margin)
                golden.append(item)
        result["ranking_parity_on_non_near_ties"] = {"agree": parity, "total": usable_swaps, "excluded_pytorch_margin_at_most_1e-4": len(packed) - usable_swaps}
        result.update(
            mean_abs_error=float(np.mean(errors)), max_abs_error=max(errors),
            warm_latency_median_ms=statistics.median(timing), warm_latency_p95_ms=float(np.percentile(timing, 95)),
            timing_measurements=len(timing),
        )
        result["numerical_parity_passed"] = max(errors) < (.04 if args.precision == "float16" else .003)
        result["rank_parity_passed"] = usable_swaps > 0 and parity == usable_swaps
    except Exception as exc:
        result.update(runtime_error=str(exc), numerical_parity_passed=False, rank_parity_passed=False)
    result["whole_process_peak_rss_bytes"] = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss * (1 if platform.system() == "Darwin" else 1024)
    result["memory_scope"] = "whole Python conversion+runtime process; not incremental model memory or an iPhone measurement"
    (args.out / "prediction_parity.json").write_text(json.dumps({"summary": result, "rows": golden}, ensure_ascii=False, indent=2, allow_nan=False) + "\n")
    print(json.dumps(result, indent=2, allow_nan=False))
    if not (result["numerical_parity_passed"] and result["rank_parity_passed"]):
        raise SystemExit(2)
    if not diagnostic and result["compiled_bytes"] is not None:
        from runtime_assets import create_receipt
        create_receipt(args.out / "compiled", canonical(schema).encode(), result, arm, selected)


if __name__ == "__main__":
    main()
