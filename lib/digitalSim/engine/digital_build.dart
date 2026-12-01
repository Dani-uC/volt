import 'digital_circuit.dart';
import 'digital_elements.dart';
import 'digital_parts_info.dart';

/// One placed part, already flattened to net ids.
class DigitalSpec {
  const DigitalSpec(
    this.engineType,
    this.label,
    this.nets, [
    this.params = const {},
  ]);

  final String engineType;
  final String label;

  /// Net id per pin, in the part's pin order (-1 = unconnected).
  final List<int> nets;
  final Map<String, dynamic> params;
}

/// Builds a runnable circuit. Throws [ArgumentError] for unknown parts or
/// a pin count that does not match the part.
DigitalCircuit buildDigitalCircuit(int netCount, List<DigitalSpec> specs) {
  final elements = <DigitalElement>[];
  for (final spec in specs) {
    final info = kDigitalPartByEngineType[spec.engineType];
    if (info == null) {
      throw ArgumentError.value(
        spec.engineType,
        'engineType',
        'Unknown digital part.',
      );
    }
    final element = buildDigitalElement(
      spec.engineType,
      spec.label,
      spec.nets,
      Map<String, dynamic>.of(spec.params),
    );
    if (element == null) {
      final allowed = kPinCountsByEngineType[spec.engineType]!.toList()..sort();
      throw ArgumentError(
        '${spec.label}: ${spec.engineType} needs ${allowed.join(' or ')} '
        'pins, got ${spec.nets.length}.',
      );
    }
    elements.add(element);
  }
  return DigitalCircuit(netCount: netCount, elements: elements);
}
