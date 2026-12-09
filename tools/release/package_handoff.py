#!/usr/bin/env python3
"""Package reviewed release evidence from a single Git revision, never from app storage."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

FIXED = {
    "docs/MASTER_FEATURE_REGISTRY.md", "docs/PRODUCT_COMPLETION_BACKLOG.md",
    "docs/VALIDATION_COVERAGE_MATRIX.md", "docs/FEATURE_FLAG_MATRIX.md",
    "docs/pfie/PFIE2_RUNTIME_COVERAGE.md", "docs/pfie/PFIE_VERIFIED_EVIDENCE_AUDIT.md",
    "docs/pfie/FASHION_KNOWLEDGE_INTEGRATION_REPORT.md", "docs/pfie/FASHION_REFINER_DIAGNOSTICS.md",
    "docs/pfie/TIMELESS_INTEGRATION_REPORT.md", "docs/pfie/TAXONOMY_RUNTIME_MAPPING_REPORT.md",
    "docs/pfie/PFIE_TAXONOMY_INTEGRATION_REPORT.md", "docs/taxonomy/PHYSICAL_DEVICE_VALIDATION_REPORT.md",
}
RELEASE_REPORTS = {
    "LOCAL_REMOTE_RECONCILIATION.md", "CURRENT_BUILD_IDENTITY.json", "PRODUCT_COMPLETION_STATUS.json",
    "COMPLETE_FEATURE_INVENTORY.md", "KNOWN_ISSUES.md", "REMAINING_BLOCKERS.md",
    "PHYSICAL_ACCEPTANCE.md", "NATIVE_REGRESSION.md", "SCREENSHOT_INDEX.md",
}
SENSITIVE = re.compile(rb"AIza[A-Za-z0-9_-]{30,}|gh[pousr]_[A-Za-z0-9_]{25,}|"
                       rb"-----BEGIN (?:[A-Z ]+ )?PRIVATE KEY-----|"
                       rb"sk-(?:proj-)?[A-Za-z0-9_-]{36,}|/Users/|00008110-[0-9a-f]{16}", re.I)


def git(*args):
    return subprocess.check_output(["git", *args])


def write(zip_file, name, content):
    entry = ZipInfo(name, (2026, 12, 9, 0, 0, 0))
    entry.compress_type = ZIP_DEFLATED
    entry.external_attr = 0o600 << 16
    zip_file.writestr(entry, content)


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("revision")
    cli.add_argument("output", type=Path)
    cli.add_argument("--screenshots", type=Path, help="directory with individually reviewed synthetic-store QA captures")
    opt = cli.parse_args()
    sha = git("rev-parse", "--verify", opt.revision + "^{commit}").decode().strip()
    files = set(git("ls-tree", "-r", "--name-only", sha).decode().splitlines())
    accepted = sorted((FIXED | {"docs/release/" + item for item in RELEASE_REPORTS}) & files)
    evidence = {item: git("show", sha + ":" + item) for item in accepted}
    for path, content in evidence.items():
        if len(content) > 400_000 or SENSITIVE.search(content):
            raise SystemExit("Evidence requires manual sanitation: " + path)
    if opt.screenshots:
        names = {"01-Today-Light.png", "02-Today-Dark.png", "03-Compare-Dark.png",
                 "04-Wardrobe-Light.png", "05-Wear-Journal-Light.png"}
        for name in sorted(names):
            candidate = opt.screenshots / name
            if not candidate.exists():
                continue
            if candidate.is_symlink() or not candidate.is_file() or candidate.stat().st_size > 8_000_000:
                raise SystemExit("Invalid screenshot candidate: " + name)
            data = candidate.read_bytes()
            if not data.startswith(bytes.fromhex("89504e470d0a1a0a")):
                raise SystemExit("Expected PNG: " + name)
            evidence["screenshots/" + name] = data
    checksums = {path: hashlib.sha256(value).hexdigest() for path, value in evidence.items()}
    manifest = json.dumps({"source_commit": sha, "files_sha256": checksums,
                           "scope": "tracked allowlisted reports only, not a build or a user backup"},
                          indent=2, sort_keys=True).encode() + b"\n"
    try:
        with ZipFile(opt.output, "x") as archive:
            for path, content in evidence.items():
                write(archive, path, content)
            write(archive, "MANIFEST.json", manifest)
    except FileExistsError as exc:
        raise SystemExit("Output already exists; choose a fresh path") from exc
    with ZipFile(opt.output) as archive:
        assert archive.testzip() is None
        for path, digest in checksums.items():
            assert hashlib.sha256(archive.read(path)).hexdigest() == digest
    print(f"Verified {len(checksums)} reports at {sha}.")


if __name__ == "__main__":
    main()
