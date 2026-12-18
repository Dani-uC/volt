import 'package:material_ui/material_ui.dart';

/// Colours for logic levels, shared by wires, symbols and the analyzer.
const Color kLogicHigh = Color(0xFF46F0A0);
const Color kLogicLow = Color(0xFF3B7BBF);
const Color kLogicUnknown = Color(0xFFFF5252);
const Color kLogicFloating = Color(0xFF8A94A3);

/// Colour for a pin level: 0, 1, 2 (X), 3 (Z); anything else (unconnected,
/// -1) gets [fallback].
Color logicLevelColor(int level, Color fallback) {
  switch (level) {
    case 0:
      return kLogicLow;
    case 1:
      return kLogicHigh;
    case 2:
      return kLogicUnknown;
    case 3:
      return kLogicFloating;
  }
  return fallback;
}
