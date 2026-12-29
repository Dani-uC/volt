import '../../ic/custom_ic.dart';
import '../circuit_model.dart';
import '../circuit_serializer.dart' show serializedTypeName;
import '../component_palette.dart';
import '../../digitalSim/digital_palette.dart';
import '../../digitalSim/engine/digital_parts_info.dart';

/// Pin roles for analog parts whose pins are not simply "A / B".
///
/// Every entry is taken from the engine's documented terminal order
/// (`addBJT(collector, base, emitter)`, `addIdealOpAmp(nonInverting,
/// inverting, output)`, `addPotentiometer(a, w, b)`, `addTransformer(pPlus,
/// pMinus, sPlus, sMinus)` ...) and from the palette's pin layout, so the
/// assistant wires pins the way the engine reads them.
const Map<String, List<String>> kAnalogPinRoles = {
  // sources: pin 0 is the + terminal (addVoltageSource(plus, minus, ...))
  'voltageSource': ['+', '-'],
  'acVoltageSource': ['+', '-'],
  'pulseVoltageSource': ['+', '-'],
  'squareWaveVoltageSource': ['+', '-'],
  'sinusoidalVoltageSource': ['+', '-'],
  'pwmVoltageSource': ['+', '-'],
  'triangleWaveSource': ['+', '-'],
  'sawtoothWaveSource': ['+', '-'],
  'currentSource': ['from', 'to'],
  'acCurrentSource': ['from', 'to'],
  'pulseCurrentSource': ['from', 'to'],
  'squareWaveCurrentSource': ['from', 'to'],
  'sinusoidalCurrentSource': ['from', 'to'],
  // diodes
  'diode': ['anode', 'cathode'],
  'led': ['anode', 'cathode'],
  'zener': ['anode', 'cathode'],
  'schottky': ['anode', 'cathode'],
  'photodiode': ['anode', 'cathode'],
  'tvs': ['anode', 'cathode'],
  'tunnel': ['anode', 'cathode'],
  'diac': ['A', 'B'],
  'triac': ['MT1', 'MT2', 'gate'],
  // transistors
  'bjt': ['collector', 'base', 'emitter'],
  'phototransistor': ['collector', 'base', 'emitter'],
  'mosfet': ['drain', 'gate', 'source'],
  'depletionMosfet': ['drain', 'gate', 'source'],
  'enhancementMosfet': ['drain', 'gate', 'source'],
  'jfet': ['drain', 'gate', 'source'],
  'igbt': ['collector', 'gate', 'emitter'],
  // passives with extra pins
  'potentiometer': ['end A', 'wiper', 'end B'],
  'transformer': [
    'primary +',
    'primary -',
    'secondary +',
    'secondary -',
  ],
  'coupledInductors': ['L1 a', 'L1 b', 'L2 a', 'L2 b'],
  // controlled sources (output port first, then control port)
  'vcvs': ['out +', 'out -', 'control +', 'control -'],
  'vccs': ['out +', 'out -', 'control +', 'control -'],
  'cccs': ['out +', 'out -'],
  'ccvs': ['out +', 'out -'],
  // op-amps and comparators
  'idealOpAmp': ['non-inverting (+)', 'inverting (-)', 'output'],
  'nonIdealOpAmp': ['non-inverting (+)', 'inverting (-)', 'output'],
  'lm741': ['non-inverting (+)', 'inverting (-)', 'output'],
  'lm358': ['non-inverting (+)', 'inverting (-)', 'output'],
  'tl081': ['non-inverting (+)', 'inverting (-)', 'output'],
  'railToRailOpAmp': ['non-inverting (+)', 'inverting (-)', 'output'],
  'comparator': ['non-inverting (+)', 'inverting (-)', 'output'],
  'schmittTrigger': ['non-inverting (+)', 'inverting (-)', 'output'],
  'poweredOpAmp': [
    'non-inverting (+)',
    'inverting (-)',
    'output',
    'V+ supply',
    'V- supply',
  ],
  // electromechanical / switches
  'relay': ['coil a', 'coil b', 'contact a', 'contact b'],
  'spdtSwitch': ['common', 'throw A', 'throw B'],
  'dpdtSwitch': [
    'pole A',
    'A throw 1',
    'A throw 2',
    'pole B',
    'B throw 1',
    'B throw 2',
  ],
  'analogSwitch': ['terminal a', 'terminal b', 'control'],
  'voltageControlledSwitch': ['terminal a', 'terminal b', 'control'],
  'currentControlledSwitch': ['terminal a', 'terminal b', 'control'],
  // behavioural blocks with a documented hookup
  'timer555': ['VCC', 'GND', 'trigger', 'threshold', 'output', 'discharge'],
  'voltageRegulator': ['input', 'output', 'ground'],
  'adjustableVoltageRegulator': ['input', 'output', 'ground'],
};

/// Caveats the model must respect for specific parts.
const Map<String, String> kAnalogNotes = {
  'timer555':
      'live comparator/latch model (pins VCC, GND, trigger, threshold, output, discharge): wire the usual external R/C network, with discharge between the timing resistors, to build a real astable or monostable',
  'battery': 'polarity convention not guaranteed; prefer "DC voltage source" for supplies',
  'generator': 'prefer "DC voltage source" for supplies',
  'photovoltaic': 'still a static current-source equivalent',
  'relay': 'live: contacts follow the coil current (pull-in/drop-out with delay); params.closed forces the contacts shut',
  'potentiometer': 'params.position 0..1 is the wiper position',
  'ldr':
      'light-dependent resistor: R = referenceOhms * (lux/referenceLux)^-gamma, so more light = lower resistance (10 lux = 10 kOhm, 1000 lux = about 400 Ohm, 0.1 lux = about 50 kOhm). params.lux is the light level; make it a learner adjustable to show a light sensor',
};

/// Engine types of the "advanced analog building blocks" category: behavioural
/// models whose pin roles are not documented in the engine.
const Set<String> kBehaviouralBlocks = {
  'differentialAmplifier',
  'instrumentationAmplifier',
  'currentMirror',
  'voltageReference',
  'oscillator',
  'activeLowPassFilter',
  'activeHighPassFilter',
  'bandPassFilter',
  'bandStopFilter',
  'integrator',
  'differentiator',
  'rectifier',
  'clipper',
  'clamper',
  'peakDetector',
  'sampleAndHold',
  'chargePump',
  'phaseLockedLoop',
};

List<String> _genericRoles(int count) => [
  for (var i = 0; i < count; i++) 'pin$i',
];

/// One catalogue entry as sent to the Edge Function.
Map<String, dynamic> _entry(
  ComponentDef def, {
  required List<String> pins,
  String? note,
}) => <String, dynamic>{
  'type': def.type,
  'pins': pins,
  'params': {
    for (final e in def.defaultParams.entries)
      if (e.value is num || e.value is bool || e.value is String)
        e.key: e.value,
  },
  if (def.isGround) 'ground': true,
  if (note != null) 'note': note,
};

/// The parts the assistant may use, with exact type names, pin roles and
/// parameter keys/defaults. Generated from the live palettes, so it cannot
/// drift from what [decodeCircuit] accepts.
List<Map<String, dynamic>> buildAssistantCatalogue({
  required bool digital,
  bool mixed = false,
}) {
  if (mixed) {
    return [
      ...buildAssistantCatalogue(digital: false),
      for (final def in kDigitalPalette)
        if (!def.isLabel)
          {
            ..._entry(
              def,
              pins: kDigitalPartByEngineType[def.engineType]?.pinNames ??
                  _genericRoles(def.pins.length),
              note: _mixedNote(def.engineType),
            ),
            'type': serializedTypeName(def, mixed: true),
          },
      _entry(
        kIcPortDef,
        pins: const ['pin'],
        note: 'port of a custom IC; only used inside IC definitions',
      ),
      for (final ic in CustomIcLibrary.instance.all)
        _entry(
          ic.def,
          pins: ic.def.pinNames.isNotEmpty
              ? ic.def.pinNames
              : _genericRoles(ic.def.pins.length),
          note: 'user-made custom IC',
        ),
    ];
  }
  if (digital) {
    return [
      for (final def in kDigitalPalette)
        _entry(
          def,
          pins: kDigitalPartByEngineType[def.engineType]?.pinNames ??
              _genericRoles(def.pins.length),
        ),
    ];
  }
  return [
    for (final def in kComponentPalette)
      _entry(
        def,
        pins: def.isGround
            ? const ['ground']
            : (kAnalogPinRoles[def.engineType] ??
                  (def.pins.length == 2
                      ? const ['A', 'B']
                      : _genericRoles(def.pins.length))),
        note: kBehaviouralBlocks.contains(def.engineType)
            ? 'behavioural model with undocumented pin roles; avoid unless the user asks for it'
            : kAnalogNotes[def.engineType],
      ),
  ];
}

String? _mixedNote(String? engineType) => switch (engineType) {
  'dgMcu' =>
    'Arduino-style microcontroller; the "code" param is an Arduino C++ sketch '
        '(setup/loop, pinMode, digitalWrite, analogWrite PWM, analogRead, '
        'Serial). Pins D0-D13, A0-A5, 5V, GND. Give it 5V and GND.',
  'dgCpu' =>
    'VS8 8-bit microprocessor; the "code" param is VS8 assembly. Wire its '
        'A bus and D bus to RAM 256x8 and I/O parts.',
  'dgKeypad' =>
    '4x4 matrix keypad driven from the computer keyboard. The MCU drives the '
        'columns C1-C4 low one at a time and reads rows R1-R4 (rows rest high).',
  'dgLcd16x4' =>
    '16x4 character LCD (HD44780). Wire RS, E and D4-D7 to MCU pins and use '
        'LiquidCrystal lcd(rs, en, d4, d5, d6, d7) in the sketch.',
  _ => null,
};
