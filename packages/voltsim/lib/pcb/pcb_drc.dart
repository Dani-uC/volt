import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'pcb_footprints.dart';
import 'pcb_layout.dart';
import 'pcb_objects.dart';
import 'pcb_pour.dart';
import 'pcb_routing.dart';

enum CopperKind { pad, track, via }

/// One piece of copper on the board, with its net and the layers it is on.
class CopperItem {
  const CopperItem({
    required this.shape,
    required this.net,
    required this.mask,
    required this.kind,
    required this.label,
  });

  final CopperShape shape;

  /// Net name. Pads that are not in any net get a name of their own, so
  /// nothing may touch them.
  final String net;

  /// One bit per copper layer, see [layerBit].
  final int mask;
  final CopperKind kind;

  /// Short name for messages: "R1/2", "Track 7", "Via 3".
  final String label;
}

/// One problem the design-rule check found.
class DrcIssue {
  const DrcIssue(this.kind, this.message, this.at);

  /// 'short', 'clearance', 'edge', 'width', 'via', 'unrouted'.
  final String kind;
  final String message;

  /// Board position in mm, for jumping to it.
  final Offset at;
}

/// Air wire still waiting for a track.
class AirWire {
  const AirWire(this.a, this.b, this.net);
  final Offset a, b;
  final String net;
}

class PcbDrc {
  PcbDrc._();

  /// The layers a pad's copper is on.
  static int padMask(PlacedPart part, PcbPad pad, [int layers = 2]) =>
      pad.isThrough ? (1 << layers) - 1 : layerBit(part.side);

  /// The copper area of a pad on its part, as placed and turned.
  static CopperShape padShape(PlacedPart part, PcbPad pad) {
    final c = part.padPosition(pad);
    final quarter = (part.rotation ~/ 90).isOdd;
    final w = quarter ? pad.h : pad.w;
    final h = quarter ? pad.w : pad.h;
    switch (pad.shape) {
      case PadShape.rect:
        return CopperShape.rect(Rect.fromCenter(center: c, width: w, height: h));
      case PadShape.circle:
        return CopperShape.capsule(c, c, math.min(w, h) / 2);
      case PadShape.oval:
        final r = math.min(w, h) / 2;
        final half = (math.max(w, h) - math.min(w, h)) / 2;
        final d = w >= h ? Offset(half, 0) : Offset(0, half);
        return CopperShape.capsule(c - d, c + d, r);
    }
  }

  /// Every piece of copper: through-hole pads and vias on both layers,
  /// surface-mount pads on their part's side, each track segment on its own.
  static List<CopperItem> items(PcbLayout l) {
    final out = <CopperItem>[];
    for (final part in l.parts) {
      for (final pad in part.footprint.pads) {
        final key = '${part.ref}/${pad.number}';
        out.add(
          CopperItem(
            shape: padShape(part, pad),
            net: l.padNet[key] ?? '~$key',
            mask: padMask(part, pad, l.copperLayers),
            kind: CopperKind.pad,
            label: key,
          ),
        );
      }
    }
    for (final t in l.tracks) {
      for (var i = 1; i < t.points.length; i++) {
        out.add(
          CopperItem(
            shape: CopperShape.capsule(t.points[i - 1], t.points[i], t.width / 2),
            net: t.net,
            mask: layerBit(t.layer),
            kind: CopperKind.track,
            label: 'Track ${t.id}',
          ),
        );
      }
    }
    for (final v in l.vias) {
      out.add(
        CopperItem(
          shape: CopperShape.capsule(v.at, v.at, v.diameter / 2),
          net: v.net,
          mask: (1 << l.copperLayers) - 1,
          kind: CopperKind.via,
          label: 'Via ${v.id}',
        ),
      );
    }
    return out;
  }

  // ------------------------------------------------------------------
  // connectivity
  // ------------------------------------------------------------------

  static const _touch = 0.0005;

  static int _find(List<int> parent, int i) {
    while (parent[i] != i) {
      parent[i] = parent[parent[i]];
      i = parent[i];
    }
    return i;
  }

  /// For each item, the id of the group of touching copper it belongs to.
  static List<int> groups(List<CopperItem> items, [List<PourFill> fills = const []]) {
    final parent = List<int>.generate(items.length, (i) => i);
    final boxes = [for (final it in items) it.shape.bounds.inflate(0.01)];
    for (var i = 0; i < items.length; i++) {
      for (var j = i + 1; j < items.length; j++) {
        if (items[i].mask & items[j].mask == 0) continue;
        if (!boxes[i].overlaps(boxes[j])) continue;
        if (items[i].shape.gapTo(items[j].shape) <= _touch) {
          final a = _find(parent, i), b = _find(parent, j);
          if (a != b) parent[a] = b;
        }
      }
    }
    // A pour joins everything each of its pieces touches.
    for (final f in fills) {
      for (final island in f.islands) {
        for (final i in island.skip(1)) {
          final a = _find(parent, island.first), b = _find(parent, i);
          if (a != b) parent[a] = b;
        }
      }
    }
    return [for (var i = 0; i < items.length; i++) _find(parent, i)];
  }

  static PcbLayout? _cacheLayout;
  static int _cacheSig = 0;
  static List<AirWire> _cacheWires = const [];

  /// Connections that still need copper: for every net, the closest pads
  /// that join the separate islands of that net. Reused until the board
  /// changes.
  static List<AirWire> airWires(PcbLayout l) {
    final sig = l.signature;
    if (identical(_cacheLayout, l) && _cacheSig == sig) return _cacheWires;
    final items = PcbDrc.items(l);
    final group = groups(items, PourFiller.fill(l));

    // Pad centres, grouped by net.
    final byNet = <String, List<(Offset, int)>>{};
    for (var i = 0; i < items.length; i++) {
      final it = items[i];
      if (it.kind != CopperKind.pad || it.net.startsWith('~')) continue;
      final c = it.shape.box?.center ??
          Offset(
            (it.shape.a.dx + it.shape.b.dx) / 2,
            (it.shape.a.dy + it.shape.b.dy) / 2,
          );
      byNet.putIfAbsent(it.net, () => []).add((c, group[i]));
    }

    final wires = <AirWire>[];
    for (final e in byNet.entries) {
      final pads = e.value;
      if (pads.length < 2) continue;
      final joined = <int>{pads.first.$2};
      var progress = true;
      while (progress) {
        progress = false;
        var best = double.infinity;
        (Offset, int)? from, to;
        for (final a in pads) {
          if (!joined.contains(a.$2)) continue;
          for (final b in pads) {
            if (joined.contains(b.$2)) continue;
            final d = (a.$1 - b.$1).distanceSquared;
            if (d < best) {
              best = d;
              from = a;
              to = b;
            }
          }
        }
        if (from != null && to != null) {
          wires.add(AirWire(from.$1, to.$1, e.key));
          joined.add(to.$2);
          progress = true;
        }
      }
    }
    _cacheLayout = l;
    _cacheSig = sig;
    _cacheWires = wires;
    return wires;
  }

  // ------------------------------------------------------------------
  // design rule check
  // ------------------------------------------------------------------

  static Offset _centre(CopperShape s) => s.bounds.center;

  static List<DrcIssue> run(PcbLayout l, [DesignRules? custom]) {
    final rules = custom ?? l.rules;
    final issues = <DrcIssue>[];

    // Track widths and via sizes.
    for (final t in l.tracks) {
      if (t.width < rules.minTrackWidth - 1e-9) {
        issues.add(
          DrcIssue(
            'width',
            'Track ${t.id} (${t.net}) is ${t.width.toStringAsFixed(2)} mm wide; '
                'the minimum is ${rules.minTrackWidth.toStringAsFixed(2)} mm.',
            t.start,
          ),
        );
      }
    }
    for (final v in l.vias) {
      final ring = (v.diameter - v.drill) / 2;
      if (v.drill < rules.minDrill - 1e-9) {
        issues.add(
          DrcIssue(
            'via',
            'Via ${v.id} drill ${v.drill.toStringAsFixed(2)} mm is smaller than '
                '${rules.minDrill.toStringAsFixed(2)} mm.',
            v.at,
          ),
        );
      }
      if (ring < rules.minAnnularRing - 1e-9) {
        issues.add(
          DrcIssue(
            'via',
            'Via ${v.id} copper ring ${ring.toStringAsFixed(2)} mm is thinner than '
                '${rules.minAnnularRing.toStringAsFixed(2)} mm.',
            v.at,
          ),
        );
      }
    }

    // Copper too close to other nets, or short-circuited.
    final items = PcbDrc.items(l);
    final worst = <String, (double, DrcIssue)>{};
    for (var i = 0; i < items.length; i++) {
      final a = items[i];
      final ba = a.shape.bounds.inflate(rules.clearance);
      for (var j = i + 1; j < items.length; j++) {
        final b = items[j];
        if (a.net == b.net) continue;
        if (a.mask & b.mask == 0) continue;
        if (!ba.overlaps(b.shape.bounds)) continue;
        final gap = a.shape.gapTo(b.shape);
        if (gap >= rules.clearance - 1e-9) continue;
        final names = a.label.compareTo(b.label) <= 0
            ? '${a.label} and ${b.label}'
            : '${b.label} and ${a.label}';
        final at = Offset(
          (_centre(a.shape).dx + _centre(b.shape).dx) / 2,
          (_centre(a.shape).dy + _centre(b.shape).dy) / 2,
        );
        final isShort = gap <= _touch;
        final issue = DrcIssue(
          isShort ? 'short' : 'clearance',
          isShort
              ? 'Short circuit: $names touch (${_netName(a.net)} / ${_netName(b.net)}).'
              : 'Too close: $names are ${gap.toStringAsFixed(2)} mm apart; '
                    'the minimum is ${rules.clearance.toStringAsFixed(2)} mm.',
          at,
        );
        final prev = worst[names];
        if (prev == null || gap < prev.$1) worst[names] = (gap, issue);
      }
    }
    for (final w in worst.values) {
      issues.add(w.$2);
    }

    // Copper near or over the board edge.
    final outline = l.outline;
    bool nearEdge(CopperShape s) {
      if (!pointInPolygon(s.bounds.center, outline)) return true;
      for (var i = 0; i < outline.length; i++) {
        final edge = CopperShape.capsule(outline[i], outline[(i + 1) % outline.length], 0);
        if (s.gapTo(edge) < rules.edgeClearance - 1e-9) return true;
      }
      return false;
    }

    final edgeSeen = <String>{};
    for (final it in items) {
      final b = it.shape.bounds;
      if (nearEdge(it.shape)) {
        if (edgeSeen.add(it.label)) {
          issues.add(
            DrcIssue(
              'edge',
              '${it.label} is closer than ${rules.edgeClearance.toStringAsFixed(2)} mm '
                  'to the board edge.',
              b.center,
            ),
          );
        }
      }
    }

    // Holes without copper, and keep-out areas.
    for (final h in l.holes) {
      final core = CopperShape.capsule(h.at, h.at, h.diameter / 2);
      final hit = <String>{};
      for (final it in items) {
        if (it.shape.gapTo(core) < rules.clearance - 1e-9 && hit.add(it.label)) {
          issues.add(DrcIssue('hole', '${it.label} is too close to mounting hole ${h.id}.', h.at));
        }
      }
    }
    for (final k in l.keepouts) {
      final hit = <String>{};
      for (final it in items) {
        if (it.kind == CopperKind.pad) continue;
        if (_inArea(it.shape, k) && hit.add(it.label)) {
          issues.add(DrcIssue('keepout', '${it.label} is inside keep-out area ${k.id}.', it.shape.bounds.center));
        }
      }
    }

    // Connections with no copper yet.
    for (final w in airWires(l)) {
      issues.add(
        DrcIssue(
          'unrouted',
          'Not connected: net ${w.net} still needs a track.',
          Offset((w.a.dx + w.b.dx) / 2, (w.a.dy + w.b.dy) / 2),
        ),
      );
    }
    return issues;
  }

  static bool _inArea(CopperShape s, PcbKeepout k) {
    if (pointInPolygon(s.a, k.points) || pointInPolygon(s.b, k.points)) return true;
    for (var i = 0; i < k.points.length; i++) {
      final edge = CopperShape.capsule(k.points[i], k.points[(i + 1) % k.points.length], 0);
      if (s.gapTo(edge) <= 0) return true;
    }
    return false;
  }

  static String _netName(String n) => n.startsWith('~') ? 'unconnected pad' : n;
}
