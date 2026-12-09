#!/usr/bin/env python3
"""Compare typed JSONL tensors without silently dropping missing or extra keys."""
import argparse
import json
import math
from pathlib import Path


def compare(expected, received, where="", tolerance=1e-6):
    if isinstance(expected, bool) or isinstance(received, bool):
        if type(expected) != type(received) or expected != received:
            raise AssertionError(f"{where}: {expected!r} != {received!r}")
        return 0.0, 0
    if isinstance(expected, (int, float)) and isinstance(received, (int, float)):
        if not math.isfinite(expected) or not math.isfinite(received):
            raise AssertionError(f"{where}: nonfinite numeric value")
        distance = abs(expected - received)
        if distance > tolerance:
            raise AssertionError(f"{where}: |{expected!r} - {received!r}| = {distance!r} > {tolerance}")
        return distance, 1
    if type(expected) != type(received):
        raise AssertionError(f"{where}: mismatched types {type(expected).__name__} and {type(received).__name__}")
    children = []
    if isinstance(expected, dict):
        if expected.keys() != received.keys():
            raise AssertionError(f"{where}: missing keys {expected.keys()-received.keys()}, unexpected {received.keys()-expected.keys()}")
        children = [compare(expected[k], received[k], f"{where}/{k}", tolerance) for k in sorted(expected)]
    elif isinstance(expected, list):
        if len(expected) != len(received):
            raise AssertionError(f"{where}: shape mismatch {len(expected)} vs {len(received)}")
        children = [compare(e, a, f"{where}/{i}", tolerance) for i, (e, a) in enumerate(zip(expected, received))]
    elif expected != received:
        raise AssertionError(f"{where}: {expected!r} != {received!r}")
    return max((dist for dist, _ in children), default=0.0), sum(count for _, count in children)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("python_jsonl", type=Path)
    parser.add_argument("swift_jsonl", type=Path)
    parser.add_argument("--tolerance", type=float, default=1e-6)
    parser.add_argument("--receipt", type=Path)
    args = parser.parse_args()
    if not math.isfinite(args.tolerance) or args.tolerance < 0:
        parser.error("--tolerance must be finite and nonnegative")
    expected = [json.loads(x) for x in args.python_jsonl.read_text().splitlines() if x.strip()]
    received = [json.loads(x) for x in args.swift_jsonl.read_text().splitlines() if x.strip()]
    if not expected:
        raise SystemExit("Empty fixture does not establish parity")
    maximum, count = compare(expected, received, tolerance=args.tolerance)
    if not count:
        raise SystemExit("Fixture contains no numeric values")
    payload = {"records": len(expected), "numeric_values_compared": count,
               "max_absolute_delta": maximum, "tolerance": args.tolerance}
    if args.receipt:
        args.receipt.write_text(json.dumps(payload, indent=2) + "\n")
    print(json.dumps(payload))


if __name__ == "__main__":
    main()
