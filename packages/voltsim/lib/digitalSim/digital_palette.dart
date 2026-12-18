import 'package:material_ui/material_ui.dart';

import '../voltSim/circuit_model.dart';
import '../voltSim/component_palette.dart' show kTextLabelComponent;
import 'engine/digital_parts_info.dart';

/// True for parts that belong to the digital simulator.
bool isDigitalDef(ComponentDef def) =>
    def.engineType != null &&
    kDigitalPartByEngineType.containsKey(def.engineType);

/// Footprint and pin positions for a digital part. Pins sit on whole grid
/// units; inputs on the left edge, outputs on the right (the displays and a
/// few sources use other layouts). Derived from the part table, so the
/// palette and the engine cannot disagree about pin order.
ComponentDef digitalDefFor(DigitalPartInfo info) {
  final nIn = info.inputs.length;
  final nOut = info.outputs.length;
  late final Size size;
  late final List<Offset> pins;

  switch (info.engineType) {
    case 'dgLed':
      size = const Size(4, 2);
      pins = const [Offset(0, 1)];
    case 'dgSevenSeg':
      // a b c d along the top, e f g dp along the bottom.
      size = const Size(8, 8);
      pins = const [
        Offset(1, 0),
        Offset(3, 0),
        Offset(5, 0),
        Offset(7, 0),
        Offset(1, 8),
        Offset(3, 8),
        Offset(5, 8),
        Offset(7, 8),
      ];
    case 'dgToggle':
      size = const Size(4, 2);
      pins = const [Offset(4, 1)];
    case 'dgClock':
      size = const Size(6, 4);
      pins = const [Offset(6, 2)];
    case 'dgConst0':
    case 'dgConst1':
    case 'dgPullUp':
    case 'dgPullDown':
      size = const Size(2, 2);
      pins = const [Offset(2, 1)];
    default:
      final rows = nIn > nOut ? nIn : nOut;
      final height = (rows < 1 ? 1 : rows) * 2.0 + 2.0;
      final isGate = info.category == kCatGates;
      final width = isGate ? 6.0 : 8.0;
      double yFor(int i, int n) => (height - 2.0 * (n - 1)) / 2.0 + 2.0 * i;
      size = Size(width, height);
      pins = [
        for (var i = 0; i < nIn; i++) Offset(0, yFor(i, nIn)),
        for (var i = 0; i < nOut; i++) Offset(width, yFor(i, nOut)),
      ];
  }

  return ComponentDef(
    type: info.type,
    size: size,
    pins: pins,
    engineType: info.engineType,
    defaultParams: Map<String, dynamic>.of(info.params),
    defaultRotationQuarterTurns: 0,
  );
}

/// Every digital part as a placeable definition, in palette order.
final List<ComponentDef> kDigitalPalette = [
  for (final info in kDigitalParts) digitalDefFor(info),
];

/// Palette entries grouped for the parts drawer, in category order.
final List<MapEntry<String, List<ComponentDef>>> kDigitalCategories = [
  for (final category in kDigitalCategoryOrder)
    MapEntry(category, [
      for (var i = 0; i < kDigitalParts.length; i++)
        if (kDigitalParts[i].category == category) kDigitalPalette[i],
    ]),
  MapEntry('Annotations', [kTextLabelComponent]),
];
