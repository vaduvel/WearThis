#!/usr/bin/env python3
"""Stage Apple-published Core ML packages; fail closed on any hash mismatch."""
import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile

revision = "39ae0a8a83e5e6cd196e804bf7cccc5f8171f306"
base = f"https://huggingface.co/apple/coreml-sam2.1-tiny/resolve/{revision}/"
here = Path(__file__).resolve().parent
destination = Path(sys.argv[1]) if len(sys.argv) > 1 else here / "packages"
for entry in (here / "SHA256SUMS").read_text().splitlines():
    digest, filename = entry.split(" ", 1)
    if Path(filename).is_absolute() or ".." in Path(filename).parts:
        raise ValueError(f"Unexpected path {filename}")
    path = destination / filename
    path.parent.mkdir(exist_ok=True, parents=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as stage:
        temporary = Path(stage.name)
    try:
        if path.is_file() and hashlib.sha256(path.read_bytes()).hexdigest() == digest:
            print("verified existing", filename, flush=True)
            continue
        subprocess.run(["curl", "--proto", "=https", "-fsSL", "--retry", "2",
                        base + filename + "?download=true", "-o", str(temporary)], check=True)
        if hashlib.sha256(temporary.read_bytes()).hexdigest() != digest:
            raise RuntimeError(f"SHA256 mismatch: {filename}")
        temporary.replace(path)
        print("verified staged", filename, flush=True)
    finally:
        temporary.unlink(missing_ok=True)
