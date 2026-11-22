# Update 2026-11-21 — timing engine, floating oscilloscope monitor, switch rework

## Simulation timing (circuit_isolate.dart, sim_controller.dart, settings_drawer.dart)
* New wall-clock **paced mode** (`StartCmd(timeScale: …)`): simulated time follows the real clock
  × speed. Each ~16 ms tick runs exactly the steps that are due, bounded by a 12 ms compute budget;
  if the solver cannot keep up the backlog is dropped and the *achieved* speed is reported instead
  of the app falling further behind.
* ~32 waveform samples are streamed with every UI frame (adaptive density), so the scope is smooth
  at any speed. The legacy `stepsPerFrame` mode is still there (used by the existing tests).
* Settings drawer: log speed slider 0.001×–100× with quick chips, live "achieved speed" and
  solver-rate readout, and **Time step**: Automatic (1-2-5 ladder chosen from the speed) or a
  manual 1 µs … 1 ms step. Speed changes are live; step changes reload the circuit and keep
  capacitor/inductor state.
* The scope time axis is continuous across switch flips / edits (engine restarts its clock on
  load; the controller carries an offset).

## Monitor (sim_output_panel.dart, scope_trace.dart)
* Floating: drag by the title bar. Double-tap the title bar (or use the chevron) to fold.
* Scope button in the header hides node voltages/currents and enlarges the oscilloscope across
  the screen; press it again to restore the original 220 px readout panel.
* Node list shows electrical nets labelled by the component terminals they join (R1.2 Q1.1 …);
  wires never appear as nodes. Scope node dropdown removed.
* Double-tap a component or wire on the canvas → added to the scope (max 5 channels, colour coded,
  per-channel menu to switch V / pin voltage / current, × to remove).
* Enlarged scope: 10×8 graticule, voltage/current axis for the selected channel, per-channel
  auto V/div + ground markers, relative time axis, time/div zoom (Auto or 1 µs…10 s), hold,
  clear, touch cursor with per-channel readout, measurements (Now/Max/Min/Pk-Pk/Avg/RMS/f/T/Duty),
  RUN/STOP/HOLD + achieved speed + dt + steps/s status.

## Switches
* On/off resistance fields removed (fixed inside the engine: 1 mΩ on / 1 GΩ off; analog-type 10 Ω on).
* State/flip control removed from the properties panel; a round flip button now sits beside the
  switch on the canvas (it picks the side farthest from the pins and follows the part when dragged).
* New schematic glyphs for SPST, SPDT, DPDT, analog / controlled switches and circuit breaker, which
  show the live contact position. SPDT/DPDT now have a proper pole-left / throws-right pin layout.
* SPDT fixes: the properties panel used to write fractional `position` values (0.05 steps) which the
  engine rejects ("requires … finite integer"); and unwired throw terminals blocked simulation
  ("pin N is not connected"). Both fixed.

## Transistors
* Polarity (`isPnp`, `isPmos`, `isPchannel`) is no longer editable in the properties panel; pick the
  N/P part from the palette.

## Tests
* Added test/scope_trace_test.dart, paced-mode engine tests, SPDT unwired-throw netlist test.
