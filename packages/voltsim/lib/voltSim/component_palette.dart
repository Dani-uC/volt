import 'package:material_ui/material_ui.dart';
import 'circuit_model.dart';
import 'component_limits.dart';
import 'voltSim_Engine/live_analog.dart' show kLiveAnalogDefaults;
import 'voltSim_Engine/live_electromech.dart' show kLiveElectromechDefaults;
import 'voltSim_Engine/live_opamp.dart' show kLivePoweredOpAmpDefaults;

/// Creates grid-aligned footprints while preserving the engine's terminal order.
ComponentDef _part(
  String type,
  String engineType,
  int terminals, [
  Map<String, dynamic> params = const {},
]) {
  late final Size size;
  late final List<Offset> pins;
  if (engineType == 'potentiometer') {
    size = const Size(6, 4);
    pins = const [Offset(0, 2), Offset(3, 0), Offset(6, 2)];
  } else if (const {
    'mosfet',
    'jfet',
    'igbt',
    'depletionMosfet',
    'enhancementMosfet',
  }.contains(engineType)) {
    size = const Size(4, 4);
    pins = const [Offset(4, 0), Offset(0, 2), Offset(4, 4)];
  } else if (const {'bjt', 'phototransistor'}.contains(engineType)) {
    // Narrow footprint: collector (3,0), base (0,2), emitter (3,4).
    size = const Size(3, 4);
    pins = const [Offset(3, 0), Offset(0, 2), Offset(3, 4)];
  } else if (const {
    'transformer',
    'coupledInductors',
    'vcvs',
    'vccs',
    'relay',
  }.contains(engineType)) {
    // Two ports, one on each side. Primary / coil / control on the left,
    // secondary / contact / output on the right.
    size = const Size(6, 4);
    pins = switch (engineType) {
      'vcvs' || 'vccs' => const [
        Offset(6, 0),
        Offset(6, 4),
        Offset(0, 0),
        Offset(0, 4),
      ],
      _ => const [Offset(0, 0), Offset(0, 4), Offset(6, 0), Offset(6, 4)],
    };
  } else if (engineType == 'triac') {
    // mt1 bottom, mt2 top, gate on the left (engine order: mt1, mt2, gate).
    size = const Size(4, 4);
    pins = const [Offset(2, 4), Offset(2, 0), Offset(0, 3)];
  } else if (engineType == 'spdtSwitch') {
    // Common (pole) on the left, the two throws on the right. Pin order
    // matches the engine: 0 = common, 1 = throw A, 2 = throw B.
    size = const Size(4, 4);
    pins = const [Offset(0, 2), Offset(4, 0), Offset(4, 4)];
  } else if (engineType == 'dpdtSwitch') {
    // Two poles on the left (0 and 3), their throws on the right
    // (1/2 for pole A, 4/5 for pole B).
    size = const Size(8, 6);
    pins = const [
      Offset(0, 1),
      Offset(8, 0),
      Offset(8, 2),
      Offset(0, 5),
      Offset(8, 4),
      Offset(8, 6),
    ];
  } else if (const {
    'analogSwitch',
    'voltageControlledSwitch',
    'currentControlledSwitch',
  }.contains(engineType)) {
    // Switched path left-to-right (pins 0,1) with the control pin below.
    size = const Size(6, 4);
    pins = const [Offset(0, 1), Offset(6, 1), Offset(3, 4)];
  } else if (engineType == 'timer555') {
    // VCC, GND, trigger, threshold, output keep their places from the
    // five-pin symbol; discharge was added on the top edge.
    size = const Size(8, 6);
    pins = const [
      Offset(0, 1),
      Offset(0, 3),
      Offset(8, 1),
      Offset(8, 3),
      Offset(4, 6),
      Offset(4, 0),
    ];
  } else if (engineType == 'poweredOpAmp') {
    // + (0,1), - (0,3), output (4,2), V+ top (2,0), V- bottom (2,4).
    size = const Size(4, 4);
    pins = const [
      Offset(0, 1),
      Offset(0, 3),
      Offset(4, 2),
      Offset(2, 0),
      Offset(2, 4),
    ];
  } else if (const {
    'idealOpAmp',
    'nonIdealOpAmp',
    'lm741',
    'lm358',
    'tl081',
    'railToRailOpAmp',
    'comparator',
    'schmittTrigger',
  }.contains(engineType)) {
    size = const Size(4, 4);
    pins = const [Offset(0, 1), Offset(0, 3), Offset(4, 2)];
  } else {
    switch (terminals) {
      case 2:
        size = const Size(6, 2);
        pins = const [Offset(0, 1), Offset(6, 1)];
        break;
      case 3:
        size = const Size(4, 4);
        pins = const [Offset(4, 0), Offset(0, 2), Offset(4, 4)];
        break;
      case 4:
        size = const Size(8, 4);
        pins = const [Offset(0, 1), Offset(8, 1), Offset(3, 0), Offset(5, 4)];
        break;
      case 5:
        size = const Size(8, 6);
        pins = const [
          Offset(0, 1),
          Offset(0, 3),
          Offset(8, 1),
          Offset(8, 3),
          Offset(4, 6),
        ];
        break;
      case 6:
        size = const Size(8, 6);
        pins = const [
          Offset(0, 0),
          Offset(0, 2),
          Offset(0, 4),
          Offset(8, 0),
          Offset(8, 2),
          Offset(8, 4),
        ];
        break;
      default:
        throw ArgumentError.value(
          terminals,
          'terminals',
          'Unsupported terminal count',
        );
    }
  }
  return ComponentDef(
    type: type,
    size: size,
    pins: pins,
    engineType: engineType,
    defaultParams: {
      ...limitDefaults(engineType),
      ...params,
      ...?kLiveElectromechDefaults[engineType],
      ...?kLiveAnalogDefaults[engineType],
    },
  );
}

/// The original 96-entry catalogue, in the agreed nine-category order.
/// Ground is a utility connection symbol and is intentionally kept outside
/// the 96 electrical component entries.
final List<ComponentDef> kComponentCatalogue = [
  // 1. Passive components (12)
  _part('Resistor', 'resistor', 2, {'ohms': 1000.0}),
  _part('Capacitor', 'capacitor', 2, {'farads': 1e-6}),
  _part('Inductor', 'inductor', 2, {'henries': 1e-3}),
  _part('Potentiometer', 'potentiometer', 3, {'ohms': 1000.0, 'position': 0.5}),
  _part('Variable resistor (rheostat)', 'variableResistor', 2, {
    'maxOhms': 1000.0,
    'position': 0.5,
  }),
  _part('Thermistor (NTC)', 'ntc', 2, {
    'r0': 10000.0,
    'beta': 3950.0,
    'temperatureK': 298.15,
  }),
  _part('Thermistor (PTC)', 'ptc', 2, {
    'r0': 1000.0,
    'alpha': 0.004,
    'temperatureK': 298.15,
  }),
  _part('Photoresistor (LDR)', 'ldr', 2, {
    'referenceOhms': 10000.0, // resistance at referenceLux
    'lux': 10.0, // light falling on it now
    'referenceLux': 10.0,
    'gamma': 0.7, // how strongly light lowers the resistance
  }),
  _part('Varistor (MOV)', 'varistor', 2, {
    'referenceVoltage': 100.0,
    'referenceCurrent': 1e-3,
    'alpha': 5.0,
  }),
  _part('Crystal resonator', 'crystal', 2, {
    'motionalResistance': 10.0,
    'motionalInductance': 10e-3,
    'motionalCapacitance': 20e-12,
  }),
  _part('Coupled inductors', 'coupledInductors', 4, {
    'l1': 10e-3,
    'l2': 10e-3,
    'coupling': 0.9,
  }),
  _part('Transformer', 'transformer', 4, {'turnsRatio': 1.0}),

  // 2. Independent sources (13)
  _part('DC voltage source', 'voltageSource', 2, {'volts': 5.0}),
  _part('DC current source', 'currentSource', 2, {'amps': 0.01}),
  _part('AC voltage source', 'acVoltageSource', 2, {
    'rmsVolts': 5.0,
    'frequencyHz': 50.0,
  }),
  _part('AC current source', 'acCurrentSource', 2, {
    'rmsAmps': 0.01,
    'frequencyHz': 50.0,
  }),
  _part('Pulse voltage source', 'pulseVoltageSource', 2, {
    'low': 0.0,
    'high': 5.0,
    'period': 0.01,
    'pulseWidth': 0.005,
  }),
  _part('Pulse current source', 'pulseCurrentSource', 2, {
    'low': 0.0,
    'high': 0.01,
    'period': 0.01,
    'pulseWidth': 0.005,
  }),
  _part('Square-wave voltage source', 'squareWaveVoltageSource', 2, {
    'amplitude': 5.0,
    'frequencyHz': 50.0,
  }),
  _part('Square-wave current source', 'squareWaveCurrentSource', 2, {
    'amplitude': 0.01,
    'frequencyHz': 50.0,
  }),
  _part('PWM voltage source', 'pwmVoltageSource', 2, {
    'amplitude': 5.0,
    'frequencyHz': 1000.0,
    'dutyPercent': 50.0,
  }),
  _part('Triangle-wave source', 'triangleWaveSource', 2, {
    'amplitude': 5.0,
    'frequencyHz': 50.0,
  }),
  _part('Sawtooth-wave source', 'sawtoothWaveSource', 2, {
    'amplitude': 5.0,
    'frequencyHz': 50.0,
  }),
  _part('Sinusoidal voltage source', 'sinusoidalVoltageSource', 2, {
    'amplitude': 5.0,
    'frequencyHz': 50.0,
  }),
  _part('Sinusoidal current source', 'sinusoidalCurrentSource', 2, {
    'amplitude': 0.01,
    'frequencyHz': 50.0,
  }),

  // 3. Diodes and semiconductors (9)
  _part('PN junction diode', 'diode', 2, {'rs': 0.5, 'cj0': 4e-12, 'tt': 4e-9}),
  _part('LED', 'led', 2, {'colorIndex': 0}),
  _part('Zener diode', 'zener', 2, {'breakdownVoltage': 5.0}),
  _part('Schottky diode', 'schottky', 2, {
    'Is': 2e-8,
    'n': 1.05,
    'rs': 0.1,
    'cj0': 1e-10,
  }),
  _part('Photodiode', 'photodiode', 2, {
    'Is': 1e-14,
    'n': 1.0,
    'photocurrent': 0.001,
  }),
  _part('TVS diode', 'tvs', 2, {'breakdownVoltage': 12.0}),
  _part('Tunnel diode', 'tunnel', 2, {
    'peakCurrent': 0.01,
    'peakVoltage': 0.1,
    'valleyConductance': 0.001,
  }),
  _part('DIAC', 'diac', 2, {'breakoverVoltage': 30.0}),
  _part('TRIAC', 'triac', 3, {
    'onConductance': 10.0,
    'offConductance': 1e-9,
    'gateTriggerVoltage': 0.7,
  }),

  // 4. Transistors (10)
  _part('NPN BJT', 'bjt', 3, {
    'BF': 100.0,
    'isPnp': false,
    'vaf': 100.0,
    'rb': 10.0,
    'cje': 8e-12,
    'cjc': 4e-12,
    'tf': 3e-10,
  }),
  _part('PNP BJT', 'bjt', 3, {
    'BF': 100.0,
    'isPnp': true,
    'vaf': 100.0,
    'rb': 10.0,
    'cje': 8e-12,
    'cjc': 4e-12,
    'tf': 3e-10,
  }),
  _part('N-channel MOSFET', 'mosfet', 3, {
    'k': 5.0,
    'vth': 4.0,
    'isPmos': false,
    'cgs': 1e-9,
    'cgd': 1e-10,
    'cds': 2e-10,
    'bodyIs': 1e-12,
  }),
  _part('P-channel MOSFET', 'mosfet', 3, {
    'k': 5.0,
    'vth': 4.0,
    'isPmos': true,
    'cgs': 1e-9,
    'cgd': 1e-10,
    'cds': 2e-10,
    'bodyIs': 1e-12,
  }),
  _part('N-channel JFET', 'jfet', 3, {
    'idss': 0.01,
    'pinchOffVoltage': 4.0,
    'isPchannel': false,
  }),
  _part('P-channel JFET', 'jfet', 3, {
    'idss': 0.01,
    'pinchOffVoltage': 4.0,
    'isPchannel': true,
  }),
  _part('IGBT', 'igbt', 3, {'k': 5.0, 'vth': 4.0}),
  _part('Phototransistor', 'phototransistor', 3, {
    'BF': 100.0,
    'photocurrent': 0.001,
    'isPnp': false,
  }),
  _part('Depletion-mode MOSFET', 'depletionMosfet', 3, {
    'k': 5.0,
    'thresholdMagnitude': 2.0,
    'isPmos': false,
  }),
  _part('Enhancement-mode MOSFET', 'enhancementMosfet', 3, {
    'k': 5.0,
    'thresholdMagnitude': 2.0,
    'isPmos': false,
  }),

  // 5. Controlled sources (4)
  _part('VCVS', 'vcvs', 4, {'gain': 10.0}),
  _part('VCCS', 'vccs', 4, {'gm': 0.001}),
  _part('CCCS', 'cccs', 2, {'gain': 1.0, 'controlLabel': ''}),
  _part('CCVS', 'ccvs', 2, {'transresistance': 1000.0, 'controlLabel': ''}),

  // 6. Op-amps and comparators (9, incl. the powered op-amp with V+/V- pins)
  _part('Ideal op-amp', 'idealOpAmp', 3),
  _part('Non-ideal op-amp', 'nonIdealOpAmp', 3),
  _part('LM741', 'lm741', 3),
  _part('LM358', 'lm358', 3),
  _part('TL081', 'tl081', 3),
  _part('Rail-to-rail op-amp', 'railToRailOpAmp', 3),
  _part('General-purpose comparator', 'comparator', 3),
  _part('Schmitt trigger', 'schmittTrigger', 3),
  _part(
    'Powered op-amp',
    'poweredOpAmp',
    5,
    kLivePoweredOpAmpDefaults,
  ),

  // 7. Electromechanical and magnetic (9)
  _part('Relay', 'relay', 4, {
    'coilResistance': 120.0,
    'contactResistance': 0.05,
    'openResistance': 1e9,
    'closed': false,
  }),
  _part('Electromagnetic coil', 'electromagneticCoil', 2, {
    'windingResistance': 20.0,
  }),
  _part('Solenoid', 'solenoid', 2, {'windingResistance': 20.0}),
  _part('DC motor equivalent model', 'dcMotor', 2, {
    'armatureResistance': 2.0,
    'backEmfVolts': 0.0,
  }),
  _part('AC motor equivalent model', 'acMotor', 2, {
    'equivalentResistance': 20.0,
  }),
  _part('Generator equivalent model', 'generator', 2, {
    'internalResistance': 1.0,
    'generatedVoltage': 12.0,
  }),
  _part('Magnetic core with saturation', 'magneticCore', 2, {
    'equivalentResistance': 100.0,
  }),
  _part('Saturable reactor', 'saturableReactor', 2, {
    'equivalentResistance': 100.0,
  }),
  _part('Electromagnetic actuator', 'electromagneticActuator', 2, {
    'windingResistance': 20.0,
  }),

  // 8. Specialized analog and protection (11)
  // Switch contact resistances are fixed inside the engine (on = 1 mΩ,
  // off = 1 GΩ; analog-type switches use 10 Ω on) and are not editable.
  _part('SPST switch', 'spstSwitch', 2, {'closed': true}),
  _part('SPDT switch', 'spdtSwitch', 3, {'position': 0}),
  _part('DPDT switch', 'dpdtSwitch', 6, {'position': 0}),
  _part('Analog switch', 'analogSwitch', 3, {'closed': false}),
  _part('Voltage-controlled switch', 'voltageControlledSwitch', 3, {
    'closed': false,
  }),
  _part('Current-controlled switch', 'currentControlledSwitch', 3, {
    'closed': false,
  }),
  _part('Fuse', 'fuse', 2, {
    'onResistance': 1e-3,
    'offResistance': 1e9,
    'closed': true,
  }),
  _part('Circuit breaker', 'circuitBreaker', 2, {'closed': true}),
  _part('Battery model', 'battery', 2, {
    'voltage': 9.0,
    'internalResistance': 0.5,
  }),
  _part('Photovoltaic model', 'photovoltaic', 2, {
    'photocurrent': 0.02,
    'shuntResistance': 1000.0,
  }),
  _part('Electrochemical cell model', 'electrochemicalCell', 2, {
    'openCircuitVoltage': 1.5,
    'internalResistance': 0.2,
    'polarizationResistance': 0.1,
  }),

  // 9. Advanced analog building blocks (21)
  _part('555 timer', 'timer555', 6, {
    'supplyVoltage': 5.0,
    'outputVoltage': 0.0,
    'outputResistance': 50.0,
  }),
  _part('Voltage regulator', 'voltageRegulator', 3, {
    'outputVoltage': 5.0,
    'outputResistance': 0.1,
  }),
  _part('Adjustable voltage regulator', 'adjustableVoltageRegulator', 3, {
    'outputVoltage': 3.3,
    'outputResistance': 0.1,
  }),
  _part('Differential amplifier', 'differentialAmplifier', 3, {
    'openLoopGain': 100.0,
    'outputResistance': 10.0,
    'commonModeResistance': 1e12,
  }),
  _part('Instrumentation amplifier', 'instrumentationAmplifier', 3, {
    'gain': 100.0,
    'commonModeResistance': 1e12,
  }),
  _part('Current mirror', 'currentMirror', 3, {
    'referenceResistance': 1000.0,
    'outputResistance': 1e6,
  }),
  _part('Voltage reference', 'voltageReference', 2, {
    'referenceVoltage': 2.5,
    'outputResistance': 1.0,
  }),
  _part('Oscillator', 'oscillator', 2, {
    'amplitude': 2.5,
    'frequencyHz': 1000.0,
    'offset': 2.5,
    'dutyCycle': 0.5,
  }),
  _part('Active low-pass filter', 'activeLowPassFilter', 3, {
    'resistance': 1000.0,
    'dcLeakResistance': 1e9,
  }),
  _part('Active high-pass filter', 'activeHighPassFilter', 3, {
    'loadResistance': 10000.0,
    'dcInputResistance': 1e9,
  }),
  _part('Band-pass filter', 'bandPassFilter', 3, {
    'inputResistance': 1000.0,
    'outputResistance': 1000.0,
    'bridgeResistance': 10000.0,
  }),
  _part('Band-stop filter', 'bandStopFilter', 3, {
    'inputResistance': 1000.0,
    'outputResistance': 1000.0,
    'bridgeResistance': 100.0,
  }),
  _part('Integrator', 'integrator', 3, {
    'inputResistance': 10000.0,
    'dcFeedbackResistance': 1e9,
  }),
  _part('Differentiator', 'differentiator', 3, {
    'dcInputResistance': 1e9,
    'feedbackResistance': 10000.0,
  }),
  _part('Rectifier', 'rectifier', 2, {
    'forwardResistance': 1.0,
    'reverseResistance': 1e9,
    'forwardBiased': true,
  }),
  _part('Clipper', 'clipper', 2, {
    'clampVoltage': 0.0,
    'equivalentResistance': 100.0,
  }),
  _part('Clamper', 'clamper', 2, {
    'clampVoltage': 0.0,
    'equivalentResistance': 100.0,
  }),
  _part('Peak detector', 'peakDetector', 2, {
    'heldVoltage': 0.0,
    'leakageResistance': 1e9,
  }),
  _part('Sample-and-hold circuit', 'sampleAndHold', 3, {
    'heldVoltage': 0.0,
    'holdResistance': 1e9,
    'inputResistance': 1e9,
  }),
  _part('Charge pump', 'chargePump', 2, {
    'outputVoltage': 5.0,
    'outputResistance': 10.0,
  }),
  _part('Phase-locked loop (PLL)', 'phaseLockedLoop', 4, {
    'phaseDetectorGain': 1e-3,
    'inputResistance': 1e9,
    'outputResistance': 1e9,
  }),
];

/// Ground is a one-terminal net marker, not one of the 96 engine components.
final ComponentDef kGroundComponent = ComponentDef(
  type: 'Ground',
  size: const Size(2, 2),
  pins: const [Offset(1, 0)],
  isGround: true,
  // Upright: pin on top, bars underneath (the usual schematic orientation).
  defaultRotationQuarterTurns: 0,
);

/// Wire junction: joins a wire to the middle of another wire. Created by the
/// canvas, never listed in [kComponentPalette].
final ComponentDef kJunctionComponent = ComponentDef(
  type: 'Junction',
  size: const Size(2, 2),
  pins: const [Offset(1, 1)],
  defaultRotationQuarterTurns: 0,
  isJunction: true,
);

/// "Text label": not a component. Tapping it in the drawer adds a free text
/// note to the canvas (see [CircuitNote]). Never part of [kComponentPalette].
final ComponentDef kTextLabelComponent = ComponentDef(
  type: 'Text label',
  size: const Size(6, 2),
  pins: const [Offset(0, 0)],
  isLabel: true,
);

/// Full placeable palette: the 96 catalogue entries plus the Ground utility.
final List<ComponentDef> kComponentPalette = [
  ...kComponentCatalogue,
  kGroundComponent,
];
