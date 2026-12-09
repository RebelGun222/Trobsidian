#!/bin/sh
set -eu
cd "$(dirname "$0")"

# CI and Linux x64 can bootstrap the exact toolchain. Other platforms can
# supply their unpacked wasi-sdk 29 with WASI_SDK_PATH for an offline build.
if [ -z "${WASI_SDK_PATH:-}" ]; then
  if [ "$(uname -s):$(uname -m)" != Linux:x86_64 ]; then
    echo 'Set WASI_SDK_PATH to an extracted wasi-sdk 29 installation.' >&2
    exit 1
  fi
  WASI_SDK_PATH="$PWD/.build/wasi-sdk-29"
  if [ ! -x "$WASI_SDK_PATH/bin/clang" ]; then
    mkdir -p .build
    temp="$(mktemp -d "$PWD/.build/wasi-sdk-29.XXXXXX")"
    trap 'rm -rf "$temp"' EXIT HUP INT TERM
    curl -fsSL --retry 3 "https://github.com/WebAssembly/wasi-sdk/releases/download/wasi-sdk-29/wasi-sdk-29.0-x86_64-linux.tar.gz" -o "$temp/sdk.tar.gz"
    printf '%s  %s\n' '87d1d1a2879d139cdc624b968efad3d4a97b8078cdff95e63ac88ecafd1a0171' "$temp/sdk.tar.gz" | sha256sum -c -
    mkdir "$temp/sdk"
    tar -xf "$temp/sdk.tar.gz" -C "$temp/sdk" --strip-components=1
    mv "$temp/sdk" "$WASI_SDK_PATH"
  fi
fi

"$WASI_SDK_PATH/bin/clang" -O2 -DNDEBUG -DTROBSIDIAN_STOCK -nostartfiles \
  -Wl,--no-entry -Wl,--export-memory -Wl,-z,stack-size=1048576 \
  -o plugin.wasm plugin.c vendor/md4c/*.c
