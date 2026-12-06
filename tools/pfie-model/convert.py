#!/usr/bin/env python3
"""Convert the pinned vision encoder. The text encoder stays on the build host."""

import argparse
from pathlib import Path

import coremltools as ct
import numpy as np
import torch

from model_support import DIMENSION, SHAPE, ImageEncoder, get_checkpoint, load_model


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--checkpoint", type=Path, required=True)
    parser.add_argument("--download", action="store_true", help="Download missing pinned safetensors and check each SHA-256")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--int8", action="store_true")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    torch.set_num_threads(4)
    encoder = ImageEncoder(load_model(get_checkpoint(args.checkpoint, args.download))).eval()
    dummy = torch.zeros(SHAPE, dtype=torch.float32)
    with torch.inference_mode():
        check = encoder(dummy)
        if check.shape != (1, DIMENSION) or not torch.isfinite(check).all():
            raise ValueError("Unexpected embedding output")
        traced = torch.jit.trace(encoder, dummy, strict=True)
    model = ct.convert(traced, convert_to="mlprogram", minimum_deployment_target=ct.target.iOS18,
                       compute_precision=ct.precision.FLOAT16, skip_model_load=True,
                       inputs=[ct.TensorType(name="pixel_values", shape=SHAPE, dtype=np.float32)],
                       outputs=[ct.TensorType(name="embedding", dtype=np.float32)])
    model.save(str(args.output / "FashionCLIP-fp16.mlpackage"))
    if args.int8:
        quant = ct.optimize.coreml.OpLinearQuantizerConfig(mode="linear_symmetric", dtype="int8",
                                                           granularity="per_channel", weight_threshold=2048)
        settings = ct.optimize.coreml.OptimizationConfig(global_config=quant)
        compressed = ct.optimize.coreml.linear_quantize_weights(model, config=settings)
        compressed.save(str(args.output / "FashionCLIP-int8.mlpackage"))


if __name__ == "__main__":
    main()
