import 'package:flutter_test/flutter_test.dart';
import 'package:voltsim/ic/custom_ic.dart';
import 'package:voltsim/voltSim/circuit_model.dart';
import 'package:voltsim/voltSim/component_palette.dart';
import 'package:voltsim/voltSim/voltSim_Engine/netlist_builder.dart';

ComponentDef _def(String type) =>
    kComponentPalette.firstWhere((d) => d.type == type);

void main() {
  test('an IC is flattened into its parts and its pins join the inside', () {
    // Inside: IN --R-- OUT
    final inner = CircuitBoard();
    final pIn = inner.addComponent(kIcPortDef, const Offset(2, 2));
    final pOut = inner.addComponent(kIcPortDef, const Offset(2, 20));
    inner.renameComponent(pIn, 'IN');
    inner.renameComponent(pOut, 'OUT');
    final r = inner.addComponent(_def('Resistor'), const Offset(10, 10));
    inner.addWire(PinRef(pIn, 0), PinRef(r, 0));
    inner.addWire(PinRef(r, 1), PinRef(pOut, 0));

    final ic = CustomIc.fromBoard('Pad', '', inner);
    expect(ic.pinNames, ['IN', 'OUT']);
    CustomIcLibrary.instance.put(ic);

    // Outside: two grounds around the IC instance.
    final outer = CircuitBoard();
    final u = outer.addComponent(ic.def, const Offset(10, 10));
    final g1 = outer.addComponent(_def('Ground'), const Offset(2, 2));
    final g2 = outer.addComponent(_def('Ground'), const Offset(2, 30));
    outer.addWire(PinRef(u, 0), PinRef(g1, 0));
    outer.addWire(PinRef(u, 1), PinRef(g2, 0));

    final flat = flattenCustomIcs(outer);
    expect(
      flat.components.values.where((c) => c.def.engineType == 'resistor'),
      hasLength(1),
    );
    // Original board is untouched.
    expect(outer.components.length, 3);

    final net = buildNetlist(flat);
    expect(net.errors, isEmpty);
    // Wires are netlisted as small resistors too; count only real parts.
    expect(
      net.components.where((c) => c.type == 'resistor' && !c.label.startsWith('__WIRE_')),
      hasLength(1),
    );
  });

  test('IC files round-trip', () {
    final b = CircuitBoard();
    final a = b.addComponent(kIcPortDef, const Offset(2, 2));
    final c = b.addComponent(kIcPortDef, const Offset(2, 10));
    b.renameComponent(a, 'A');
    b.renameComponent(c, 'B');
    final ic = CustomIc.fromBoard('Twin', 'two pins', b);
    final back = CustomIc.decode(ic.encode());
    expect(back.name, 'Twin');
    expect(back.pinNames, ['A', 'B']);
    expect(back.def.pins, hasLength(2));
  });

  test('an IC needs two named pins', () {
    final b = CircuitBoard();
    b.addComponent(kIcPortDef, const Offset(2, 2));
    expect(() => CustomIc.fromBoard('X', '', b), throwsA(isA<CustomIcException>()));
  });
}
