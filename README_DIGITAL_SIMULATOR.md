# VoltSim Digital Simulator

A digital logic simulator that shares your analog simulator's canvas, parts
drawer, wire router, properties panel, undo/redo and toolbar. A button in the
toolbar's top-right corner (where the three-dot menu was) switches between
analog and digital. Each keeps its own circuit while you are in the other.

## Install (run from the project root, where pubspec.yaml is)

Commit your work first -- the overlay replaces 11 existing files:

    git add -A && git commit -m "Before digital simulator"
    git checkout -b digital-simulator
    cp ~/Downloads/voltsim_digital_simulator.zip .
    unzip -o voltsim_digital_simulator.zip -d .
    flutter pub get
    flutter analyze
    flutter test
    flutter run

Do NOT run `dart format lib` on the whole project: it reformats files this
change never touched. If you want formatting, only run it on
`lib/digitalSim test/digital_engine_test.dart test/digital_sim_test.dart`.

Undo everything:  git checkout main   (or: git reset --hard HEAD~0 on the branch)

## What changed in existing files

| File | Change |
|---|---|
| `voltSim/sim_view.dart` (new) | Interface both simulators implement |
| `voltSim_Engine/sim_controller.dart` | `extends SimView` (restores the full analog controller too) |
| `voltsim_toolbar.dart` | Analog/Digital switch replaces the three-dot menu; **tap the title** to open the simulation info sheet |
| `voltsim_screen.dart` | One screen for both modes (`mode:`) |
| `simulator_shell.dart` (new) | Holds both screens, pauses the one you leave |
| `circuit_canvas.dart` | Logic-level symbol redraw, floating input buttons, live params via `SimView` |
| `wire_router.dart` | Wires coloured by logic level in digital mode |
| `component_properties_panel.dart` | Pin levels instead of volts/amps in digital mode; ns/% units |
| `parts_drawer.dart`, `settings_drawer.dart` | Accept a digital catalogue / speed control |
| `circuit_symbols.dart`, `circuit_model.dart` | Digital symbol dispatch; per-part default rotation; G1/FF1/SW1 designators |
| `screens/lab_screen.dart` | Opens `SimulatorShell` instead of `VoltSimScreen` |

Analog behaviour is unchanged. Your original analog tests pass untouched.

## Using it

* Tap the icon at the top right to switch (cyan chip = go digital, green = go analog).
* Parts drawer -> categories: Inputs & Sources, Outputs & Displays, Logic Gates,
  Combinational, Flip-Flops & Latches, Registers & Counters, Memory, Timing.
* **Toggle switch / 4-bit input:** a small pill appears above the part. Tap it
  to flip the value, even while paused. (4-bit input counts 0..F.)
* **Run / Pause / Reset** as usual. **Settings -> Simulation speed** sets
  simulated time per real second (1/1,000,000x ... 1000x). 1x = real time.
* **Logic analyzer** (top-left panel): timing diagram, tap signal chips to
  show/hide traces, zoom the time window, and step to the next event.
* Wire colours: green = 1, blue = 0, red = unknown (X / contention),
  grey = floating (Z). Unwired input pins read as unknown, never as 0.
* Select a part to see its pin levels and edit parameters (delay in ns,
  clock frequency/duty, counter modulus, ROM words w0..w15).

## Parts (54)

Toggle switch, 4-bit input, Clock, Constant 0/1, Pull-up/down | LED, 7-segment,
Hex display | AND/OR/NAND/NOR/XOR/XNOR (2,3,4 inputs), NOT, Buffer, Tri-state |
Mux 2:1/4:1, Demux 1:2/1:4, Decoder 2-4/3-8, Priority encoder, Half/Full adder,
4-bit adder, 4-bit comparator, BCD-to-7seg | SR/D latch, D/JK/T flip-flop |
4-bit register, shift register, counter (modulus 2-16) | ROM 16x4, RAM 16x4 |
Delay element.

## Engine

Event-driven, 4-state (0/1/X/Z), integer-nanosecond time, delta cycles (no
ordering races between simultaneous changes), per-part propagation delay,
strong/weak drivers (pull-ups work), bus contention gives X, and a zero-delay
feedback loop is reported as an error instead of hanging.

## Known limits (v1)

* Single-bit wires only (no buses/splitters yet).
* Edge-triggered parts power up at 0 (not X).
* Rebuilding after a wiring/part change restarts the simulation at t = 0.
* Text on a rotated part is kept upright, but very small parts may look cramped.
* No save/load of circuits yet (same as analog).

## Verification status -- please read

Tested headless in Dart (368 tests, 0 failures): the whole engine (gates,
latches, flip-flops, counters, shift registers, RAM/ROM, 4-bit adder over all
512 inputs, bus contention, timing, oscillation detection), the netlist
builder, palette, controller, and all of your existing analog tests.

NOT verified: the Flutter widget code (symbol painter, canvas overlay, toolbar,
logic analyzer, screen, shell). There is no Flutter SDK in my environment, so
that code has been syntax-checked but never compiled against real Flutter or
rendered. Expect to run `flutter analyze` and send back any errors or visual
problems; I expect small ones.
