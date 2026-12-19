import 'package:flutter/foundation.dart';

/// Serial output and errors of every microcontroller in the circuit,
/// keyed by part label. The serial monitor listens to this.
class McuConsole extends ChangeNotifier {
  static const int maxChars = 30000;

  final Map<String, String> _text = {};
  final Map<String, String> _errors = {};

  String textOf(String label) => _text[label] ?? '';
  String? errorOf(String label) => _errors[label];

  bool get isEmpty => _text.isEmpty && _errors.isEmpty;

  void add(String label, String text) {
    if (text.isEmpty) return;
    var t = (_text[label] ?? '') + text;
    if (t.length > maxChars) t = t.substring(t.length - maxChars);
    _text[label] = t;
    notifyListeners();
  }

  void setError(String label, String message) {
    _errors[label] = message;
    notifyListeners();
  }

  void clearLabel(String label) {
    final had = _text.remove(label) != null;
    final hadErr = _errors.remove(label) != null;
    if (had || hadErr) notifyListeners();
  }

  void clear() {
    if (isEmpty) return;
    _text.clear();
    _errors.clear();
    notifyListeners();
  }
}
