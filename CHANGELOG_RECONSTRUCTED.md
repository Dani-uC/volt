# VoltSim reconstructed source changelog — 20 November 2026

## Catalogue and drawer
- Restored the exact 96-entry catalogue across nine agreed categories.
- Kept Ground as a separate utility item; did not add a separate Ideal transformer entry.
- Matched all catalogue engine types and terminal counts to the 93-entry engine registry.
- Rebuilt the Parts drawer as nine collapsible categories plus Ground.

## Visual simulation feedback
- LED colour swatches now tint the LED symbol; glow intensity follows the simulated LED current.
- DC/AC motor rotor animates only while the simulation is running and motor current is present. The engine models remain static electrical equivalents, so this is a visual rotation indicator rather than physical RPM simulation.

## Properties and measurement UI
- Added CCCS/CCVS controlling-voltage-source selection.
- Boolean model parameters are editable using switches.
- Extended unit suffixes and increment/decrement steps for the expanded catalogue.
- Transistor voltage measurement uses collector-emitter or drain-source terminals; potentiometer voltage uses A-B.

## Existing work retained
- Type-based reference designators and duplicate naming.
- Component voltage/current and wire current panels.
- 1 mΩ explicit wire branches and per-wire current labels.
- Collapsible parts categories and updated geometry expectation.

## Verification
- Flutter/Dart SDK was unavailable in the reconstruction environment. No compile, analyzer, or test pass is claimed for this update.
