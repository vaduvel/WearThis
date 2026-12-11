"""Convert the frozen CP and CIR query heads, then compare FP16 and INT8 on macOS."""
import argparse
import json
from pathlib import Path
import statistics
import sys
import time
import traceback

import numpy as np
import torch

from make_pools import records


class PackedHead(torch.nn.Module):
    def __init__(self, transformer, mode, batch_type):
        super().__init__()
        self.transformer = transformer
        self.mode = mode
        self.batch_type = batch_type

    def forward(self, vectors, pad):
        mask = pad > .5
        lengths = (~mask).sum(dim=1)
        batch = self.batch_type(vectors, mask, lengths, lengths < 0)
        if self.mode == "CP":
            return self.transformer(batch)
        return self.transformer.embed_query(batch)


def bytes_on_disk(path):
    return sum(file.stat().st_size for file in path.rglob("*") if file.is_file())


def predict(model, inputs, reference, output):
    predictions, elapsed = [], []
    for vectors, padding in inputs:
        started = time.perf_counter()
        predictions.append(model.predict({"vectors": vectors.numpy(), "padding": padding.numpy()})[output].ravel())
        elapsed.append((time.perf_counter() - started) * 1000)
    prediction = np.stack(predictions)
    metrics = {"median_ms_cpu": round(statistics.median(elapsed[1:]), 3),
               "p95_ms_cpu": round(float(np.quantile(elapsed[1:], .95)), 3),
               "max_abs_error": float(np.max(np.abs(prediction - reference))), "trials": len(inputs)}
    return metrics, prediction


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--prior-study", type=Path, required=True)
    parser.add_argument("--pool", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    args.output.mkdir(mode=0o700, parents=True, exist_ok=True)
    torch.set_num_threads(2)
    torch.backends.mha.set_fastpath_enabled(False)
    import coremltools as ct
    sys.path.insert(0, str(args.prior_study / "code"))
    from ot_inference import Inference, lookup
    from model.common.embeddings import OutfitEmbeddingBatch

    model = Inference(torch.device("cpu"))
    outfits = [row["items"] for scene in records(args.pool)[::9] for row in
               sorted((x for x in scene["candidates"] if x["rankable"]), key=lambda x: -x["baseline"])[:4]]
    receipts = {"torch": torch.__version__, "coremltools": ct.__version__, "heads": {}}

    for mode, source, transformer in (("CP", model.cp, model.cp.cp), ("CIR_query", model.cir, model.cir.cir)):
        cases = outfits if mode == "CP" else [ids[:-1] for ids in outfits]
        embeddings = [[model.embeddings[lookup[code]] for code in ids] for ids in cases]
        inputs, reference = [], []
        with torch.no_grad():
            for rows in embeddings:
                rows = torch.stack(rows)
                batch = source.common([rows])
                inputs.append((batch.item_embeddings, batch.padding_mask.float()))
                original = source([rows]) if mode == "CP" else source.embed_queries([rows])
                reference.append(original.numpy().ravel())
        reference = np.stack(reference)
        stage = {"input_shape": list(inputs[0][0].shape), "output_width": reference.shape[1]}
        receipts["heads"][mode] = stage
        try:
            head = PackedHead(transformer, mode, OutfitEmbeddingBatch).eval()
            with torch.no_grad():
                wrapped = np.stack([head(*case).numpy().ravel() for case in inputs])
                stage["packed_parity_max_error"] = float(np.max(np.abs(wrapped - reference)))
                if not np.allclose(wrapped, reference, atol=1e-6):
                    raise ArithmeticError("Packing changed frozen inference")
                traced = torch.jit.trace(head, inputs[0], check_trace=True)
            fp16 = ct.convert(
                traced, convert_to="mlprogram", minimum_deployment_target=ct.target.iOS17,
                inputs=[ct.TensorType(name="vectors", shape=inputs[0][0].shape, dtype=np.float32),
                        ct.TensorType(name="padding", shape=inputs[0][1].shape, dtype=np.float32)],
                outputs=[ct.TensorType(name="result", dtype=np.float32)],
                compute_precision=ct.precision.FLOAT16, compute_units=ct.ComputeUnit.CPU_ONLY
            )
            for precision in ("fp16", "int8"):
                if precision == "int8":
                    config = ct.optimize.coreml.OptimizationConfig(
                        global_config=ct.optimize.coreml.OpLinearQuantizerConfig(mode="linear_symmetric", dtype="int8",
                                                                                granularity="per_channel", weight_threshold=2048))
                    converted = ct.optimize.coreml.linear_quantize_weights(fp16, config=config)
                else:
                    converted = fp16
                path = args.output / f"{mode}-{precision}.mlpackage"
                converted.save(str(path))
                results, prediction = predict(converted, inputs, reference, "result")
                results["package_bytes"] = bytes_on_disk(path)
                if mode == "CP":
                    ref_top = np.argmax(reference.reshape(-1, 4), axis=1)
                    top = np.argmax(prediction.reshape(-1, 4), axis=1)
                else:
                    ref_top = np.argmin(np.linalg.norm(reference[:, None, :] - model.catalog.numpy()[None, :, :], axis=2), axis=1)
                    top = np.argmin(np.linalg.norm(prediction[:, None, :] - model.catalog.numpy()[None, :, :], axis=2), axis=1)
                results["top1_agreement"] = int(np.sum(top == ref_top))
                results["top1_trials"] = len(top)
                stage[precision] = results
        except Exception as error:
            traceback.print_exc()
            stage["error"] = repr(error)
        (args.output / "portability.json").write_text(json.dumps(receipts, indent=2))
    print(json.dumps(receipts, indent=2), flush=True)


if __name__ == "__main__":
    main()
