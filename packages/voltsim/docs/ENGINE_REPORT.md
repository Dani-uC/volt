# VoltSim analog engine: engineering report, phase 2

**Classification: still 2, functional educational simulator.** The engine-level evidence now supports most of level 3, but the application has never been built or run with these changes, AC analysis has no screen, and device models have not been compared with a reference simulator or bench measurements.

## A correction to the last two reports
The Dart type check reported as passing was broken: it accepted any code, including `int x = 'a'`. Once repaired it found a compile error I had shipped (`pcb_gerber.dart` used `Rect` without importing it), so the previous PCB zips would not build. It is fixed, and every Dart file changed in this work now type-checks with no errors.

## 1. Changes
- Switching events are located inside a step; square and pulse sources declare their edges.
- The 555 has a discharge pin (sixth terminal; old five-pin circuits still load) and trigger overrides threshold.
- Diode, BJT and MOSFET physics extended.
- AC small-signal analysis (engine API: `Circuit.acAnalysis`).
- Sparse LU solver.
- New tests for events, semiconductors, AC, sparse solving and parameter sweeps.
- Fixed: the Gerber compile error, and two stale tests (one expected capacitors to reject live value changes, one counted wires as resistors).

## 2. Numerical algorithms
- **Events:** each threshold part reports a signed distance to switching. On a sign change the step length is found by regula falsi (Illinois), then a near-zero step lets the new state appear. Source edges are straddled the same way.
- **Stored charge:** second-order backward difference (L-stable), backward Euler after a sharp change in step.
- **AC:** Jacobian at the DC operating point plus frequency-dependent terms, solved as a real system of twice the size.
- **Sparse LU:** threshold pivoting with Markowitz ordering; the order and elimination are recorded and replayed; unchanged matrices are not refactorised. Cancellation-noise pivots and absurd results (over 1e9 V or A) go to the dense solver. A random-circuit test caught an early version returning 5e20 A for a singular circuit; 1,500 random circuits then agreed with the dense solver.

## 3. Device models
All additions are off unless a parameter is set. Newly placed palette parts get typical values; saved circuits behave as before.

| Device | Added | Still missing |
|---|---|---|
| Diode | series resistance, depletion and diffusion charge (reverse recovery), breakdown, temperature | soft recovery, self-heating |
| BJT | Early effect, base/collector/emitter resistance, junction charge, transit times, temperature | breakdown, high injection |
| MOSFET | fixed Cgs/Cgd/Cds, body diode, subthreshold (EKV form), temperature | voltage-dependent capacitance, breakdown, body effect (three terminals) |

Measured against independently derived results: junction charging curve 0.00001 %, recovery storage time 0.05 % and 0.02 %, BJT saturation storage time 1.4 %. Bias points, saturation voltage, Early slope, body diode, gate charge conservation and NPN/PNP, NMOS/PMOS symmetry are in `test/semiconductor_test.dart`.

## 4. AC analysis
| Circuit | Reference | Agreement required and met |
|---|---|---|
| RC low-pass and high-pass, series RLC (3 damping values), parallel RC, coupled inductors | exact transfer function, magnitude and phase | 1 part in 1e6 |
| Common emitter (with and without Early effect) | hand-solved hybrid-pi | 0.2 % |
| Common emitter at 1 kHz | the engine's own transient run | 1 % |
| Common source with capacitances | hand-solved model | 1 part in 1e6 |
| Op-amp low-pass | -Rf/R / (1 + jwRfC) | 0.1 % |

It refuses circuits containing behavioural "live" parts (including the 555) rather than guessing. Op-amps have no gain-bandwidth model. Bode data is available in code; there is no plot in the app.

## 5. Event detection accuracy (200 us step)
| Case | Error |
|---|---|
| 555 astable period | 0.007 % |
| 555 astable low time | 0.023 % |
| 555 monostable width | 0.0016 % |
| Comparator switching times | under 2 ns |
| Schmitt trigger switching times | under 0.1 ps |
| PWM MOSFET and half-bridge mean voltage | under 1e-7 % |

Before this work a 555 astable read about 4 % slow with error control and 10 % without. Relay, voltage-controlled switch events have no dedicated test.

## 6. Test coverage
567 tests pass and 3 fail. The 3 failures (`mcu_test`: two interpreter cases; `scope_trace_test`: one timestep case) fail the same way on the original code. `wire_hops_test` cannot run here.

Flutter is not available in this environment. Engine tests ran in the Dart VM with a small stand-in for `flutter_test`; UI-dependent tests ran with stand-ins for Flutter types (some from a copy with imports rewritten). **Run `flutter test` on your machine.**

**Release builds:** no Linux, Windows or macOS application was built. The engine alone was compiled ahead of time to a Linux binary and gave identical validation results.

## 7. Accuracy measurements
| Circuit | Quantity | Expected | Actual | Rel. error | Limit | Result |
|---|---|---|---|---|---|---|
| voltage divider | Vout | 8.0000 | 8.0000 | 0.00 % | 1e-7 % | pass |
| current divider | V | 8.0000 | 8.0000 | 0.00 % | 1e-7 % | pass |
| RC charge at t = tau (tau = 1 ms) | Vc | 3.1606 | 3.1629 | 0.0721 % | 0.5 % | pass |
| RC discharge at t = tau | Vc | 1.8394 | 1.8353 | 0.221 % | 0.5 % | pass |
| RL rise at t = tau (tau = 1 ms) | i(R) volts | 6.3212 | 6.3257 | 0.0706 % | 0.5 % | pass |
| series RLC at resonance (1.59 kHz) | peak V(R) | 1.0000 | 0.99939 | 0.0610 % | 1 % | pass |
| parallel LC ringing | frequency | 5032.9 | 5031.2 | 0.0333 % | 0.5 % | pass |
| LC energy after 100 cycles | peak V | 1.0000 | 0.99984 | 0.0165 % | 1 % | pass |
| diode from 1.0 V through 10000.0 ohm | Vd | 0.57325 | 0.57325 | 1.39e-7 % | 0.001 % | pass |
| diode from 5.0 V through 1000.0 ohm | Vd | 0.69254 | 0.69254 | 3.93e-10 % | 0.001 % | pass |
| diode from 24.0 V through 100.0 ohm | Vd | 0.79560 | 0.79560 | 1.11e-11 % | 0.001 % | pass |
| bridge + 1000 uF, 100 ohm, 50 Hz | ripple p-p | 1.1658 | 1.1650 | 0.0736 % | 1 % | pass |
| 5.1 V zener, 12.0 V in | Vout | 5.1296 | 5.1296 | 1.59e-10 % | 0.001 % | pass |
| 5.1 V zener, 9.0 V in | Vout | 5.0853 | 5.0853 | 7.72e-10 % | 0.001 % | pass |
| 12.0 V zener, 24.0 V in | Vout | 12.036 | 12.036 | 2.30e-9 % | 0.001 % | pass |
| base-resistor bias, 215.0 k | Ic | 0.0020126 | 0.0020126 | 0.0000332 % | 0.01 % | pass |
| base-resistor bias, 430.0 k | Ic | 0.0010105 | 0.0010105 | 0.0000764 % | 0.01 % | pass |
| base-resistor bias, 2200.0 k | Ic | 0.00019940 | 0.00019941 | 0.000432 % | 0.01 % | pass |
| saturated switch Rb=1000.0 Rc=1000.0 | Vce | 0.011511 | 0.011511 | 1.98e-8 % | 0.01 % | pass |
| saturated switch Rb=10000.0 Rc=1000.0 | Vce | 0.039879 | 0.039879 | 1.77e-7 % | 0.01 % | pass |
| saturated switch Rb=4700.0 Rc=220.0 | Vce | 0.059248 | 0.059248 | 0.00000467 % | 0.01 % | pass |
| common emitter gain at 1 kHz | |gain| | 182.53 | 182.57 | 0.0225 % | 3 % | pass |
| astable multivibrator 47k / 10 uF | frequency | 1.5348 | 1.4961 | 2.52 % | 2e+1 % | pass |
| NMOS saturation, Vgs 2.5 | Id | 0.00025000 | 0.00025000 | 0.00000390 % | 0.0001 % | pass |
| NMOS saturation, Vgs 3.0 | Id | 0.0010000 | 0.0010000 | 9.00e-7 % | 0.0001 % | pass |
| NMOS saturation, Vgs 3.5 | Id | 0.0022500 | 0.0022500 | 3.44e-7 % | 0.0001 % | pass |
| NMOS conducting backwards (drain below source) | V(drain) | -0.061901 | -0.061901 | 5.73e-10 % | 0.01 % | pass |
| NMOS off at the source, on at the drain | V(drain) | -2.3805 | -2.3805 | 4.99e-9 % | 0.01 % | pass |
| CMOS inverter, input low | Vout | 5.0000 | 4.9999 | 0.00125 % | 0.01 % | pass |
| inverting, gain -10 | Vout | -1.0000 | -0.99999 | 0.00110 % | 0.1 % | pass |
| non-inverting, gain 11 | Vout | 1.1000 | 1.1000 | 0.00110 % | 0.1 % | pass |
| RC low-pass at its corner (159 Hz) | peak gain | 0.70711 | 0.70664 | 0.0661 % | 1 % | pass |
| buck, 50 % duty, 10 kHz | Vout | 5.6500 | 5.5854 | 1.14 % | 5 % | pass |
| boost, 50 % duty, 10 kHz | Vout | 9.3000 | 9.2029 | 1.04 % | 7 % | pass |

34 / 34 passed

RMS waveform error against the exact solution:

| Step | RC fixed | RC error control | RLC fixed | RLC error control |
|---|---|---|---|---|
| 1 us | 0.0000163 % | 0.00000206 % | 0.00400 % | 0.00366 % |
| 10 us | 0.00161 % | 0.000203 % | 0.404 % | 0.362 % |
| 50 us | 0.0385 % | 0.00474 % | 9.77 % | 1.60 % |
| 200 us | 0.527 % | 0.0443 % | 41.2 % | 2.11 % |

| Step tolerance | RLC RMS error at 200 us | Solves |
|---|---|---|
| 0.01 | 8.05 % | 82 |
| 0.001 | 2.11 % | 155 |
| 0.0001 | 0.575 % | 298 |
| 0.00001 | 0.196 % | 574 |

| Newton tolerance | Diode drop error |
|---|---|
| 0.001 | 3.93e-10 % |
| 0.000001 | 3.93e-10 % |
| 1e-9 | 3.93e-10 % |

Bridge rectifiers: 144 / 144 solved

Random transistor stages (DC): 1000 / 1000 solved

The astable limit is deliberately loose (15 %) because its reference is a textbook estimate. The Newton tolerance sweep shows no sensitivity, so it is not evidence of much. Every bridge combination (144) and random transistor stage (1,000) solved.

## 8. Performance (release-mode engine, one core, 200 us step)
| ladder: components | unknowns | dense ms/step | sparse ms/step | factor nonzeros | memory MB |
|---|---|---|---|---|---|
| 49 | 18 | 0.03 | 0.02 | 51 | 10 |
| 100 | 35 | 0.09 | 0.05 | 102 | 10 |
| 250 | 85 | 0.40 | 0.12 | 252 | 10 |
| 499 | 168 | 1.44 | 0.22 | 501 | 16 |
| 1000 | 335 | 5.89 | 0.47 | 1002 | 40 |
| 1999 | 668 | 27.07 | 0.99 | 2001 | 41 |

| grid: components | unknowns | dense ms/step | sparse ms/step | factor nonzeros | memory MB |
|---|---|---|---|---|---|
| 41 | 17 | 0.03 | 0.03 | 90 | 41 |
| 97 | 37 | 0.10 | 0.07 | 288 | 41 |
| 226 | 82 | 0.41 | 0.19 | 861 | 41 |
| 482 | 170 | 1.57 | 0.47 | 2261 | 42 |
| 937 | 325 | 5.53 | 1.12 | 5204 | 43 |
| 1977 | 677 | 28.32 | 3.06 | 13350 | 46 |

Memory is for the benchmark process, not the app. A step slower than 0.2 ms means slower than real time. At 1,000 components the ladder takes 0.47 ms (dense 5.89). Before phase 1, 252 unknowns took 628 ms in the Dart VM. Error control makes switching circuits cost many solves per step.

## 9. Known limitations
- A signal that crosses a threshold twice within one substep is missed.
- Events and error control work only when the circuit is loaded with `adaptiveTimestep` (the app does).
- Device charges are not part of the step error estimate: nanosecond effects need a nanosecond step.
- Fuses and analog-to-digital bridges are not event-located.
- The 555 still has no reset or control pin.
- No SCR, SiC or GaN models.
- Many circuits from the first directive remain untested: most oscillators and converters.
- Wires are netlisted as small resistors, which adds unknowns.

## 10. What level 3 still needs
1. Build and run the desktop app; try event circuits and newly placed transistors by hand.
2. An AC/Bode screen.
3. Comparison of nonlinear transients with an external reference simulator or bench measurements (used only as a reference).
4. AC models for the behavioural parts, and a gain-bandwidth op-amp.
