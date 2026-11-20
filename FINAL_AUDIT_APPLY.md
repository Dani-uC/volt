# VoltSim final audit batch — 20 November 2026

This is an overlay package for the existing VoltSim project. It contains the audited `lib/voltSim/` source tree and only the test files that were added or updated by this audit.

## Apply

From the project root (`~/Development/flutter/volt`), extract this archive. It overlays `lib/voltSim/` and the listed `test/*_test.dart` files. It does not contain `pubspec.yaml`, `main.dart`, platform folders, or unrelated tests.

```bash
unzip -o voltsim_final_audit_batch_2026-11-20.zip -d .
```

## Audit corrections included

- Palette/engine integration: three-terminal potentiometer, Zener factory key, BJT C-B-E order, MOSFET D-G-S order, PNP footprint/pins, ground footprint, and in-footprint pin assertions.
- Engine factory validation: shared 93-key terminal-count registry; every registered key has a factory switch case; parameter, terminal-count, and boolean polarity validation.
- Netlist validation: reject missing component references, out-of-range pin indices, self-wires, malformed grounds, invalid labels, duplicate labels, and disconnected pins without introducing phantom nodes.
- Nonlinear models: use the derivative of the clamped exponential; correct clamped varistor derivative; include TRIAC gate-control coupling in its Jacobian; correct Zener current extraction.
- Op-amp/Schmitt: gain continuation; non-mutating hysteresis evaluation during Newton iterations; commit hysteresis state only after accepted DC/transient solutions.
- Controller lifecycle: request-correlated load acknowledgement; only resume after successful replacement; generation checks; clear old snapshots/scope immediately on rebuild; ignore snapshots for stale board revisions; preserve both EngineErrorEvent and CircuitLoadResultEvent on load failure.
- Test coverage: geometry, palette integration, netlist validation, controller lifecycle, MNA numerical/model behavior, component factory behavior, analog building blocks, and electromechanical components.

## Verification

The user most recently reported `flutter test` passing all 251 tests after restoring both failure events. The controller snapshot guards and immediate clearing in this final overlay were added after that report, so run `flutter test` again after applying this archive. Also run `flutter analyze` and review any remaining lint warnings/infos separately; they are not test failures.
