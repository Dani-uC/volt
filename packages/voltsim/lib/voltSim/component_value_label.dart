// component_value_label.dart
//
// The one "headline" value shown next to each component on the canvas
// (opposite its name label): 4.7 kΩ, 100 nF, 9 V, 1.2k rpm ...

import 'component_limits.dart';
import 'dart:math' as math;

import 'circuit_model.dart';
import 'voltSim_Engine/scope_trace.dart' as scope;

/// How a part's headline value is read and shown.
class _Headline {
  const _Headline(this.key, this.unit);
  final String key;
  final String unit; // '' => shown as a plain number
}

const Map<String, _Headline> _headlines = {
  'resistor': _Headline('ohms', 'Ω'),
  'capacitor': _Headline('farads', 'F'),
  'inductor': _Headline('henries', 'H'),
  'potentiometer': _Headline('ohms', 'Ω'),
  'variableResistor': _Headline('maxOhms', 'Ω'),
  'ntc': _Headline('r0', 'Ω'),
  'ptc': _Headline('r0', 'Ω'),
  'ldr': _Headline('referenceOhms', 'Ω'),
  'varistor': _Headline('referenceVoltage', 'V'),
  'coupledInductors': _Headline('l1', 'H'),
  'voltageSource': _Headline('volts', 'V'),
  'currentSource': _Headline('amps', 'A'),
  'acVoltageSource': _Headline('rmsVolts', 'V'),
  'acCurrentSource': _Headline('rmsAmps', 'A'),
  'pulseVoltageSource': _Headline('high', 'V'),
  'pulseCurrentSource': _Headline('high', 'A'),
  'squareWaveVoltageSource': _Headline('amplitude', 'V'),
  'squareWaveCurrentSource': _Headline('amplitude', 'A'),
  'pwmVoltageSource': _Headline('amplitude', 'V'),
  'triangleWaveSource': _Headline('amplitude', 'V'),
  'sawtoothWaveSource': _Headline('amplitude', 'V'),
  'sinusoidalVoltageSource': _Headline('amplitude', 'V'),
  'sinusoidalCurrentSource': _Headline('amplitude', 'A'),
  'zener': _Headline('breakdownVoltage', 'V'),
  'photodiode': _Headline('photocurrent', 'A'),
  'tvs': _Headline('breakdownVoltage', 'V'),
  'tunnel': _Headline('peakCurrent', 'A'),
  'diac': _Headline('breakoverVoltage', 'V'),
  'triac': _Headline('gateTriggerVoltage', 'V'),
  'mosfet': _Headline('vth', 'V'),
  'jfet': _Headline('pinchOffVoltage', 'V'),
  'igbt': _Headline('vth', 'V'),
  'phototransistor': _Headline('photocurrent', 'A'),
  'depletionMosfet': _Headline('thresholdMagnitude', 'V'),
  'enhancementMosfet': _Headline('thresholdMagnitude', 'V'),
  'vccs': _Headline('gm', 'S'),
  'ccvs': _Headline('transresistance', 'Ω'),
  'relay': _Headline('coilResistance', 'Ω'),
  'electromagneticCoil': _Headline('windingResistance', 'Ω'),
  'solenoid': _Headline('windingResistance', 'Ω'),
  'electromagneticActuator': _Headline('windingResistance', 'Ω'),
  'magneticCore': _Headline('equivalentResistance', 'Ω'),
  'saturableReactor': _Headline('equivalentResistance', 'Ω'),
  'generator': _Headline('generatedVoltage', 'V'),
  'battery': _Headline('voltage', 'V'),
  'photovoltaic': _Headline('photocurrent', 'A'),
  'electrochemicalCell': _Headline('openCircuitVoltage', 'V'),
  'timer555': _Headline('supplyVoltage', 'V'),
  'voltageRegulator': _Headline('outputVoltage', 'V'),
  'adjustableVoltageRegulator': _Headline('outputVoltage', 'V'),
  'currentMirror': _Headline('referenceResistance', 'Ω'),
  'voltageReference': _Headline('referenceVoltage', 'V'),
  'oscillator': _Headline('frequencyHz', 'Hz'),
  'activeLowPassFilter': _Headline('resistance', 'Ω'),
  'activeHighPassFilter': _Headline('loadResistance', 'Ω'),
  'bandPassFilter': _Headline('inputResistance', 'Ω'),
  'bandStopFilter': _Headline('inputResistance', 'Ω'),
  'integrator': _Headline('inputResistance', 'Ω'),
  'differentiator': _Headline('feedbackResistance', 'Ω'),
  'clipper': _Headline('clampVoltage', 'V'),
  'clamper': _Headline('clampVoltage', 'V'),
  'peakDetector': _Headline('heldVoltage', 'V'),
  'sampleAndHold': _Headline('heldVoltage', 'V'),
  'chargePump': _Headline('outputVoltage', 'V'),
};

/// Parts whose headline is a plain ratio / gain: shown as "×10".
const Map<String, String> _gainKeys = {
  'vcvs': 'gain',
  'cccs': 'gain',
  'differentialAmplifier': 'openLoopGain',
  'instrumentationAmplifier': 'gain',
};

/// Parts with an open / closed state.
const Set<String> _stateParts = {
  'spstSwitch',
  'analogSwitch',
  'voltageControlledSwitch',
  'currentControlledSwitch',
  'fuse',
  'circuitBreaker',
};

const List<String> _ledNames = [
  'Red',
  'Orange',
  'Yellow',
  'Green',
  'Blue',
  'White',
];

/// Engineering format without trailing zeros: "4.7 kΩ", "100 nF", "9 V".
String _fmt(double value, String unit, {int digits = 3}) {
  var s = scope.formatEngineering(value, unit, digits: digits);
  s = s.replaceAllMapped(RegExp(r'(\.\d*?)0+(?= |$)'), (m) => m[1]!);
  s = s.replaceAll(RegExp(r'\.(?= |$)'), '');
  return s.trim();
}

bool isMotorPart(PlacedComponent c) {
  final t = c.def.engineType;
  return t == 'dcMotor' || t == 'acMotor';
}

/// Rotor speed in revolutions per second (always >= 0; direction is
/// separate). DC motors report the real simulated speed [omegaRadPerSec];
/// other motors fall back to a current-based estimate.
double motorRps(
  double current, {
  required bool running,
  double minCurrent = 0.001,
  double? omegaRadPerSec,
}) {
  if (!running) return 0.0;
  if (omegaRadPerSec != null) return omegaRadPerSec.abs() / (2.0 * math.pi);
  if (current.abs() <= minCurrent) return 0.0;
  final periodMs = (1000.0 / (1.0 + current.abs() * 2.0)).clamp(180.0, 1000.0);
  return 1000.0 / periodMs;
}

/// Speed text, with the direction the rotor turns on screen when it moves:
/// "1.2k rpm ↻ CW" or "300 rpm ↺ CCW". [clockwise] null = no direction.
String _formatRpm(double rps, {bool? clockwise}) {
  final rpm = rps * 60.0;
  if (rpm < 0.5) return '0 rpm';
  final speed = rpm >= 1000
      ? '${(rpm / 1000).toStringAsFixed(1)}k rpm'
      : '${rpm.round()} rpm';
  if (clockwise == null) return speed;
  return clockwise ? '$speed ↻ CW' : '$speed ↺ CCW';
}

/// Whether the motor turns clockwise as drawn on the canvas: positive speed
/// (or, without a live speed, positive current) spins the rotor clockwise,
/// and a flipped (mirrored) motor turns the other way on screen.
bool? motorTurnsClockwise(
  PlacedComponent c, {
  double current = 0.0,
  double? omegaRadPerSec,
}) {
  final s = omegaRadPerSec ?? current;
  if (s == 0 || s.isNaN) return null;
  final positive = s > 0;
  return c.flipped ? !positive : positive;
}

double? _num(PlacedComponent c, String key) {
  final v = c.params[key];
  return v is num ? v.toDouble() : null;
}

/// Short text for the headline value of [c], or null if it has none.
/// [motorCurrent] / [running] feed the live speed of motors.
String? componentValueLabel(
  PlacedComponent c, {
  double motorCurrent = 0.0,
  bool running = false,
  double? motorOmega,
}) {
  final type = c.def.engineType;
  if (type == null) return null;
  if (isBlown(c)) return 'BLOWN';

  if (isMotorPart(c)) {
    return _formatRpm(
      motorRps(
        motorCurrent,
        running: running,
        minCurrent: minimumOf(c, 'minCurrent', 0.005),
        omegaRadPerSec: motorOmega,
      ),
      clockwise: motorTurnsClockwise(
        c,
        current: motorCurrent,
        omegaRadPerSec: motorOmega,
      ),
    );
  }

  final headline = _headlines[type];
  if (headline != null) {
    final v = _num(c, headline.key);
    return v == null ? null : _fmt(v, headline.unit, digits: 3);
  }

  final gainKey = _gainKeys[type];
  if (gainKey != null) {
    final v = _num(c, gainKey);
    return v == null ? null : '×${_fmt(v, '')}';
  }

  switch (type) {
    case 'crystal':
      final l = _num(c, 'motionalInductance');
      final cap = _num(c, 'motionalCapacitance');
      if (l == null || cap == null || l <= 0 || cap <= 0) return null;
      return _fmt(
        1.0 / (2 * math.pi * math.sqrt(l * cap)),
        'Hz',
        digits: 4,
      );
    case 'transformer':
      final n = _num(c, 'turnsRatio');
      return n == null ? null : '1:${_fmt(n, '')}';
    case 'bjt':
      final b = _num(c, 'BF');
      return b == null ? null : 'β=${b.round()}';
    case 'led':
      final i = _num(c, 'colorIndex')?.round();
      if (i == null || i < 0 || i >= _ledNames.length) return null;
      return _ledNames[i];
    case 'spdtSwitch':
    case 'dpdtSwitch':
      final p = _num(c, 'position')?.round();
      return p == null ? null : (p == 0 ? 'A' : 'B');
    case 'relay':
      return c.params['closed'] == true ? 'closed' : 'open';
  }
  if (_stateParts.contains(type)) {
    return c.params['closed'] == true ? 'closed' : 'open';
  }
  return null;
}
