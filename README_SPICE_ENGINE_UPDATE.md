# VoltSim engine update: floating nodes + trapezoidal integration

1. Singular matrix on LC/series-C circuits: nodes with no DC path to ground
   (tank nodes, coupling caps) made the DC operating point singular. The solver
   now retries with SPICE's GMIN (1e-12 S node->ground) when the plain matrix is
   singular, and flags near-zero pivots (relative to their own row) as singular.
2. Capacitor and Inductor use SPICE's default trapezoidal rule (first step after
   a start/restore uses backward Euler, as SPICE does after a discontinuity).
   Backward Euler numerically damps resonances, so LC oscillators died out.
3. Tests: floating node, voltage-source loop, LC amplitude, Colpitts DC + start-up.

Colpitts values that oscillate (22.5 kHz, ~5 Vpp at OUT):
R1 100k, R2 22k, R3 2.2k, R4 10k, C1=C2=10n, C3=C5=10n, C4 100n, L1 10mH, 9 V, NPN.
The values from the picture (R2=5k, C3=C5=100p) bias the transistor off
(Vb = 0.43 V) and couple far too weakly; they cannot sustain oscillation in any
SPICE. Press Reset (power-on) so the supply step kicks the oscillation.
