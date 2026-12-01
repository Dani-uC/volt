import 'circuit_model.dart';
import 'voltSim_Engine/sim_controller.dart';

/// One labelled quantity, e.g. ("Ic", 2.1e-3, "A").
class TransistorValue {
  const TransistorValue(this.name, this.value, this.unit);
  final String name;
  final double value;
  final String unit;
}

/// Live operating point of one transistor.
class TransistorReadout {
  const TransistorReadout({
    this.id = '',
    required this.label,
    required this.kind,
    required this.region,
    required this.values,
  });

  final String id;
  final String label;
  final String kind; // "NPN BJT", "N-MOSFET", ...
  final String region; // cutoff / active / saturation / ...
  final List<TransistorValue> values;
}

const _transistorTypes = {
  'bjt',
  'phototransistor',
  'mosfet',
  'depletionMosfet',
  'enhancementMosfet',
  'jfet',
  'igbt',
};

bool _flag(PlacedComponent c, String key) => c.params[key] == true;

double? _num(PlacedComponent c, String key) {
  final v = c.params[key];
  return v is num ? v.toDouble() : null;
}

/// Builds the readout for every transistor on [board] from the latest
/// solver snapshot (terminal currents + pin voltages). Terminal order is
/// collector/base/emitter or drain/gate/source; currents are positive INTO
/// the device, which is the convention used here for Ic, Ib, Id and Ig.
List<TransistorReadout> transistorReadouts(
  SimController sim,
  CircuitBoard board, {
  String? onlyId,
}) {
  if (sim.snapshot == null) return const [];
  final out = <TransistorReadout>[];

  for (final c in board.components.values) {
    if (onlyId != null && c.id != onlyId) continue;
    final type = c.def.engineType;
    if (type == null || !_transistorTypes.contains(type)) continue;
    if (c.def.pins.length < 3) continue;

    final v0 = sim.voltageAtPin(PinRef(c.id, 0));
    final v1 = sim.voltageAtPin(PinRef(c.id, 1));
    final v2 = sim.voltageAtPin(PinRef(c.id, 2));
    final i0 = sim.currentAtPin(PinRef(c.id, 0));
    final i1 = sim.currentAtPin(PinRef(c.id, 1));
    final i2 = sim.currentAtPin(PinRef(c.id, 2));
    if (v0 == null || v1 == null || v2 == null) continue;
    if (i0 == null || i1 == null || i2 == null) continue;

    final isBjt = type == 'bjt' || type == 'phototransistor';
    if (isBjt) {
      final pnp = _flag(c, 'isPnp');
      final s = pnp ? -1.0 : 1.0;
      final vbe = s * (v1 - v2);
      final vbc = s * (v1 - v0);
      final vce = s * (v0 - v2);
      const von = 0.5; // junction counts as forward-biased above this
      final beOn = vbe > von;
      final bcOn = vbc > von;
      final region = beOn && bcOn
          ? 'saturation'
          : beOn
          ? 'forward active'
          : bcOn
          ? 'reverse active'
          : 'cutoff';
      final ib = i1.abs();
      final ic = i0.abs();
      out.add(
        TransistorReadout(
          id: c.id,
          label: c.label,
          kind: pnp ? 'PNP BJT' : 'NPN BJT',
          region: region,
          values: [
            TransistorValue('Ic', i0, 'A'),
            TransistorValue('Ib', i1, 'A'),
            TransistorValue('Ie', i2, 'A'),
            TransistorValue('Vbe', vbe, 'V'),
            TransistorValue('Vce', vce, 'V'),
            TransistorValue('Vbc', vbc, 'V'),
            TransistorValue('Vb', v1, 'V'),
            TransistorValue('Vc', v0, 'V'),
            TransistorValue('Ve', v2, 'V'),
            if (ib > 1e-12) TransistorValue('β (Ic/Ib)', ic / ib, ''),
          ],
        ),
      );
      continue;
    }

    // FET family: pins are drain, gate, source (IGBT: collector, gate,
    // emitter).
    final isP = _flag(c, 'isPmos') || _flag(c, 'isPchannel');
    final s = isP ? -1.0 : 1.0;
    final vgs = s * (v1 - v2);
    final vds = s * (v0 - v2);
    final vgd = s * (v1 - v0);

    double? vth;
    String kind;
    switch (type) {
      case 'jfet':
        final vp = _num(c, 'pinchOffVoltage');
        vth = vp == null ? null : -vp.abs(); // N-channel pinch-off is < 0
        kind = isP ? 'P-JFET' : 'N-JFET';
      case 'igbt':
        vth = _num(c, 'vth');
        kind = 'IGBT';
      case 'depletionMosfet':
        final t = _num(c, 'thresholdMagnitude');
        vth = t == null ? null : -t.abs();
        kind = isP ? 'P-MOSFET (depl.)' : 'N-MOSFET (depl.)';
      case 'enhancementMosfet':
        vth = _num(c, 'thresholdMagnitude')?.abs();
        kind = isP ? 'P-MOSFET (enh.)' : 'N-MOSFET (enh.)';
      default:
        vth = _num(c, 'vth');
        kind = isP ? 'P-MOSFET' : 'N-MOSFET';
    }

    String region = 'on';
    if (vth != null) {
      final vov = vgs - vth;
      region = vov <= 0
          ? 'cutoff'
          : (vds < vov ? 'triode / linear' : 'saturation');
    }

    final isIgbt = type == 'igbt';
    out.add(
      TransistorReadout(
        id: c.id,
        label: c.label,
        kind: kind,
        region: region,
        values: [
          TransistorValue(isIgbt ? 'Ic' : 'Ids', i0, 'A'),
          TransistorValue(isIgbt ? 'Ig' : 'Igs', i1, 'A'),
          TransistorValue(isIgbt ? 'Ie' : 'Is', i2, 'A'),
          TransistorValue(isIgbt ? 'Vge' : 'Vgs', vgs, 'V'),
          TransistorValue(isIgbt ? 'Vce' : 'Vds', vds, 'V'),
          TransistorValue(isIgbt ? 'Vgc' : 'Vgd', vgd, 'V'),
          TransistorValue(isIgbt ? 'Vg' : 'Vg', v1, 'V'),
          TransistorValue(isIgbt ? 'Vc' : 'Vd', v0, 'V'),
          TransistorValue(isIgbt ? 'Ve' : 'Vs', v2, 'V'),
          if (vth != null) TransistorValue('Vth', vth, 'V'),
          if (vth != null)
            TransistorValue('Vov (Vgs−Vth)', vgs - vth, 'V'),
        ],
      ),
    );
  }
  return out;
}

/// Whether [c] is a transistor that [transistorReadouts] can describe.
bool isTransistorPart(PlacedComponent c) {
  final t = c.def.engineType;
  return t != null && _transistorTypes.contains(t) && c.def.pins.length >= 3;
}

/// Short type tag drawn next to a transistor on the canvas, e.g. "NPN".
String transistorTypeTag(PlacedComponent c) {
  final isP = _flag(c, 'isPmos') || _flag(c, 'isPchannel');
  switch (c.def.engineType) {
    case 'bjt':
      return _flag(c, 'isPnp') ? 'PNP' : 'NPN';
    case 'phototransistor':
      return _flag(c, 'isPnp') ? 'PNP photo' : 'NPN photo';
    case 'jfet':
      return isP ? 'P-JFET' : 'N-JFET';
    case 'igbt':
      return 'IGBT';
    case 'depletionMosfet':
      return isP ? 'P-MOS depl.' : 'N-MOS depl.';
    case 'enhancementMosfet':
      return isP ? 'P-MOS enh.' : 'N-MOS enh.';
    default:
      return isP ? 'P-MOS' : 'N-MOS';
  }
}
