// component_limits.dart
//
// Operating limits of parts.
//
//  * Blow limits: exceed them for a moment and the part is destroyed (it
//    becomes an open circuit and is drawn red until it is replaced or the
//    simulation is reset).
//  * Minimums: below them the part does nothing (an LED stays dark, a motor
//    does not turn).
//
// Every limit is an ordinary parameter, so it shows up in the properties
// panel and can be edited per part.

import 'circuit_model.dart';

/// Parameter that marks a destroyed part.
const String kBlownKey = 'blown';

enum LimitKind { current, power, voltage }

class LimitSpec {
  const LimitSpec(this.key, this.kind, this.defaultValue);
  final String key;
  final LimitKind kind;
  final double defaultValue;
}

/// Blow limits by engine type (two-terminal parts only: a destroyed part
/// becomes an open circuit).
const Map<String, List<LimitSpec>> kBlowLimits = {
  'led': [LimitSpec('maxCurrent', LimitKind.current, 0.030)],
  'diode': [LimitSpec('maxCurrent', LimitKind.current, 1.0)],
  'schottky': [LimitSpec('maxCurrent', LimitKind.current, 1.0)],
  'zener': [LimitSpec('powerRating', LimitKind.power, 0.5)],
  'resistor': [LimitSpec('powerRating', LimitKind.power, 0.25)],
  'capacitor': [LimitSpec('maxVoltage', LimitKind.voltage, 50.0)],
};

/// "Will not work below this" thresholds (parameter key -> default).
const Map<String, Map<String, double>> kMinimums = {
  'led': {'minCurrent': 0.0002},
  'dcMotor': {'minCurrent': 0.005},
  'acMotor': {'minCurrent': 0.005},
};

/// Parameters that only the limit model reads. The solver never sees them.
const Set<String> kLimitParamKeys = {
  'maxCurrent',
  'powerRating',
  'maxVoltage',
  'minCurrent',
  kBlownKey,
};

bool canBlow(String? engineType) =>
    engineType != null && kBlowLimits.containsKey(engineType);

/// Default limit parameters merged into a part's default params.
Map<String, dynamic> limitDefaults(String engineType) => {
  for (final s in kBlowLimits[engineType] ?? const <LimitSpec>[])
    s.key: s.defaultValue,
  ...?kMinimums[engineType],
};

bool isBlown(PlacedComponent c) => c.params[kBlownKey] == true;

double _limit(PlacedComponent c, LimitSpec s) {
  final v = c.params[s.key];
  return v is num && v > 0 ? v.toDouble() : s.defaultValue;
}

/// Minimum threshold [key] of [c] (falls back to the type default).
double minimumOf(PlacedComponent c, String key, double fallback) {
  final v = c.params[key];
  return v is num && v >= 0 ? v.toDouble() : fallback;
}

String _si(double v, String unit) {
  final a = v.abs();
  if (a >= 1) return '${v.toStringAsFixed(2)} $unit';
  if (a >= 1e-3) return '${(v * 1e3).toStringAsFixed(1)} m$unit';
  return '${(v * 1e6).toStringAsFixed(0)} µ$unit';
}

/// Why [c] is being over-stressed right now, or null when it is within its
/// limits. [current] / [voltage] are the live readings.
String? overstress(PlacedComponent c, {double? current, double? voltage}) {
  final specs = kBlowLimits[c.def.engineType];
  if (specs == null) return null;
  for (final s in specs) {
    switch (s.kind) {
      case LimitKind.current:
        if (current == null) break;
        // Forward current only: reverse leakage never blows a diode.
        final limit = _limit(c, s);
        if (current > limit) {
          return '${c.label} carried ${_si(current, 'A')} '
              '(limit ${_si(limit, 'A')})';
        }
      case LimitKind.power:
        if (current == null || voltage == null) break;
        final limit = _limit(c, s);
        final p = (current * voltage).abs();
        if (p > limit) {
          return '${c.label} dissipated ${_si(p, 'W')} '
              '(rating ${_si(limit, 'W')})';
        }
      case LimitKind.voltage:
        if (voltage == null) break;
        final limit = _limit(c, s);
        if (voltage.abs() > limit) {
          return '${c.label} saw ${_si(voltage.abs(), 'V')} '
              '(rating ${_si(limit, 'V')})';
        }
    }
  }
  return null;
}
