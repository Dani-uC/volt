# volt_render

The 3D board renderer used by VoltSim Desktop's "3D view". It is a Rust
library with a small C interface, loaded by the Flutter app through
`dart:ffi`. It path-traces the board: glossy solder mask, gold or silver
pads, real reflections and soft shadows, built up over many passes so the
picture gets cleaner the longer it runs.

Two engines share one scene and look:

* **GPU** (default when a graphics card is found): wgpu compute shaders
  (`src/trace.wgsl`) on Vulkan, Metal or DirectX 12. Very fast.
* **CPU** (fallback, or when chosen in the 3D view): all processor cores.

`VOLT_RENDER_CPU=1` forces the processor. Software "graphics cards" are
ignored unless `VOLT_RENDER_ALLOW_SOFT=1` (used for testing).

## Build

1. Install Rust: https://rustup.rs
2. Run `./build_native.sh` (Linux, macOS) or `build_native.ps1` (Windows).

That makes `target/release/libvolt_render.so` (`.dylib` on macOS,
`volt_render.dll` on Windows). When you run VoltSim from this project the
app looks for it there automatically.

## Shipping it with the app

Copy the library into the app bundle so the loader finds it:

* Linux: `bundle/lib/libvolt_render.so` (next to the other `.so` files). In
  `linux/CMakeLists.txt` add, near the other `install(...)` lines:
  `install(FILES "${CMAKE_SOURCE_DIR}/../../../native/volt_render/target/release/libvolt_render.so" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}" COMPONENT Runtime)`
  (adjust the number of `../` to where your runner folder is).
* Windows: put `volt_render.dll` next to the `.exe`.
* macOS: put `libvolt_render.dylib` in `Contents/Frameworks`.

## Try it without Flutter

```
python3 tools/make_sample.py
cargo run --release --example render -- samples/sample_board.json out.png 960 600 64 25 38 105
```
Set `VOLT_MODE=0` (auto), `1` (CPU, default here) or `2` (GPU only) to pick the engine.
Arguments: scene, output, width, height, samples, yaw, pitch, distance,
mask colour (0 green, 1 blue, 2 red, 3 black, 4 white, 5 yellow, 6 purple),
gold (1) or silver (0).
