#!/bin/sh
set -eu
cd "$(dirname "$0")"
clang --target=wasm32 -O2 -ffreestanding -fno-builtin -nostdlib -Wl,--no-entry -Wl,--export-memory -Wl,-z,stack-size=1048576 -o plugin.wasm plugin.c
