#!/usr/bin/env python3
"""Offline Marqo-FashionSigLIP Core ML conversion and synthetic parity."""
import argparse
import ast
import hashlib
import json
import os
import time
from pathlib import Path

os.environ["HF_HUB_OFFLINE"] = "1"
os.environ["TRANSFORMERS_OFFLINE"] = "1"
os.environ["TOKENIZERS_PARALLELISM"] = "false"

import coremltools as ct
import numpy as np
import open_clip
import timm
import torch
from PIL import Image
from open_clip.tokenizer import HFTokenizer
from safetensors.torch import load_file

CHECKS = {
    "open_clip_config.json": "bf024fad1091ed3280e48f8ff2dcdf68785abaa56dad02588c0feed1a6529c42",
    "open_clip_model.safetensors": "88908200434959fa3154ef79d408aac33341e8797fe5ca8ca6f0463aab32e6b3",
    "tokenizer/special_tokens_map.json": "3a60d3bb0808e7e629845031c2d720d33c2aceee1a6c535255de15d45b9f1ac7",
    "tokenizer/tokenizer.json": "83051c8005acc696637fe0c62c711ecee4b59083b4cf07ff9ad5f637eb2a3d2a",
    "tokenizer/tokenizer_config.json": "8571e0cf70f7ae095c5c544ab94b7967e94c79262202d61604da10cbe426cecb",
}

def sha(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()

def write(path, value):
    path.write_text(json.dumps(value, allow_nan=False, separators=(",", ":")) + "\n")

def taxonomy(source):
    names = {"VOCABULARY", "EXPERIMENTAL_SUBTYPES", "TEMPLATES"}
    values = {}
    for node in ast.parse(source.read_bytes()).body:
        if isinstance(node, ast.Assign) and len(node.targets) == 1 and isinstance(node.targets[0], ast.Name):
            key = node.targets[0].id
            if key in names:
                values[key] = ast.literal_eval(node.value)
    if set(values) != names:
        raise ValueError("Pinned prototype taxonomy constants unavailable")
    vocab = values["VOCABULARY"]
    vocab["subtype"].update({"flowySkirt": "flowy unpleated skirt", "coat": "heavy non-quilted winter coat", "boots": "pair of tall boots"})
    vocab["subtype"].update(values["EXPERIMENTAL_SUBTYPES"])
    return vocab, values["TEMPLATES"]

class Vision(torch.nn.Module):
    def __init__(self, encoder):
        super().__init__()
        self.encoder = encoder

    def forward(self, pixel_values):
        return torch.nn.functional.normalize(self.encoder(pixel_values), dim=-1)

def synth(i):
    if i == 0:
        return Image.new("RGB", (224, 224), (73, 127, 191))
    yy, xx = np.mgrid[:(170+i*11), :(300-i*9)]
    rgb = np.stack(((3*xx+i*yy+11*i)%256, (2*yy+i*xx)%256, ((xx//8 ^ yy//5)*(11+i))%256), axis=-1)
    return Image.fromarray(rgb.astype(np.uint8))

def evaluate(model, reference, inputs, prototype_vectors):
    out = []
    for torch_out, x in zip(reference, inputs):
        started = time.perf_counter()
        v = model.predict({"pixel_values": x.numpy()})["embedding"][0]
        if v.shape != (768,) or not np.isfinite(v).all() or np.linalg.norm(v) < 1e-5:
            raise ValueError("Bad embedding")
        ref = torch_out[0].numpy()
        p, q = (ref @ prototype_vectors.T), (v @ prototype_vectors.T)
        out.append({"cosine": float(np.dot(v, ref)/(np.linalg.norm(v)*np.linalg.norm(ref))),
                    "maxAbsoluteDelta": float(np.max(np.abs(v-ref))),
                    "prototypeRankTop1Match": bool(p.argmax() == q.argmax()),
                    "prototypeScoreMaxAbsoluteDelta": float(np.max(np.abs(p-q))),
                    "wallMillisecondsIncludingPython": (time.perf_counter()-started)*1000})
    return out

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--assets", required=True, type=Path)
    parser.add_argument("--taxonomy", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--skip-int8", action="store_true")
    parser.add_argument("--reuse-fp16", action="store_true")
    parser.add_argument("--mixed-diagnostic", action="store_true",
                        help="Also test weight INT8 on internal transformer linears only; not a locked device candidate.")
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    for rel, digest in CHECKS.items():
        if sha(args.assets / rel) != digest:
            raise ValueError("Unexpected upstream SHA-256: " + rel)
    torch.set_num_threads(3)
    cfg = json.loads((args.assets/"open_clip_config.json").read_text())
    tmpcfg = args.out / "Marqo-FashionSigLIP-Pinned.json"
    write(tmpcfg, cfg["model_cfg"])
    open_clip.add_model_config(tmpcfg)
    # First create the untouched upstream reference (no export substitutions).
    net = open_clip.create_model("Marqo-FashionSigLIP-Pinned").eval()
    net.load_state_dict(load_file(args.assets/"open_clip_model.safetensors"), strict=True)
    tokenizer = HFTokenizer(str(args.assets/"tokenizer"), context_length=64, clean="canonicalize",
                            local_files_only=True, trust_remote_code=False)
    transform = open_clip.image_transform(224, is_train=False, **cfg["preprocess_cfg"])
    inputs = [transform(synth(i))[None] for i in range(8)]
    encoder = Vision(net.visual).eval()
    entries, groups = [], taxonomy(args.taxonomy)
    with torch.inference_mode():
        reference = [net.encode_image(x, normalize=True) for x in inputs]
        for group, labels in groups[0].items():
            for label, term in labels.items():
                prompts = [template.format(term) for template in groups[1][group]]
                prompt_vectors = net.encode_text(tokenizer(prompts), normalize=True)
                v = torch.nn.functional.normalize(prompt_vectors.mean(dim=0), dim=0).tolist()
                entries.append({"group": group, "label": label, "vector": v, "prompts": prompts})
    vectors = np.array([e["vector"] for e in entries], np.float32)
    if vectors.shape[1] != 768 or not np.isfinite(vectors).all():
        raise ValueError("bad text vectors")
    write(args.out/"MarqoFashionSigLIP-prototypes.json", {
        "modelVersion":"marqo-fashionSigLIP-c56244c", "preprocessing":"marqo-squash-bicubic-normalized-r1",
        "version":1,"taxonomy":"WearThis v3 prompts", "taxonomySHA256":sha(args.taxonomy), "dimension":768,"entries":entries})
    logit_scale = float(net.logit_scale.exp().item())
    logit_bias = float(net.logit_bias.item())
    write(args.out/"MarqoFashionSigLIP-contract.json", {
        "modelVersion":"marqo-fashionSigLIP-c56244c", "license":"Apache-2.0 (Marqo model card)",
        "weights":CHECKS,"input":{"name":"pixel_values","shape":[1,3,224,224],"dtype":"float32","space":"RGB","resize":"bicubic antialias squash, no crop",
        "scale":"divide uint8 by 255, subtract [0.5,0.5,0.5], divide by [0.5,0.5,0.5]"},
        "output":{"name":"embedding","shape":[1,768],"dtype":"float32","normalization":"L2 inside encoder wrapper"},
        "text":{"contextLength":64,"tokenizer":"timm/ViT-B-16-SigLIP 41f5757, HFTokenizer canonicalize",
        "prototypes":"L2 each prompt, mean by WearThis v3 taxon, L2 again"},
        "score":{"ranking":"unit-vector dot (cosine)","trainedSigLIPLogit":"exp(logit_scale) * cosine + logit_bias",
        "expLogitScale":logit_scale,"logitBias":logit_bias,"calibration":"No WearThis abstention threshold is approved or transferred."},
        "syntheticFixture":{"pixelRGB":[73,127,191],"size":[224,224],"expectedEmbedding":reference[0][0].tolist()}
    })
    path = args.out/"MarqoFashionSigLIP-FP16.mlpackage"
    report = {"scope":"macOS Core ML CPU_ONLY / generated non-private inputs; not physical timing or garment quality"}
    if args.reuse_fp16:
        fp16 = ct.models.MLModel(str(path), compute_units=ct.ComputeUnit.CPU_ONLY)
    else:
        # Disable fused attention for TorchScript export; mathematical parity
        # of this adjustment is checked against the untouched reference.
        torch.backends.mha.set_fastpath_enabled(False)
        for module in encoder.modules():
            if hasattr(module, "fused_attn"):
                module.fused_attn = False
        with torch.no_grad():
            trace = torch.jit.trace(encoder, (inputs[0],), check_trace=False).eval()
            parity = max(float(torch.max(torch.abs(trace(x)-r))) for x,r in zip(inputs,reference))
        report["exportTraceMaxAbsoluteDelta"] = parity
        if not np.isfinite(parity) or parity > 1e-4:
            raise ValueError(f"TorchScript mismatch: {parity}")
        fp16 = ct.convert(trace, inputs=[ct.TensorType(name="pixel_values", shape=(1,3,224,224),dtype=np.float32)],
                          outputs=[ct.TensorType(name="embedding",dtype=np.float32)], convert_to="mlprogram",
                          compute_precision=ct.precision.FLOAT16, minimum_deployment_target=ct.target.iOS17,
                          compute_units=ct.ComputeUnit.CPU_ONLY)
        fp16.save(str(path))
    report["fp16"] = evaluate(fp16, reference, inputs, vectors)
    write(args.out/"marqo-parity.json", report)
    if not args.skip_int8:
        qconfig = ct.optimize.coreml.OptimizationConfig(global_config=ct.optimize.coreml.OpLinearQuantizerConfig(
            mode="linear_symmetric",dtype="int8",granularity="per_channel",weight_threshold=4096))
        int8 = ct.optimize.coreml.linear_quantize_weights(fp16, config=qconfig)
        int8path = args.out/"MarqoFashionSigLIP-INT8Weights.mlpackage"
        int8.save(str(int8path))
        cpu = ct.models.MLModel(str(int8path), compute_units=ct.ComputeUnit.CPU_ONLY)
        report["int8WeightOnly"] = evaluate(cpu, reference, inputs, vectors)
    if args.mixed_diagnostic:
        # Keep the patch stem, early and late transformer boundaries and pooled
        # attention head in FP16. This is a desktop diagnostic, not model selection.
        qc = ct.optimize.coreml.OpLinearQuantizerConfig(mode="linear_symmetric",dtype="int8",
                                                       granularity="per_channel",weight_threshold=4096)
        config = ct.optimize.coreml.OptimizationConfig(op_type_configs={"linear": qc})
        fp16_spec = fp16.get_spec().mlProgram
        linears = [op.outputs[0].name for fn in fp16_spec.functions.values()
                   for block in fn.block_specializations.values() for op in block.operations if op.type == "linear"]
        if len(linears) != 52:
            raise ValueError(f"Unexpected MIL linear layout: {len(linears)}")
        for name in linears[:8] + linears[-8:]:
            config.set_op_name(name, None)
        mixed = ct.optimize.coreml.linear_quantize_weights(fp16, config=config)
        mixedpath = args.out/"MarqoFashionSigLIP-INT8MixedDiagnostic.mlpackage"
        mixed.save(str(mixedpath))
        cpu = ct.models.MLModel(str(mixedpath), compute_units=ct.ComputeUnit.CPU_ONLY)
        report["int8MixedDiagnostic"] = evaluate(cpu, reference, inputs, vectors)
        report["int8MixedDiagnosticPackageFiles"] = [{"path":str(f.relative_to(mixedpath)),"bytes":f.stat().st_size,"sha256":sha(f)}
                                                for f in sorted(mixedpath.rglob("*")) if f.is_file()]
    for key, path in [("fp16",path),("int8Weights",args.out/"MarqoFashionSigLIP-INT8Weights.mlpackage")]:
        if path.exists():
            report[key+"PackageFiles"] = [{"path":str(f.relative_to(path)),"bytes":f.stat().st_size,"sha256":sha(f)}
                                           for f in sorted(path.rglob("*")) if f.is_file()]
    write(args.out/"marqo-parity.json", report)

if __name__ == "__main__":
    main()
