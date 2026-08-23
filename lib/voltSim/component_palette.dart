import 'package:flutter/material.dart';
import 'circuit_model.dart';

/// Shared palette of placeable parts — used by the parts drawer (and
/// anywhere else you want a picker, e.g. a desktop side rail later).
///
/// Not `const` — ComponentDef's constructor asserts pins land on
/// whole grid units, which isn't valid in a const context.
///
/// Uniform footprint: every 2-pin part is 6x2 cells, pins at
/// left-mid/right-mid (Offset(0,1) / Offset(6,1)) — this deliberately
/// makes Capacitor and Voltage Source horizontal (left/right leads)
/// rather than their earlier vertical (top/bottom) orientation, so
/// every part packs into the drawer's row-placement the same way.
/// Ground stays smaller (2x2) since it's a single-pin stub, not a
/// 2-terminal part.
///
/// svgAsset points at hand-drawn schematic symbols whose viewBox
/// exactly matches each footprint's aspect ratio (120x40 for 6x2,
/// 40x40 for Ground's 2x2) with leads running edge-to-edge — so
/// rendering with BoxFit.fill in circuit_canvas.dart lands the
/// drawn terminal exactly on the pin dot, no per-symbol offset math
/// needed. See /assets/schematic_symbols/.



final List<ComponentDef> kComponentPalette = [
  ComponentDef(
    type: 'Resistor',
    svgAsset: 'lib/voltSim/assets/schematic_symbols/resistor.svg',
    size: const Size(6, 2),
    pins: const [Offset(0, 1), Offset(6, 1)],
    engineType: 'resistor',
    defaultParams: const {'ohms': 1000},
  ),
  ComponentDef(
    type: 'Capacitor',
    svgAsset: 'lib/voltSim/assets/schematic_symbols/capacitor.svg',
    size: const Size(6, 2),
    pins: const [Offset(0, 1), Offset(6, 1)],
    engineType: 'capacitor',
    defaultParams: const {'farads': 1e-6},
  ),
  ComponentDef(
    type: 'LED',
    svgAsset: 'lib/voltSim/assets/schematic_symbols/led.svg',
    size: const Size(6, 2),
    pins: const [Offset(0, 1), Offset(6, 1)],
    engineType: 'led',
    defaultParams: const {'colorIndex': 0},
  ),
  ComponentDef(
    type: 'Voltage Source',
    svgAsset: 'lib/voltSim/assets/schematic_symbols/voltage_source.svg',
    size: const Size(6, 2),
    pins: const [Offset(0, 1), Offset(6, 1)],
    engineType: 'voltageSource',
    defaultParams: const {'volts': 5.0},
  ),
  ComponentDef(
    type: 'Ground',
    svgAsset: 'lib/voltSim/assets/schematic_symbols/ground.svg',
    size: const Size(2, 2),
    pins: const [Offset(1, 0)],
    isGround: true,
  ),
  ComponentDef(
    type: 'Inductor',
    svgAsset: 'lib/voltSim/assets/schematic_symbols/inductor.svg',
    size: const Size(6, 2),
    pins: const [Offset(0, 1), Offset(6, 1)],
    engineType: 'inductor',
    defaultParams: const {'henries': 1e-3},
  ),
  ComponentDef(
    type: 'ZenerDiode',
    svgAsset: 'lib/voltSim/assets/schematic_symbols/zener_diode.svg',
    size: const Size(6, 2),
    pins: const [Offset(0, 1), Offset(6, 1)],
    engineType: 'zenerDiode',
    defaultParams: const {'breakdownVoltage': 5.0},
  ),
   ComponentDef(
    type: 'BJT',
    svgAsset: 'lib/voltSim/assets/schematic_symbols/bjt_npn.svg',
    size: const Size(4, 4),
    pins: const [Offset(0, 2), Offset(4, 0), Offset(4,4)],
    engineType: 'bjt',
    defaultParams: const {'volts': 5.0},
  ),
  ComponentDef(
    type: 'MOSFET',
    svgAsset: 'lib/voltSim/assets/schematic_symbols/mosfet.svg',
    size: const Size(6, 4),
    pins: const [Offset(0, 2), Offset(6, 0), Offset(6, 4)],
    engineType: 'mosfet',
    defaultParams: const {'k': 5.0, 'vth':4.0},
  ),
];
