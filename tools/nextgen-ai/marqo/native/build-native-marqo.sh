#!/bin/bash
set -euo pipefail
out="${1:?usage: build-native-marqo.sh scratch-out [macosx|iphoneos|iphonesimulator]}"
sdk="${2:-iphoneos}"
case "$sdk" in
  macosx|iphoneos|iphonesimulator) ;;
  *) echo "Unsupported SDK: $sdk" >&2; exit 64 ;;
esac
cmake="${CMAKE:-cmake}"
src="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$out/dependencies"
out="$(cd "$out" && pwd)"
release=3.1.4.1
archive="$out/dependencies/libjpeg-turbo-$release.tar.gz"
source="$out/dependencies/libjpeg-turbo-$release"
sha=ecae8008e2cc9ade2f2c1bb9d5e6d4fb73e7c433866a056bd82980741571a022
if [ ! -f "$archive" ]; then
  curl -fLsS --retry 2 "https://github.com/libjpeg-turbo/libjpeg-turbo/releases/download/$release/libjpeg-turbo-$release.tar.gz" -o "$archive.partial"
  printf '%s  %s\n' "$sha" "$archive.partial" | shasum -c -a 256
  mv "$archive.partial" "$archive"
fi
printf '%s  %s\n' "$sha" "$archive" | shasum -c -a 256
# Each build uses the checked archive, not an already-populated source.
build="$(mktemp -d "$out/build-$sdk.XXXXXX")"
tar -xzf "$archive" -C "$build"
source="$build/libjpeg-turbo-$release"
sysroot="$(xcrun --sdk "$sdk" --show-sdk-path)"
cc="$(xcrun --sdk "$sdk" --find clang)"
extra=(-DCMAKE_SYSTEM_PROCESSOR=arm64)
if [ "$sdk" = iphoneos ]; then
  extra+=(-DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0)
  target=(-target arm64-apple-ios17.0)
elif [ "$sdk" = iphonesimulator ]; then
  extra+=(-DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0)
  target=(-target arm64-apple-ios17.0-simulator)
else
  target=(-target arm64-apple-macos14.0)
fi
"$cmake" -S "$source" -B "$build/cmake" -G 'Unix Makefiles' \
   -DCMAKE_BUILD_TYPE=Release -DBUILD=wearthis-research -DCMAKE_C_COMPILER="$cc" -DCMAKE_OSX_ARCHITECTURES=arm64 \
   -DCMAKE_OSX_SYSROOT="$sysroot" -DENABLE_STATIC=ON -DENABLE_SHARED=OFF \
   -DWITH_TOOLS=OFF -DWITH_TESTS=OFF -DWITH_SIMD=ON -DWITH_TURBOJPEG=ON \
   "${extra[@]}"
"$cmake" --build "$build/cmake" --target turbojpeg-static --parallel 3
mkdir -p "$out/$sdk/include" "$out/$sdk/notices"
cp "$src/include/WTMarqoNative.h" "$src/include/module.modulemap" "$out/$sdk/include/"
cp "$source/LICENSE.md" "$source/README.ijg" "$out/$sdk/notices/"
"$cc" "${target[@]}" -isysroot "$sysroot" -O3 -ffp-contract=off -fno-fast-math \
   -Wall -Wextra -Werror -I "$src/include" -I "$source/src" \
   -c "$src/WTMarqoNative.c" -o "$build/WTMarqoNative.o"
xcrun libtool -static -o "$out/$sdk/libWTMarqoNative.a" "$build/WTMarqoNative.o" "$build/cmake/libturbojpeg.a"
shasum -a 256 "$out/$sdk/libWTMarqoNative.a"
stat -f '%z bytes' "$out/$sdk/libWTMarqoNative.a"
