#!/bin/bash
set -euo pipefail
# No network. A provisioner supplies the reviewed model/prototypes, pinned notices and archive.
root="$(cd "$(dirname "$0")/../.." && pwd)"
payload="${1:?Usage: stage-assets.sh <sealed-payload-directory> [iphoneos|iphonesimulator]}"
sdk="${2:-iphoneos}"
case "$sdk" in iphoneos|iphonesimulator) ;; *) exit 64 ;; esac
mkdir -p "$root/.build/beta-assets" "$root/.build/beta-native"
python3 "$root/tools/beta/verify-assets.py" "$root/tools/beta/model-lock.json" "$payload"
ditto "$payload" "$root/.build/beta-assets"
python3 "$root/tools/beta/verify-assets.py" "$root/tools/beta/model-lock.json" "$root/.build/beta-assets"
# Keep the C dependency acquisition explicit: this wrapper never downloads an archive.
archive="$root/.build/beta-native/dependencies/libjpeg-turbo-3.1.4.1.tar.gz"
test -f "$archive" || { echo "Place the pinned TurboJPEG archive at $archive first"; exit 66; }
/bin/bash "$root/tools/nextgen-ai/marqo/native/build-native-marqo.sh" "$root/.build/beta-native" "$sdk"
