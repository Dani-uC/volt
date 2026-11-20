# VoltSim drag collision, snap, and placement spacing update

## Behaviour
- A dragged component may overlap other components during the drag preview.
- Components underneath it whose rotated footprints overlap are highlighted red.
- On release, the dragged component snaps to the nearest grid position with at least 1.5 grid cells of clear space from every other component.
- Newly placed components use the same 1.5-grid-cell clearance rule, including visible-centre placement and parts-drawer row placement.
- Duplicate placement uses the same spacing rule.
- Placement remains constrained to the canvas, and drag remains one undoable operation.
- Actual overlap detection/highlighting remains based on component footprints; the spacing margin is used for final placement, not for red collision highlighting.

## Changed files
- `lib/voltSim/circuit_model.dart`
- `test/circuit_board_collision_test.dart`

No engine files are changed.

## Verification
The ZIP structure was checked after creation. Flutter formatting, analyzer, and tests must be run in the user's Flutter environment:

```bash
dart format lib/voltSim/circuit_model.dart test/circuit_board_collision_test.dart
flutter test test/circuit_board_collision_test.dart
flutter test test/circuit_board_history_test.dart
flutter test
```
