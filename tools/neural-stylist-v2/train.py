"""Reproducible, offline four-arm ablation over a versioned encoded dataset."""
from __future__ import annotations

import argparse
from collections import Counter, defaultdict
from dataclasses import dataclass
import hashlib
import json
import math
from pathlib import Path
import random
import statistics
import time

import torch

from model import ARMS, OutfitRanker, preference_objective
from corpus_integrity import assert_partition_integrity, assert_stage_integrity

FEEDS = ("visual", "metadata", "mask", "context", "relation", "visual_present")
FIT_SPLITS = {"train", "validation"}
ASSESSMENT_SPLITS = {"test", "historical_test", "test_historical", "historical", "regression"}
ALLOWED_SPLITS = FIT_SPLITS | ASSESSMENT_SPLITS | {"diagnostic", "excluded"}


def read_rows(p):
    text = Path(p).read_text(encoding="utf-8")
    if text.lstrip().startswith("["):
        return json.loads(text)
    return [json.loads(row) for row in text.splitlines() if row.strip()]


def canonical(value):
    return json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(",", ":"), allow_nan=False)


def parse_dimensions(schema):
    vals = schema["dimensions"]
    return tuple(v if isinstance(v, str) else v.get("id", v.get("name")) for v in vals)


def role_indices(schema):
    if "role_metadata_indices" in schema:
        return tuple(schema["role_metadata_indices"])
    if "metadata_role_indices" in schema:
        return tuple(schema["metadata_role_indices"])
    from features import feature_names
    return tuple(i for i, n in enumerate(feature_names(schema["item_fields"])) if n.startswith(("role=", "role@")))


def check_partitions(records):
    """Reject sharing of group, garment identity, or explicit visual hash across fit splits."""
    seen_ids, groups, garments, hashes = set(), {}, {}, {}
    skipped = ASSESSMENT_SPLITS - {"test"}
    guard = FIT_SPLITS | {"test"}

    def claim(mapping, k, split, desc):
        if k is None or k == "":
            return
        if k in mapping and mapping[k] != split:
            raise ValueError(f"{desc} {k} appears in both {mapping[k]} and {split}")
        mapping[k] = split

    def items(row):
        for side in ("a", "b"):
            data = row.get(side, [])
            if isinstance(data, dict):
                data = data.get("items", [])
            yield from data

    historical_overlap = set()
    for r in records:
        identifier, split, grp = r["id"], r["split"], r.get("group")
        if identifier in seen_ids:
            raise ValueError(f"duplicate record {identifier}")
        if split not in ALLOWED_SPLITS:
            raise ValueError(f"unsupported partition {split}")
        if not grp:
            raise ValueError(f"record {identifier} is missing a source group")
        seen_ids.add(identifier)
        if split not in guard:
            continue
        claim(groups, grp, split, "source group")
        for item in items(r):
            claim(garments, item.get("id"), split, "garment")
            claim(hashes, item.get("photo_sha256", item.get("sha256")), split, "image SHA-256")
            claim(hashes, item.get("embedding_input_sha256"), split, "encoder input SHA-256")
    for r in records:
        if r["split"] in skipped:
            for item in items(r):
                identifier = item.get("id")
                visual = item.get("photo_sha256", item.get("sha256"))
                if (groups.get(r.get("group")) in FIT_SPLITS or garments.get(identifier) in FIT_SPLITS
                        or hashes.get(visual) in FIT_SPLITS or hashes.get(item.get("embedding_input_sha256")) in FIT_SPLITS):
                    historical_overlap.add(r["id"])
    if historical_overlap:
        raise ValueError(f"historical assessment overlaps training or validation: {sorted(historical_overlap)[:8]}")
    return {"guarded_groups": len(groups), "guarded_garments": len(garments), "guarded_hashes": len(hashes),
            **assert_partition_integrity(records)}


def targets_for(row, dims):
    src = row.get("targets") or {}
    dimensions = src.get("dimensions") or {}
    unknown = set(dimensions) - set(dims)
    if unknown:
        raise ValueError(f"{row.get('id')}: unknown target dimensions: {sorted(unknown)}")
    labels, present, weights = [], [], []
    for value in (src.get("overall"), *(dimensions.get(k) for k in dims)):
        weight = 1.0
        if isinstance(value, dict):
            weight = float(value.get("weight", value.get("reliability", 1.0)))
            if value.get("uncertain") or value.get("status") == "uncertain":
                value = None
            else:
                value = value.get("preference", value.get("value"))
        if value in ("uncertain", "unknown", "abstain"):
            value = None
        if value == "A":
            value = 1.0
        elif value == "B":
            value = 0.0
        elif value == "tie":
            value = .5
        if value is not None and (isinstance(value, bool) or value not in (0, .5, 1)):
            raise ValueError(f"{row.get('id')}: invalid pairwise target {value!r}")
        if not math.isfinite(weight) or not 0 < weight <= 1:
            raise ValueError(f"{row.get('id')}: invalid weight {weight!r}")
        labels.append(.5 if value is None else float(value))
        present.append(value is not None)
        weights.append(weight if value is not None else 0)
    return labels, present, weights


@dataclass
class Batch:
    a: tuple
    b: tuple
    y: torch.Tensor
    mask: torch.Tensor
    weight: torch.Tensor

    def select(self, idx):
        if not torch.is_tensor(idx):
            idx = torch.tensor(idx, dtype=torch.long, device=self.y.device)
        return Batch(tuple(v[idx] for v in self.a), tuple(v[idx] for v in self.b), self.y[idx], self.mask[idx], self.weight[idx])

    def to(self, device):
        return Batch(tuple(v.to(device) for v in self.a), tuple(v.to(device) for v in self.b), self.y.to(device), self.mask.to(device), self.weight.to(device))

    def __len__(self):
        return len(self.y)


def build_batches(records, schema, encode):
    partitions, details = defaultdict(list), defaultdict(list)
    dims = parse_dimensions(schema)
    if len(dims) != 12 or len(set(dims)) != 12:
        raise ValueError("This runner expects the twelve distinct styling objectives")
    for row in records:
        if row["split"] in ("diagnostic", "excluded"):
            continue
        y, mask, weights = targets_for(row, dims)
        if not any(mask):
            continue
        encoded = encode(row, schema)
        partitions[row["split"]].append((encoded, y, mask, weights))
        details[row["split"]].append({
            "id": row["id"], "group": row["group"], "modality": row.get("modality", "unspecified"),
            "visual_complete": all(
                all(not bool(v) or bool(p) for v, p in zip(encoded[q]["mask"], encoded[q]["visual_present"]))
                for q in ("a", "b")
            ),
        })
    output = {}
    for split, rows in partitions.items():
        sides = []
        for side in ("a", "b"):
            packed = tuple(torch.as_tensor([r[0][side][k] for r in rows], dtype=torch.float32) for k in FEEDS)
            if not all(torch.isfinite(v).all() for v in packed):
                raise ValueError(f"nonfinite tensors in {split}")
            sides.append(packed)
        output[split] = Batch(*sides, torch.tensor([r[1] for r in rows]),
                              torch.tensor([r[2] for r in rows]), torch.tensor([r[3] for r in rows]))
    return output, details


def forward(batch, model, auxiliary_weight):
    a, b = model(*batch.a), model(*batch.b)
    total, heads, coverage = preference_objective(a, b, batch.y, batch.mask, auxiliary_weight=auxiliary_weight, weights=batch.weight)
    return total, heads, coverage, a - b


def evaluate(model, batch, names, auxiliary_weight):
    model.eval()
    with torch.inference_mode():
        total, heads, coverage, margins = forward(batch, model, auxiliary_weight)
    output = dict(loss=float(total.cpu()), rows=len(batch), heads={})
    coverage = coverage.cpu().tolist()
    heads = heads.cpu().tolist()
    margins, y, mask = margins.cpu(), batch.y.cpu(), batch.mask.cpu()
    for i, n in enumerate(names):
        strong = mask[:, i] & (y[:, i] != .5)
        ties = mask[:, i] & (y[:, i] == .5)
        scores = margins[:, i]
        definite = scores.abs() > 1e-7
        output["heads"][n] = {
            "coverage": int(coverage[i]), "decisive": int(strong.sum()), "explicit_ties": int(ties.sum()),
            "right_decisive": int((strong & definite & ((scores > 0) == (y[:, i] > .5))).sum()),
            "predicted_exact_ties_on_decisive": int((strong & ~definite).sum()),
            "explicit_ties_within_logit_0_2": int((ties & (scores.abs() <= .2)).sum()),
            "normalized_bce": heads[i] if coverage[i] else None,
        }
    return output


def source_feature_indices(schema):
    from features import feature_names
    return tuple(i for i, n in enumerate(feature_names(schema["item_fields"]))
                 if n.startswith(("provenance_kind=", "provenance_kind@", "reliability@")) or n == "reliability")


def selection_loss(report, objective="overall", min_dimension_labels=10):
    heads = report["heads"]
    primary = heads["overall"]["normalized_bce"]
    if objective == "overall" or primary is None:
        return primary
    eligible = [entry["normalized_bce"] for name, entry in heads.items()
                if name != "overall" and entry["coverage"] >= min_dimension_labels
                and entry["normalized_bce"] is not None]
    # Overall ranking and the macro auxiliary result have equal weight.
    return (primary + sum(eligible) / len(eligible)) / 2 if eligible else primary


def config_for(arm, built, schema, mask_source_features=True, hidden=24):
    vis, meta, mask, ctx, rel, pre = built.a
    return dict(arm=arm, metadata_width=meta.shape[-1], context_width=ctx.shape[-1],
                relation_width=rel.shape[-1], output_width=1 + len(parse_dimensions(schema)),
                visual_width=vis.shape[-1], role_indices=role_indices(schema), hidden=hidden,
                ignored_metadata_indices=source_feature_indices(schema) if mask_source_features else ())


def fully_visual_subset(batch, details, *, require_overall=False):
    if batch is None:
        return None
    if len(batch) != len(details):
        raise ValueError("visual cohort receipt does not match encoded batch")
    indices = [i for i, row in enumerate(details) if row["visual_complete"]]
    if not indices:
        return None
    selected = batch.select(indices)
    if require_overall and not bool(selected.mask[:, 0].any()):
        return None
    return selected


def training_sizes(total, fractions):
    return sorted({max(1, min(total, int(round(total * f)))) for f in fractions} | {total})


def fit(config, data, validation, names, args, device, seed, initial_state=None):
    torch.manual_seed(seed)
    model = OutfitRanker(**config).to(device)
    if initial_state is not None:
        model.load_state_dict(initial_state, strict=True)
    opt = torch.optim.AdamW(model.parameters(), lr=args.lr, weight_decay=args.weight_decay)
    scores, best_state, best = [], None, float("inf")
    data = data.to(device)
    validation = validation.to(device) if validation is not None else None
    objective = getattr(args, "validation_objective", "overall")
    label_floor = getattr(args, "min_dimension_labels", 10)
    fit_clock = time.perf_counter()
    for epoch in range(1, args.epochs + 1):
        order = list(range(len(data)))
        random.Random(seed * 100003 + epoch).shuffle(order)
        model.train()
        train_loss, update_count = 0.0, 0
        for offset in range(0, len(order), args.batch_size):
            selected = data.select(order[offset:offset + args.batch_size])
            opt.zero_grad(set_to_none=True)
            tot, _, _, _ = forward(selected, model, args.auxiliary_weight)
            if not bool(torch.isfinite(tot)):
                raise ArithmeticError("nonfinite training loss")
            tot.backward()
            torch.nn.utils.clip_grad_norm_(model.parameters(), 1)
            opt.step()
            update_count += 1
            train_loss += float(tot.detach().cpu())
        row = dict(epoch=epoch, mean_minibatch_objective=train_loss / max(1, update_count))
        if validation is not None:
            v = evaluate(model, validation, names, args.auxiliary_weight)
            val = selection_loss(v, objective, label_floor)
            row.update(validation_overall_bce=v["heads"]["overall"]["normalized_bce"],
                       validation_objective=v["loss"], validation_selection_loss=val)
            if val is not None and val < best - 1e-5:
                best, best_epoch = val, epoch
                best_state = {k: v.detach().cpu().clone() for k, v in model.state_dict().items()}
            elif best_state is not None and epoch - best_epoch >= args.patience:
                scores.append(row)
                break
        scores.append(row)

    selected_on = f"validation_{objective}_bce" if best_state is not None else None
    if best_state is None:
        best_epoch = scores[-1]["epoch"]
        best_state = {k: v.detach().cpu().clone() for k, v in model.state_dict().items()}
    model.load_state_dict(best_state)
    return model, best_state, {
        "parameters": sum(p.numel() for p in model.parameters()),
        "train_rows": len(data), "epochs_executed": len(scores), "checkpoint_epoch": best_epoch,
        "selection_metric": selected_on, "curve": scores,
        "duration_s": round(time.perf_counter() - fit_clock, 4),
        "train": evaluate(model, data, names, args.auxiliary_weight),
        "validation": evaluate(model, validation, names, args.auxiliary_weight) if validation is not None else None,
    }


def _sync(device):
    if device == "mps":
        torch.mps.synchronize()


def device_bench(config, state, sample, args):
    results = {}
    for device in ("cpu", "mps"):
        if device == "mps" and not torch.backends.mps.is_available():
            results[device] = {"available": False}
            continue
        try:
            model = OutfitRanker(**config).to(device)
            model.load_state_dict(state)
            data = sample.to(device)
            model.eval()
            inference, training = [], []
            with torch.inference_mode():
                for j in range(18):
                    _sync(device)
                    t = time.perf_counter()
                    model(*data.a)
                    _sync(device)
                    if j >= 3:
                        inference.append(1000 * (time.perf_counter() - t))
            model.train()
            opt = torch.optim.AdamW(model.parameters(), lr=args.lr)
            for j in range(8):
                _sync(device)
                t = time.perf_counter()
                opt.zero_grad(set_to_none=True)
                objective, _, _, _ = forward(data, model, args.auxiliary_weight)
                objective.backward()
                opt.step()
                _sync(device)
                if j >= 2:
                    training.append(1000 * (time.perf_counter() - t))
            results[device] = {
                "available": True, "batch_rows": len(sample),
                "warm_inference_median_ms": statistics.median(inference),
                "warm_train_step_median_ms": statistics.median(training),
                "inference_n": len(inference), "train_steps_n": len(training),
            }
        except (RuntimeError, NotImplementedError) as exc:
            results[device] = {"available": True, "ran": False, "error": str(exc)}
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dataset", required=True, action="append", type=Path, help="repeat for normalized JSON/JSONL inputs")
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--schema", type=Path)
    parser.add_argument("--hidden", type=int, choices=(24, 64, 128, 256), default=24)
    parser.add_argument("--validation-objective", choices=("overall", "macro"), default="overall")
    parser.add_argument("--min-dimension-labels", type=int, default=10)
    parser.add_argument("--epochs", type=int, default=80)
    parser.add_argument("--patience", type=int, default=10)
    parser.add_argument("--batch-size", type=int, default=24)
    parser.add_argument("--lr", type=float, default=.001)
    parser.add_argument("--weight-decay", type=float, default=.04)
    parser.add_argument("--auxiliary-weight", type=float, default=.30)
    parser.add_argument("--fractions", type=float, nargs="+", default=[.25, .50, 1])
    parser.add_argument("--seeds", type=int, nargs="+", default=[23, 71])
    parser.add_argument("--arms", nargs="+", choices=ARMS, default=ARMS)
    parser.add_argument("--device", choices=("cpu", "mps"), default="cpu")
    parser.add_argument("--allow-unvalidated-training", action="store_true")
    parser.add_argument("--validation-group", action="append", default=[], help="predeclared whole training source cohort to reserve solely for validation")
    parser.add_argument("--benchmark-devices", action="store_true")
    parser.add_argument("--pretrain-dataset", type=Path, action="append", default=[], help="Explicit metadata-only training corpus; separate from visual fitting and evaluation.")
    parser.add_argument("--pretrain-epochs", type=int, default=20)
    parser.add_argument("--include-source-features", action="store_true", help="Diagnostic ablation only; allow source/reliability tokens in the scoring model.")
    args = parser.parse_args()
    if args.min_dimension_labels < 1:
        parser.error("minimum dimension coverage must be positive")
    if args.epochs < 1 or args.batch_size < 1 or args.patience < 1 or not all(0 < v <= 1 for v in args.fractions):
        parser.error("epochs, patience and batch size must be positive; fractions must lie in (0, 1]")
    torch.set_num_threads(2)
    torch.use_deterministic_algorithms(True, warn_only=True)
    from features import encode, load_schema
    schema = load_schema(args.schema) if args.schema else load_schema()
    dims = parse_dimensions(schema)
    names = ("overall", *dims)
    records = [r for f in args.dataset for r in read_rows(f)]
    for group in args.validation_group:
        matches = [r for r in records if r["group"] == group]
        if not matches or any(r["split"] != "train" for r in matches):
            parser.error(f"validation cohort {group!r} must be a nonempty whole training source")
        for r in matches:
            r["split"] = "validation"
    pretrain = [r for f in args.pretrain_dataset for r in read_rows(f)]
    for r in pretrain:
        if r["split"] not in ("train", "diagnostic") or r["modality"] != "metadata_only":
            parser.error("Pretraining accepts only explicit metadata-only train/diagnostic rows")
        if any("embedding" in i for i in r["a"] + r["b"]):
            parser.error("Metadata pretraining cannot contain visual vectors")
        r["split"] = "train"
    if args.pretrain_epochs < 1:
        parser.error("pretrain-epochs must be positive")
    split_guard = check_partitions(records + pretrain)
    # Keep staged cohorts disjoint, including garment IDs, even though both are fit data.
    from itertools import chain
    pre_ids = {i["id"] for r in pretrain for i in chain(r["a"], r["b"])}
    fit_ids = {i["id"] for r in records for i in chain(r["a"], r["b"])}
    if pre_ids & fit_ids:
        parser.error("Pretraining garment identities overlap the main corpus")
    assert_stage_integrity(pretrain, records)
    from corpus_review import review_training
    ignored = () if args.include_source_features else source_feature_indices(schema)
    pretrain, pre_receipt = review_training(pretrain, schema, encode, ignored_metadata_indices=ignored)
    records, fit_receipt = review_training(records, schema, encode, ignored_metadata_indices=ignored)
    pre_batches, _ = build_batches(pretrain, schema, encode)
    if pretrain and "train" not in pre_batches:
        parser.error("No supervised pretraining rows")
    data, details = build_batches(records, schema, encode)
    if "train" not in data:
        parser.error("no actual supervised training rows")
    validation = data.get("validation")
    if validation is not None and not bool(validation.mask[:, 0].any()):
        validation = None
    if validation is None and not args.allow_unvalidated_training:
        parser.error("no leakage-safe validation with ranking targets; use --allow-unvalidated-training only for diagnostic artifacts")
    args.out.mkdir(parents=True, exist_ok=True)
    report = {
        "input_sha256": {f.name: hashlib.sha256(f.read_bytes()).hexdigest() for f in args.dataset},
        "torch_version": torch.__version__, "device": args.device, "dimensions": list(dims),
        "partitions": dict(Counter(r["split"] for r in records)),
        "supervised_partitions": {k: len(v) for k, v in data.items()}, "split_guard": split_guard,
        "role_feature_indices": list(role_indices(schema)),
        "ignored_metadata_indices": list(ignored),
        "presence": {k: dict(Counter(r["modality"] for r in v)) for k, v in details.items()},
        "fully_visual_rows": {k: sum(r["visual_complete"] for r in v) for k, v in details.items()},
        "selection": f"validation {args.validation_objective} BCE, full train size only; no assessments consulted" if validation else "no checkpoint selected; last epoch diagnostic only",
        "learning_size_note": "Nested train-row prefixes with fixed partitions; correlated rows do not constitute independent new data.",
        "hyperparameters": {k: v for k, v in vars(args).items() if k not in ("dataset", "pretrain_dataset", "schema", "out")},
        "corpus_review": {"main": fit_receipt, "pretraining": pre_receipt},
        "pretraining": [],
        "pretraining_input_sha256": {str(f): hashlib.sha256(f.read_bytes()).hexdigest() for f in args.pretrain_dataset},
        "runs": [],
    }
    complete = []
    visual_train = fully_visual_subset(data["train"], details["train"], require_overall=True)
    visual_validation = fully_visual_subset(validation, details.get("validation", []), require_overall=True)
    common_validation = visual_validation if visual_train is not None and visual_validation is not None else validation
    select_visual_models = visual_train is not None and visual_validation is not None
    report["selection_cohort"] = "fully_visual_validation" if select_visual_models else "metadata_validation_only"
    report["skipped_arms"] = []
    for arm in args.arms:
        if arm == "marqo_relational" and visual_train is None:
            report["skipped_arms"].append({"arm": arm, "reason": "no fully visual supervised training cohort"})
            continue
        arm_train = visual_train if arm == "marqo_relational" else data["train"]
        arm_validation = common_validation
        if arm in ("marqo_relational", "hybrid_relational") and not select_visual_models:
            arm_validation = None
        sizes = training_sizes(len(arm_train), args.fractions)
        config = config_for(arm, arm_train, schema, mask_source_features=not args.include_source_features, hidden=args.hidden)
        for seed in args.seeds:
            indices = list(range(len(arm_train)))
            random.Random(seed).shuffle(indices)
            initial_state = None
            if pretrain and arm != "marqo_relational":
                from copy import copy
                pre_args = copy(args)
                pre_args.epochs = args.pretrain_epochs
                # No selection using the downstream holdout during pretraining.
                _, initial_state, pre_stats = fit(config, pre_batches["train"], None, names, pre_args, args.device, seed)
                report["pretraining"].append(dict(arm=arm, seed=seed, **pre_stats))
            for size in sizes:
                model, state, stats = fit(config, arm_train.select(indices[:size]), arm_validation, names, args, args.device, seed, initial_state)
                key = f"{arm}-n{size}-s{seed}" + (f"-h{args.hidden}" if args.hidden != 24 else "")
                row = dict(id=key, arm=arm, seed=seed,
                           training_cohort="fully_visual" if arm == "marqo_relational" else "all_supervised",
                           visual_selection_eligible=select_visual_models, **stats)
                report["runs"].append(row)
                if size == sizes[-1]:
                    torch.save({"model_spec": config, "state_dict": state, "head_names": names, "schema_sha256": hashlib.sha256(canonical(schema).encode()).hexdigest(), "diagnostic": arm_validation is None}, args.out / (key + ".pt"))
                    complete.append((row, config, state))
                print(f"{key} train={size} epoch={stats['checkpoint_epoch']}", flush=True)

    # Freeze all variants and select on validation before checking any assessment.
    selected = None
    if validation is not None:
        pool = [x for x in complete if x[0]["validation"] is not None]
        if not select_visual_models:
            pool = [x for x in pool if x[0]["arm"] in ("metadata_linear", "metadata_relational")]
            report["selection_limit"] = "Visual train/validation cohorts with overall supervision are required for visual model selection."
        if pool:
            selected = min(pool, key=lambda x: (
                selection_loss(x[0]["validation"], args.validation_objective, args.min_dimension_labels), x[0]["id"]
            ))
        report["selected_checkpoint"] = selected[0]["id"] + ".pt" if selected else None
    else:
        report["selected_checkpoint"] = None

    for row, config, state in complete:
        model = OutfitRanker(**config)
        model.load_state_dict(state)
        row["assessments"] = {}
        for split in sorted(set(data) & ASSESSMENT_SPLITS):
            row["assessments"][split] = evaluate(model, data[split], names, args.auxiliary_weight)
            # Same rows for every arm: helps show when a comparison contains no visual input.
            indices = [i for i, q in enumerate(details[split]) if q["visual_complete"]]
            if indices:
                row["assessments"][split + "_fully_visual"] = evaluate(model, data[split].select(indices), names, args.auxiliary_weight)
    if args.benchmark_devices and complete:
        pick = selected or next((x for x in complete if x[0]["arm"] == "hybrid_relational"), complete[0])
        report["device_benchmark"] = device_bench(pick[1], pick[2], data["train"].select(list(range(min(16, len(data["train"]))))), args)
    report["fresh_independent_evaluation_claim"] = False
    (args.out / "metrics.json").write_text(json.dumps(report, indent=2, ensure_ascii=False, allow_nan=False) + "\n", encoding="utf-8")
    print(json.dumps({k: report[k] for k in ("supervised_partitions", "selected_checkpoint", "skipped_arms", "fresh_independent_evaluation_claim")}, indent=2))
    if not complete:
        raise SystemExit("No requested arm has the required training inputs; see metrics.json")


if __name__ == "__main__":
    main()
