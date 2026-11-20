# VoltSim undo/redo ID-collision fix

This is a focused correction to `VoltSim_undo_redo_update_2026-11-20.zip`.

## Bug fixed

Undoing a component creation restored the old `_nextId` counter. If the user
then made a new edit, the new component could reuse the ID from the discarded
redo branch (for example, `c0`). This caused the regression in
`CircuitBoard undo/redo new edit after undo discards redo history`.

`CircuitBoard._restoreState` now keeps IDs monotonic by never moving `_nextId`
backward. Redo still restores the original component identity, while new edits
after undo receive fresh IDs.

The regression test now explicitly checks that the new component ID differs
from the undone component ID.

## Apply

From the VoltSim project root:

```bash
unzip -o ~/Downloads/VoltSim_undo_redo_id_fix_2026-11-20.zip -d .
dart format lib/voltSim/circuit_model.dart test/circuit_board_history_test.dart
flutter analyze
flutter test
```

This patch contains only the two changed Dart files plus this README.
