# Mixed mode (desktop only)

VoltSim has three modes: Analog, Digital and Mixed. Mixed is desktop-only; the phone app has Analog and Digital.

One board for analog and logic parts.

- The analog engine runs the whole board. Logic parts run in the digital
  engine inside the same isolate (`MixedSignalHost`). Every net that touches
  both worlds gets one bridge: a logic output drives the analog node through
  50 ohm (strong) or 10 kohm (weak); an analog voltage is read back with
  hysteresis (>= 70% of 5 V is 1, <= 30% is 0).
- Accuracy across the boundary is about 1 kHz (the analog step is 10 us).
  Fast digital-only work (MHz clocks) belongs to the Digital mode
  mode.
- Files: `simulator: "circuit"`. Logic parts are saved as `<name> (logic)`
  because `LED` exists in both palettes. The Circuit tab opens old analog
  files and (through the legacy simulator) old digital files.
- Bottom panel: oscilloscope, logic analyzer, readouts, problems.
- Run `supabase/voltsim_circuit_simulator.sql` once so shared circuits can
  carry the `circuit` tag.
