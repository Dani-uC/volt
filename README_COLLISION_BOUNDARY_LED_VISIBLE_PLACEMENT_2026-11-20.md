# VoltSim collision, boundary, LED glow and viewport placement update

This update extends the collision/boundary/LED change with viewport-aware
component placement.

## Behaviour

- New parts selected from the Parts drawer are centred near the middle of the
  currently visible canvas viewport, not appended to a horizontal row.
- The viewport centre is converted through the InteractiveViewer's current
  transformation, so placement follows the user's current pan and zoom.
- If the preferred location is occupied, CircuitBoard searches nearby free
  grid positions. Existing collision and canvas-boundary rules still apply.
- Existing drag/rotation collision and boundary checks remain in the board
  model.
- LED artwork retains its saturated glow without the visible internal ball.

## Files

- `lib/voltSim/circuit_model.dart`
- `lib/voltSim/circuit_canvas.dart`
- `lib/voltSim/voltsim_screen.dart`
- `lib/voltSim/circuit_symbols.dart`
- `test/circuit_board_collision_test.dart`

## Apply

From the VoltSim project root, extract this archive, then run:

```bash
dart format lib/voltSim/circuit_model.dart \
  lib/voltSim/circuit_canvas.dart \
  lib/voltSim/voltsim_screen.dart \
  lib/voltSim/circuit_symbols.dart \
  test/circuit_board_collision_test.dart

flutter test test/circuit_board_collision_test.dart
flutter test
flutter analyze
```

The Dart/Flutter toolchain was not available in the archive-preparation
runtime. Run the commands above locally; do not treat this update as tested
until the local results are available.
