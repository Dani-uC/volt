// unit_prefix.dart
//
// SI prefix helpers shared by the properties panel (prefix picker) and the
// on-canvas value dial.

import 'dart:math' as math;

/// Prefix exponents offered in the picker: p n µ m (none) k M G.
const List<int> kPrefixExps = <int>[-12, -9, -6, -3, 0, 3, 6, 9];

String prefixSymbol(int exp) => switch (exp) {
  -12 => 'p',
  -9 => 'n',
  -6 => 'µ',
  -3 => 'm',
  3 => 'k',
  6 => 'M',
  9 => 'G',
  _ => '',
};

/// Units that get a prefix picker in the panel.
const Set<String> kPrefixUnits = {
  'Ω',
  'F',
  'H',
  'V',
  'A',
  'Hz',
  's',
  'S',
  'W',
};

bool unitTakesPrefix(String unit) => kPrefixUnits.contains(unit);

double _pow10(int e) => math.pow(10.0, e).toDouble();

/// Value in base units -> number shown with prefix exponent [exp].
double fromBase(double value, int exp) =>
    exp >= 0 ? value / _pow10(exp) : value * _pow10(-exp);

/// Number shown with prefix exponent [exp] -> value in base units.
double toBase(double mantissa, int exp) =>
    exp >= 0 ? mantissa * _pow10(exp) : mantissa / _pow10(-exp);

/// The prefix that shows [value] as a number between 1 and 999.
int bestPrefixExp(double value) {
  if (!value.isFinite || value == 0) return 0;
  final e = (math.log(value.abs()) / math.ln10 / 3).floor() * 3;
  return e.clamp(-12, 9).toInt();
}

/// Number text without trailing zeros: 4.7, 100, 0.0225.
String formatMantissa(double m) {
  if (!m.isFinite) return '0';
  var s = m.abs() >= 1e6 || (m != 0 && m.abs() < 1e-4)
      ? m.toStringAsExponential(4)
      : m.toStringAsPrecision(6);
  if (s.contains('e')) return s;
  if (s.contains('.')) {
    s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }
  return s;
}

/// "4.7 kΩ" style text for [value] in [unit] with the best prefix.
String formatWithPrefix(double value, String unit) {
  final e = bestPrefixExp(value);
  return '${formatMantissa(fromBase(value, e))} ${prefixSymbol(e)}$unit';
}
