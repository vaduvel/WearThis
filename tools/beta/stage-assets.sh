#!/bin/bash
set -euo pipefail
# No network. A provisioner supplies the reviewed model/prototypes, pinned notices and archive.
root="$(cd "$(dirname "$0")/../.." && pwd)"
payload="${1:?Usage: stage-assets.sh <sealed-payload-directory> [iphoneos|iphonesimulator]}"
sdk="${2:-iphoneos}"
case "$sdk" in iphoneos|iphonesimulator) ;; *) exit 64 ;; esac
mkdir -p "$root/.build/beta-native"
next="$(mktemp -d "$root/.build/.beta-assets.XXXXXXXX")"
trap 'rm -rf -- "$next"' EXIT
python3 "$root/tools/beta/verify-assets.py" "$root/tools/beta/model-lock.json" "$payload"
ditto "$payload" "$next"
python3 "$root/tools/beta/verify-assets.py" "$root/tools/beta/model-lock.json" "$next"
# Keep the C dependency acquisition explicit: this wrapper never downloads an archive.
archive="$root/.build/beta-native/dependencies/libjpeg-turbo-3.1.4.1.tar.gz"
test -f "$archive" || { echo "Place the pinned TurboJPEG archive at $archive first"; exit 66; }
/bin/bash "$root/tools/nextgen-ai/marqo/native/build-native-marqo.sh" "$root/.build/beta-native" "$sdk"

# Swap complete verified directories on one filesystem. The old payload is
# visible until the new one and its native dependency have both verified.
python3 - "$next" "$root/.build/beta-assets" <<'PYTHON'
import ctypes, os, sys
from pathlib import Path
src, dst = map(Path, sys.argv[1:])
if dst.is_symlink() or (dst.exists() and not dst.is_dir()):
    raise SystemExit("Unsafe Beta staging destination")
if not dst.exists():
    os.rename(src, dst)
else:
    lib = ctypes.CDLL(None, use_errno=True)
    swap = lib.renamex_np
    swap.argtypes = (ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint)
    swap.restype = ctypes.c_int
    if swap(os.fsencode(src), os.fsencode(dst), 2) != 0:  # RENAME_SWAP
        e = ctypes.get_errno()
        raise OSError(e, os.strerror(e))
PYTHON
