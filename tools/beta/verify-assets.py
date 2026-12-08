#!/usr/bin/env python3
"""Verify the sealed bundle payload. Do not fetch anything during Xcode builds."""
import hashlib
import json
from pathlib import Path
import sys
lock = json.loads(Path(sys.argv[1]).read_text())
root = Path(sys.argv[2])
for key, spec in sorted(lock['files'].items()):
    path = root/key
    if not path.is_file() or path.is_symlink() or path.stat().st_size != spec['bytes']:
        raise SystemExit(f'Beta asset missing or wrong size: {key}. See docs/BETA_MODEL_PACKAGING.md.')
    with path.open('rb') as f:
        h = hashlib.sha256()
        for block in iter(lambda: f.read(1024*1024), b''):
            h.update(block)
    if h.hexdigest() != spec['sha256']:
        raise SystemExit(f'Beta asset mismatch: {key}')
actual = {p.relative_to(root).as_posix() for p in root.rglob('*') if p.is_file()}
if actual != set(lock['files']):
    raise SystemExit(f'Unexpected asset tree: {sorted(actual ^ set(lock["files"]))}')
print(f'Verified {len(actual)} locked Beta resource files')
