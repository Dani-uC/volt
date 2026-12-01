/// Engineering-notation helpers for the lesson window ("3 kΩ", "1.50 mA").
library;

const List<(double, String)> _prefixes = [
  (1e9, 'G'),
  (1e6, 'M'),
  (1e3, 'k'),
  (1.0, ''),
  (1e-3, 'm'),
  (1e-6, 'µ'),
  (1e-9, 'n'),
  (1e-12, 'p'),
];

/// Formats [value] with an SI prefix.
///
/// [trim] drops trailing zeros ("3 kΩ"); otherwise three significant figures
/// are kept ("1.50 mA").
String formatEng(double value, String unit, {bool trim = false}) {
  if (value.isNaN || value.isInfinite) return '— $unit';
  if (value == 0) return '0 $unit';
  final a = value.abs();
  for (final (scale, prefix) in _prefixes) {
    if (a >= scale * 0.9995) {
      final scaled = value / scale;
      return '${_digits(scaled, trim)} $prefix$unit';
    }
  }
  return '${value.toStringAsExponential(2)} $unit';
}

String _digits(double v, bool trim) {
  final a = v.abs();
  final s = a >= 100
      ? v.toStringAsFixed(0)
      : a >= 10
      ? v.toStringAsFixed(1)
      : v.toStringAsFixed(2);
  if (!trim) return s;
  if (!s.contains('.')) return s;
  return s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
}

/// Parses "4.7k", "10 kΩ", "2m", "1e-6" → base units. Null if not a number.
double? parseEng(String input) {
  var s = input.trim();
  if (s.isEmpty) return null;
  s = s
      .replaceAll('Ω', '')
      .replaceAll('ohms', '')
      .replaceAll('ohm', '')
      .replaceAll('µ', 'u')
      .trim();
  final m = RegExp(r'^([+-]?\d*\.?\d+(?:[eE][+-]?\d+)?)\s*([GMkKmunp]?)[A-Za-z]*$')
      .firstMatch(s);
  if (m == null) return double.tryParse(s);
  final base = double.tryParse(m.group(1)!);
  if (base == null) return null;
  const mult = {
    'G': 1e9,
    'M': 1e6,
    'k': 1e3,
    'K': 1e3,
    '': 1.0,
    'm': 1e-3,
    'u': 1e-6,
    'n': 1e-9,
    'p': 1e-12,
  };
  return base * (mult[m.group(2)] ?? 1.0);
}
