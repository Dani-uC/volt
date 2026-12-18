import 'package:flutter_test/flutter_test.dart';
import 'package:voltsim/voltSim/component_palette.dart';
import 'package:voltsim/voltSim/voltSim_Engine/component.dart';

void main() {
  test('LDR resistance follows the power law', () {
    final ldr = Photoresistor(1, 0, 10000, 10); // 10 kOhm at 10 lux
    expect(ldr.resistance, closeTo(10000, 1e-6));
    ldr.illuminationLux = 1000;
    expect(ldr.resistance, lessThan(1000)); // brighter = lower
    ldr.illuminationLux = 0.1;
    expect(ldr.resistance, greaterThan(10000)); // darker = higher
  });

  test('palette LDR exposes its light-response settings', () {
    final def = kComponentCatalogue.firstWhere(
      (c) => c.type == 'Photoresistor (LDR)',
    );
    expect(def.defaultParams['lux'], 10.0);
    expect(def.defaultParams['referenceLux'], 10.0);
    expect(def.defaultParams['gamma'], 0.7);
  });
}
