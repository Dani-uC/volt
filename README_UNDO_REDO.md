# VoltSim undo / redo update

This patch adds board-level undo/redo history to the reconstructed VoltSim
source tree.

## Included behavior

- Undo and redo buttons in the app toolbar, enabled only when available.
- `Ctrl+Z` to undo, `Ctrl+Shift+Z` and `Ctrl+Y` to redo.
- History for adding, duplicating, moving, rotating, renaming, editing
  parameters, creating/deleting wires, deleting components, and clearing the
  circuit.
- Deleting a component and undoing it restores its attached wires.
- Component drags are grouped into one history entry.
- History is bounded to the most recent 100 undoable operations.
- Undo/redo stops the running simulation and rebuilds it from the restored
  circuit model.
- New edits after undo discard the redo branch.

## Apply

From the VoltSim project root, extract this ZIP into the project root and allow
it to overwrite the listed files. Then run:

```bash
dart format lib/voltSim test
flutter analyze
flutter test
```

The assistant reconstruction environment does not include the Flutter/Dart
SDK or the complete Flutter application root, so this patch has not been run
through the user's local Flutter test suite. The new focused test file is
`test/circuit_board_history_test.dart`.
