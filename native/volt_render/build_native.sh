#!/usr/bin/env bash
# Builds the VoltSim 3D renderer library (needs Rust: https://rustup.rs).
# Run it once from anywhere; it prints where the library ended up.
set -euo pipefail
cd "$(dirname "$0")"
cargo build --release
case "$(uname -s)" in
  Linux*)  lib=libvolt_render.so ;;
  Darwin*) lib=libvolt_render.dylib ;;
  *)       lib=volt_render.dll ;;
esac
echo "Built: $(pwd)/target/release/$lib"
echo "VoltSim finds it there when you run the app from this project."
echo "For a release build, copy it next to the app (see README.md)."
