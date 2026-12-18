import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../circuit_model.dart';

/// Lays out an AI-built circuit the way a person would draw the schematic,
/// then re-wires every net along short, straight runs.
///
/// Analog circuits are drawn as a "ladder":
///  * the supply sits upright on the left, + on top;
///  * parts in series run left-to-right along a top rail;
///  * parts that go to ground hang straight down from the rail and meet a
///    Ground symbol at the bottom; columns far apart each get their own
///    Ground symbol (all grounds are the same 0 V node) instead of one long
///    ground wire under the whole circuit;
///  * parts that close a loop (feedback resistors, bypass parts in parallel)
///    are drawn as a bridge above the rail;
///  * transistors, op-amps and other multi-pin parts keep their natural
///    orientation (collector up, inputs on the left, output on the right).
///
/// Digital circuits are drawn in columns from inputs to outputs.
///
/// Wires only express connectivity, so every net is re-wired as a minimum
/// spanning tree over its pins. The circuit is electrically identical; the
/// wires simply join each pin to its nearest neighbour instead of crossing
/// the canvas in whatever order the model listed them.
class SchematicLayout {
  SchematicLayout._(this.parts, this.wires, this.fixed, this.digital);

  final List<PlacedComponent> parts;
  final List<Wire> wires;
  final Set<String> fixed;
  final bool digital;

  static const double _origin = 6;
  static const double _seriesGap = 10; // room for a 6-cell part + pin stubs
  static const double _tightGap = 4;
  static const double _shuntPitch = 4;
  static const double _bridgePitch = 4;
  static const double _feederPad = 11;

  /// Ground drop points this close (in cells) share one Ground symbol.
  static const double _groundShare = 6;
  static const int _maxGrounds = 8;

  /// Positions/rotates [parts] in place (except ids in [fixed]) and returns
  /// the new wire list. Throws [StateError] when the result would not fit;
  /// the caller then falls back to the simple packing layout.
  static List<Wire> run({
    required List<PlacedComponent> parts,
    required List<Wire> wires,
    required Set<String> fixed,
    required bool digital,
    List<PlacedComponent>? addedParts,
  }) {
    final l = SchematicLayout._([...parts], wires, fixed, digital)
      .._canAddGrounds = addedParts != null;
    final movable = parts.where((p) => !fixed.contains(p.id)).toList();
    if (movable.isNotEmpty) {
      if (fixed.isEmpty) {
        if (digital) {
          l._layoutDigital();
        } else {
          l._layoutLadder();
        }
      } else {
        l._placeNearNeighbours(movable);
      }
      l._checkFits();
    }
    addedParts?.addAll(l._added);
    return l._rewire();
  }

  /// Whether the layout may add extra Ground symbols (the caller collects
  /// them through `addedParts`).
  bool _canAddGrounds = false;
  final List<PlacedComponent> _added = [];

  /// Adds a Ground symbol on the ground net (same 0 V node as the others).
  PlacedComponent _addGround(ComponentDef def) {
    var max = 0;
    for (final id in [...parts.map((p) => p.id), ...wires.map((w) => w.id)]) {
      final n = id.length > 1 ? int.tryParse(id.substring(1)) : null;
      if (n != null && n > max) max = n;
    }
    final prefix = parts.isEmpty ? 'c' : parts.first.id.substring(0, 1);
    final labels = {for (final p in parts) p.label};
    var k = 2;
    while (labels.contains('GND$k')) {
      k++;
    }
    final g = PlacedComponent(
      id: '$prefix${max + 1}',
      def: def,
      gridPosition: Offset.zero,
      rotationQuarterTurns: 0,
      label: 'GND$k',
    );
    final net = _groundNets.first;
    final pin = PinRef(g.id, 0);
    parts.add(g);
    _added.add(g);
    _byId[g.id] = g;
    _net[pin] = net;
    (_pinsOfNet[net] ??= []).add(pin);
    return g;
  }

  // -------------------------------------------------------------------
  // nets
  // -------------------------------------------------------------------

  late final Map<String, PlacedComponent> _byId = {
    for (final p in parts) p.id: p,
  };

  late final Map<PinRef, int> _net = _buildNets();
  late final Map<int, List<PinRef>> _pinsOfNet = () {
    final m = <int, List<PinRef>>{};
    _net.forEach((pin, n) => (m[n] ??= []).add(pin));
    for (final l in m.values) {
      l.sort(_comparePins);
    }
    return m;
  }();

  late final Set<int> _groundNets = {
    for (final p in parts)
      if (p.def.isGround) _net[PinRef(p.id, 0)]!,
  };

  Map<PinRef, int> _buildNets() {
    final parent = <PinRef, PinRef>{};
    PinRef find(PinRef x) {
      var r = x;
      while (parent[r] != r) {
        r = parent[r]!;
      }
      var c = x;
      while (parent[c] != r) {
        final n = parent[c]!;
        parent[c] = r;
        c = n;
      }
      return r;
    }

    for (final p in parts) {
      for (var i = 0; i < p.def.pins.length; i++) {
        final ref = PinRef(p.id, i);
        parent[ref] = ref;
      }
    }
    for (final w in wires) {
      if (!parent.containsKey(w.fromRef) || !parent.containsKey(w.toRef)) {
        continue;
      }
      final a = find(w.fromRef), b = find(w.toRef);
      if (a != b) parent[a] = b;
    }
    final ids = <PinRef, int>{};
    final out = <PinRef, int>{};
    final ordered = parent.keys.toList()..sort(_comparePins);
    for (final pin in ordered) {
      final root = find(pin);
      out[pin] = ids.putIfAbsent(root, () => ids.length);
    }
    return out;
  }

  static int _idNum(String id) =>
      int.tryParse(id.length > 1 ? id.substring(1) : '') ?? 1 << 30;

  static int _comparePins(PinRef a, PinRef b) {
    final c = _idNum(a.componentId).compareTo(_idNum(b.componentId));
    if (c != 0) return c;
    final s = a.componentId.compareTo(b.componentId);
    return s != 0 ? s : a.pinIndex.compareTo(b.pinIndex);
  }

  int _netOf(PlacedComponent p, int pin) => _net[PinRef(p.id, pin)]!;
  bool _isGroundNet(int n) => _groundNets.contains(n);

  // -------------------------------------------------------------------
  // geometry helpers
  // -------------------------------------------------------------------

  /// Where pin [i] would land if the part sat at grid (0,0) with [rot].
  static Offset _pinOffset(ComponentDef def, int rot, int i) {
    final probe = PlacedComponent(
      id: '_',
      def: def,
      gridPosition: Offset.zero,
      rotationQuarterTurns: rot,
    );
    return probe.pinWorldPosition(i);
  }

  /// Moves [p] (with rotation [rot]) so that its pin [i] lands on [at].
  static void _putPin(PlacedComponent p, int rot, int i, Offset at) {
    p.rotationQuarterTurns = rot;
    final o = _pinOffset(p.def, rot, i);
    p.gridPosition = Offset(
      (at.dx - o.dx).roundToDouble(),
      (at.dy - o.dy).roundToDouble(),
    );
  }

  static Rect _bounds(PlacedComponent p) {
    final odd = p.rotationQuarterTurns.isOdd;
    final w = odd ? p.def.size.height : p.def.size.width;
    final h = odd ? p.def.size.width : p.def.size.height;
    final c = p.gridPosition +
        Offset(p.def.size.width / 2, p.def.size.height / 2);
    return Rect.fromCenter(center: c, width: w, height: h);
  }

  static Size _extent(ComponentDef def, int rot) =>
      rot.isOdd ? Size(def.size.height, def.size.width) : def.size;

  bool _isSource(PlacedComponent p) {
    final t = p.def.engineType ?? '';
    return t.endsWith('Source') ||
        t == 'battery' ||
        t == 'dgToggle' ||
        t == 'dgClock';
  }

  /// Pins on the left edge of the unrotated footprint (inputs / base / gate).
  static bool _leftPin(ComponentDef def, int i) => def.pins[i].dx == 0;

  /// (top, bottom, side) pin indices for transistor-shaped parts: one pin
  /// on the left edge and two on one vertical line at the top and bottom.
  static (int, int, int)? _transistorPins(ComponentDef def) {
    if (def.pins.length != 3) return null;
    int? t, b, s;
    for (var i = 0; i < 3; i++) {
      final p = def.pins[i];
      if (p.dx == 0) {
        if (s != null) return null;
        s = i;
      } else if (p.dy == 0) {
        t = i;
      } else if (p.dy == def.size.height) {
        b = i;
      }
    }
    if (t == null || b == null || s == null) return null;
    if (def.pins[t].dx != def.pins[b].dx) return null;
    return (t, b, s);
  }

  /// A transistor with its load chain above it and its emitter chain below,
  /// down to ground: drawn as one vertical column. Returns the net the
  /// column hangs from, or null when the parts do not form such a string.
  (int, _Stack)? _traceString(
    PlacedComponent q,
    int top,
    int bottom,
    int side,
    int rot,
    Map<String, _Stack> taken,
  ) {
    final els = <_El>[_El(q, top, bottom, rot, q.def.size.height)];
    final used = <String>{q.id};
    bool free(PlacedComponent r) =>
        r.def.pins.length == 2 &&
        !r.def.isGround &&
        !_isSource(r) &&
        !used.contains(r.id) &&
        !taken.containsKey(r.id);

    // upwards: through nets that only join two parts
    var m = _netOf(q, top);
    if (_isGroundNet(m)) return null;
    for (var guard = 0; guard < 5; guard++) {
      final ps = _pinsOfNet[m]!;
      if (ps.length != 2) break;
      final head = els.first;
      final other = ps.firstWhere(
        (r) => !(r.componentId == head.p.id && r.pinIndex == head.top),
      );
      final r = _byId[other.componentId]!;
      if (other.componentId == head.p.id || !free(r)) break;
      final rb = other.pinIndex, rt = 1 - rb;
      final up = _netOf(r, rt);
      if (_isGroundNet(up)) break;
      els.insert(0, _El(r, rt, rb, rt == 0 ? 1 : 3, 6));
      used.add(r.id);
      m = up;
    }
    final anchor = m;

    // downwards: must reach ground
    var d = _netOf(q, bottom);
    for (var guard = 0; !_isGroundNet(d); guard++) {
      final ps = _pinsOfNet[d]!;
      if (ps.length != 2 || guard > 4) return null;
      final tail = els.last;
      final other = ps.firstWhere(
        (r) => !(r.componentId == tail.p.id && r.pinIndex == tail.bottom),
      );
      final r = _byId[other.componentId]!;
      if (other.componentId == tail.p.id || !free(r)) return null;
      final rt = other.pinIndex, rb = 1 - rt;
      els.add(_El(r, rt, rb, rt == 0 ? 1 : 3, 6));
      used.add(r.id);
      d = _netOf(r, rb);
    }
    return (anchor, _Stack(els)..side = (q, side));
  }

  // -------------------------------------------------------------------
  // analog ladder layout
  // -------------------------------------------------------------------

  void _layoutLadder() {
    final grounds = parts.where((p) => p.def.isGround).toList();
    final others = parts.where((p) => !p.def.isGround).toList()
      ..sort((a, b) => _comparePins(PinRef(a.id, 0), PinRef(b.id, 0)));

    // ---- pick the root net: the + side of a grounded supply ----------
    int? root;
    PlacedComponent? rootSource;
    for (final s in others.where(_isSource)) {
      if (s.def.pins.length != 2) continue;
      final a = _netOf(s, 0), b = _netOf(s, 1);
      if (_isGroundNet(b) && !_isGroundNet(a)) {
        root = a;
        rootSource = s;
        break;
      }
      if (_isGroundNet(a) && !_isGroundNet(b)) {
        root = b;
        rootSource = s;
        break;
      }
    }
    if (root == null) {
      for (final p in others) {
        for (var i = 0; i < p.def.pins.length; i++) {
          if (!_isGroundNet(_netOf(p, i))) {
            root = _netOf(p, i);
            break;
          }
        }
        if (root != null) break;
      }
    }

    // ---- walk the circuit, assigning nets to (lane, column) ----------
    final netSlot = <int, _Slot>{}; // net -> rail position
    final blockSlot = <String, _Slot>{}; // multi-pin part -> position
    final shunts = <int, List<_Stack>>{}; // net -> columns down to ground
    final series = <String, (int from, int to)>{}; // part -> nets
    final bridges = <String, (int a, int b)>{};
    final placed = <String>{};
    final laneNext = <int>[]; // next free column per lane
    // Which nets lead into a multi-pin part's input side: explore those
    // first so a transistor's base / op-amp input sits on its left.
    final feedsInput = <int>{
      for (final p in others)
        if (p.def.pins.length > 2)
          for (var i = 0; i < p.def.pins.length; i++)
            if (_leftPin(p.def, i)) _netOf(p, i),
    };

    // Transistor strings (load above, emitter chain below) are found first
    // and hang from the net at their top as one vertical column.
    final strings = <String, _Stack>{}; // member part -> its column
    final hanging = <int, List<_Stack>>{}; // anchor net -> columns
    for (final q in others) {
      final g = _transistorPins(q.def);
      if (g == null || strings.containsKey(q.id)) continue;
      final (t, b, s) = g;
      final found = _traceString(q, t, b, s, 0, strings) ??
          _traceString(q, b, t, s, 2, strings);
      if (found == null) continue;
      final (anchor, stack) = found;
      for (final e in stack.els) {
        strings[e.p.id] = stack;
      }
      (hanging[anchor] ??= []).add(stack);
    }

    int newLane() {
      laneNext.add(0);
      return laneNext.length - 1;
    }

    _Slot claim(_Slot parent) {
      final col = parent.col + 1;
      final lane =
          laneNext[parent.lane] <= col ? parent.lane : newLane();
      laneNext[lane] = col + 1;
      return _Slot(lane, col);
    }

    void visit(int net) {
      final here = netSlot[net]!;
      final touching = <PlacedComponent>[
        for (final p in others)
          if (!placed.contains(p.id) &&
              !strings.containsKey(p.id) &&
              List.generate(p.def.pins.length, (i) => _netOf(p, i))
                  .contains(net))
            p,
      ];

      // 1. parts from this net to ground (or back onto itself)
      for (final p in touching.where((p) => p.def.pins.length <= 2)) {
        final a = _netOf(p, 0);
        final b = p.def.pins.length == 2 ? _netOf(p, 1) : a;
        final other = a == net ? b : a;
        if (_isGroundNet(other) || other == net) {
          placed.add(p.id);
          final top = a == net ? 0 : 1;
          (shunts[net] ??= []).add(
            _Stack([_El(p, top, 1 - top, top == 0 ? 1 : 3, 6)]),
          );
        }
      }
      // 1b. transistor columns hanging from this net, each with the part
      // that drives its base/gate drawn straight into the side pin
      for (final stack in hanging.remove(net) ?? const <_Stack>[]) {
        for (final e in stack.els) {
          placed.add(e.p.id);
        }
        (shunts[net] ??= []).add(stack);
        final (q, sidePin) = stack.side!;
        final sideNet = _netOf(q, sidePin);
        if (_isGroundNet(sideNet) || netSlot.containsKey(sideNet)) continue;
        for (final r in others) {
          if (placed.contains(r.id) ||
              strings.containsKey(r.id) ||
              r.def.pins.length != 2) {
            continue;
          }
          final ra = _netOf(r, 0), rb = _netOf(r, 1);
          if ((ra == sideNet) == (rb == sideNet)) continue;
          stack.feeder = r;
          placed.add(r.id);
          break;
        }
      }
      // 2. multi-pin parts entered from this net
      final blocks = touching.where((p) => p.def.pins.length > 2).toList();
      for (final p in blocks) {
        if (!placed.add(p.id)) continue;
        final slot = claim(here);
        blockSlot[p.id] = slot;
        // right / top / bottom pins first, so outputs continue the lane
        final pins = List.generate(p.def.pins.length, (i) => i)
          ..sort((x, y) {
            final lx = _leftPin(p.def, x) ? 1 : 0;
            final ly = _leftPin(p.def, y) ? 1 : 0;
            return lx != ly ? lx - ly : x - y;
          });
        for (final i in pins) {
          final n = _netOf(p, i);
          if (_isGroundNet(n) || netSlot.containsKey(n)) continue;
          netSlot[n] = claim(slot);
          visit(n);
        }
      }
      // 3. series parts to new nets; nets feeding an input side first
      final chain = touching
          .where((p) => p.def.pins.length == 2 && !placed.contains(p.id))
          .toList()
        ..sort((x, y) {
          int score(PlacedComponent p) {
            final o = _netOf(p, 0) == net ? _netOf(p, 1) : _netOf(p, 0);
            return feedsInput.contains(o) ? 0 : 1;
          }

          final s = score(x) - score(y);
          return s != 0 ? s : _comparePins(PinRef(x.id, 0), PinRef(y.id, 0));
        });
      for (final p in chain) {
        if (placed.contains(p.id)) continue;
        final a = _netOf(p, 0), b = _netOf(p, 1);
        final other = a == net ? b : a;
        placed.add(p.id);
        if (netSlot.containsKey(other)) {
          bridges[p.id] = (net, other);
          continue;
        }
        netSlot[other] = claim(here);
        series[p.id] = (net, other);
        visit(other);
      }
    }

    if (root != null) {
      netSlot[root] = _Slot(newLane(), 0);
      laneNext[0] = 1;
      visit(root);
    }
    // Islands not reachable from the supply start their own lane.
    for (final p in others) {
      if (placed.contains(p.id)) continue;
      int? start;
      final str = strings[p.id];
      if (str != null) {
        for (final e in hanging.entries) {
          if (e.value.contains(str)) start = e.key;
        }
      }
      for (var i = 0; i < p.def.pins.length && start == null; i++) {
        final n = _netOf(p, i);
        if (!_isGroundNet(n)) {
          start = n;
          break;
        }
      }
      if (start == null) {
        // both ends on ground: hang it off the root column
        placed.add(p.id);
        if (root != null) {
          (shunts[root] ??= []).add(_Stack([_El(p, 0, 1, 1, 6)]));
        }
        continue;
      }
      if (!netSlot.containsKey(start)) {
        final lane = newLane();
        laneNext[lane] = 1;
        netSlot[start] = _Slot(lane, 0);
      }
      visit(start);
      placed.add(p.id);
    }
    if (netSlot.isEmpty) throw StateError('nothing to lay out');

    // keep the supply in the first shunt slot of the root column
    if (rootSource != null) {
      final l = shunts[root];
      if (l != null) {
        final i = l.indexWhere((s) => s.els.first.p == rootSource);
        if (i > 0) l.insert(0, l.removeAt(i));
      }
    }

    // ---- column widths and x positions --------------------------------
    final cols = <int>{
      ...netSlot.values.map((s) => s.col),
      ...blockSlot.values.map((s) => s.col),
    };
    final maxCol = cols.reduce(math.max);
    final width = List<double>.filled(maxCol + 1, 1);
    final seriesInto = List<bool>.filled(maxCol + 1, false);
    netSlot.forEach((net, s) {
      var w = 0.0;
      for (final st in shunts[net] ?? const <_Stack>[]) {
        w += st.slotWidth;
      }
      width[s.col] = math.max(width[s.col], math.max(_shuntPitch, w) - 1);
    });
    blockSlot.forEach((id, s) {
      final e = _extent(_byId[id]!.def, 0);
      width[s.col] = math.max(width[s.col], e.width + 1);
    });
    series.forEach((id, nets) => seriesInto[netSlot[nets.$2]!.col] = true);
    final colX = List<double>.filled(maxCol + 1, 0);
    var x = _origin + 2;
    for (var c = 0; c <= maxCol; c++) {
      if (c > 0) x += seriesInto[c] ? _seriesGap : _tightGap;
      colX[c] = x;
      x += width[c];
    }

    // ---- bridges: stack them above their lane without overlapping ------
    final bridgeLane = <String, int>{};
    final bridgeLevel = <String, int>{};
    final bridgeSpan = <String, (double, double)>{};
    final levelsUsed = <int, List<List<(double, double)>>>{};
    double netX(int n) => colX[netSlot[n]!.col];
    for (final e in bridges.entries) {
      final (a, b) = e.value;
      final xa = netX(a), xb = netX(b);
      final lane = math.min(netSlot[a]!.lane, netSlot[b]!.lane);
      final mid = ((xa + xb) / 2).roundToDouble();
      final span = (mid - 4, mid + 4);
      final levels = levelsUsed[lane] ??= [];
      var lvl = 0;
      while (lvl < levels.length &&
          levels[lvl].any((s) => s.$1 < span.$2 && span.$1 < s.$2)) {
        lvl++;
      }
      if (lvl == levels.length) levels.add([]);
      levels[lvl].add(span);
      bridgeLane[e.key] = lane;
      bridgeLevel[e.key] = lvl;
      bridgeSpan[e.key] = span;
    }

    // ---- lane rails (y) -----------------------------------------------
    final laneCount = laneNext.length;
    final railY = List<double>.filled(laneCount, 0);
    var y = _origin;
    final depth = List<double>.filled(laneCount, 6);
    netSlot.forEach((net, s) {
      for (final st in shunts[net] ?? const <_Stack>[]) {
        depth[s.lane] = math.max(depth[s.lane], st.height);
      }
    });
    for (var lane = 0; lane < laneCount; lane++) {
      final lv = levelsUsed[lane]?.length ?? 0;
      final hasBlock = blockSlot.values.any((s) => s.lane == lane);
      final top = lv > 0 ? 7 + _bridgePitch * (lv - 1) : (hasBlock ? 5 : 2);
      railY[lane] = y + top;
      y = railY[lane] + 3 + depth[lane] + 10;
    }

    // ---- place everything ---------------------------------------------
    netSlot.forEach((net, s) {
      // every column ends on the lane's ground line
      final groundY = railY[s.lane] + 3 + depth[s.lane];
      var cursor = colX[s.col];
      for (final st in shunts[net] ?? const <_Stack>[]) {
        if (st.feederSide == -1) cursor += _feederPad;
        final cx = cursor + 1;
        cursor += _shuntPitch;
        if (st.feederSide == 1) cursor += _feederPad;
        var y = groundY - st.height;
        for (final e in st.els) {
          _putPin(e.p, e.rot, e.top, Offset(cx, y));
          y += e.len + 2;
        }
        final f = st.feeder;
        if (f != null) {
          final (q, sidePin) = st.side!;
          final sp = q.pinWorldPosition(sidePin);
          final sideNet = _netOf(q, sidePin);
          final fp = _netOf(f, 0) == sideNet ? 0 : 1;
          final onLeft = sp.dx < cx;
          // the feeder's side-net pin faces the transistor
          final rot = onLeft ? (fp == 0 ? 2 : 0) : (fp == 0 ? 0 : 2);
          _putPin(f, rot, fp, Offset(sp.dx + (onLeft ? -2 : 2), sp.dy));
        }
      }
    });
    series.forEach((id, nets) {
      final p = _byId[id]!;
      final child = netSlot[nets.$2]!;
      final leftPin = _netOf(p, 0) == nets.$1 ? 0 : 1;
      _putPin(
        p,
        leftPin == 0 ? 0 : 2,
        leftPin,
        Offset(colX[child.col] - 8, railY[child.lane]),
      );
    });
    blockSlot.forEach((id, s) {
      final p = _byId[id]!;
      // align the first left-side pin that is already on a rail net
      int? entry;
      for (var i = 0; i < p.def.pins.length; i++) {
        final n = _netOf(p, i);
        final ns = netSlot[n];
        if (_leftPin(p.def, i) && ns != null && ns.col < s.col) {
          entry = i;
          break;
        }
      }
      if (entry != null) {
        _putPin(p, 0, entry, Offset(colX[s.col], railY[s.lane]));
      } else {
        p.rotationQuarterTurns = 0;
        p.gridPosition = Offset(
          colX[s.col],
          (railY[s.lane] - p.def.size.height / 2).roundToDouble(),
        );
      }
    });
    bridges.forEach((id, nets) {
      final p = _byId[id]!;
      final (a, b) = nets;
      final leftNet = netX(a) <= netX(b) ? a : b;
      final leftPin = _netOf(p, 0) == leftNet ? 0 : 1;
      final span = bridgeSpan[id]!;
      final lane = bridgeLane[id]!;
      _putPin(
        p,
        leftPin == 0 ? 0 : 2,
        leftPin,
        Offset(
          span.$1 + 1,
          railY[lane] - 6 - _bridgePitch * bridgeLevel[id]!,
        ),
      );
    });

    // ---- ground symbols under the supply (or the first grounded part) --
    final drops = <Offset>[];
    for (final p in others) {
      for (var i = 0; i < p.def.pins.length; i++) {
        if (_isGroundNet(_netOf(p, i))) drops.add(p.pinWorldPosition(i));
      }
    }
    drops.sort((a, b) {
      final dy = a.dy.compareTo(b.dy);
      return dy != 0 ? -dy : a.dx.compareTo(b.dx);
    });
    if (rootSource != null) {
      final pin = _netOf(rootSource, 0) == root ? 1 : 0;
      final at = rootSource.pinWorldPosition(pin);
      drops
        ..remove(at)
        ..insert(0, at);
    }
    // Columns far apart each get their own Ground symbol: drop points on
    // the same line within a few cells share one symbol.
    final clusters = <List<Offset>>[];
    if (drops.isNotEmpty) {
      final byLine = [...drops]..sort((a, b) {
          final dy = a.dy.compareTo(b.dy);
          return dy != 0 ? dy : a.dx.compareTo(b.dx);
        });
      for (final d in byLine) {
        final last = clusters.isEmpty ? null : clusters.last;
        if (last != null &&
            (last.last.dy - d.dy).abs() < 0.5 &&
            d.dx - last.last.dx <= _groundShare) {
          last.add(d);
        } else {
          clusters.add([d]);
        }
      }
      // the supply's cluster first, so the original Ground stays under it
      final first = clusters.indexWhere((c) => c.contains(drops.first));
      if (first > 0) clusters.insert(0, clusters.removeAt(first));
    }
    final wanted = math.min(clusters.length, _maxGrounds);
    if (_canAddGrounds &&
        grounds.isNotEmpty &&
        grounds.length < wanted) {
      final taken = [for (final p in others) _bounds(p).deflate(0.01)];
      final spots = <Offset>[];
      for (final c in clusters) {
        if (spots.length >= wanted) break;
        // under the supply, or under the middle of the cluster
        final d = c.contains(drops.first) ? drops.first : c[(c.length - 1) ~/ 2];
        final at = Offset(d.dx, d.dy + 3);
        // a 2x2 symbol hanging from its pin; skip spots that would collide
        // (those pins simply wire to the nearest Ground instead)
        final box = Rect.fromLTWH(at.dx - 1, at.dy, 2, 2).inflate(0.5);
        if (spots.isNotEmpty && taken.any(box.overlaps)) continue;
        taken.add(box);
        spots.add(at);
      }
      if (spots.length > grounds.length) {
        final all = [
          ...grounds,
          for (var i = grounds.length; i < spots.length; i++)
            _addGround(grounds.first.def),
        ];
        for (var g = 0; g < all.length; g++) {
          _putPin(all[g], 0, 0, spots[g]);
        }
        return;
      }
    }

    final fallbackY = railY.last + 14;
    for (var g = 0; g < grounds.length; g++) {
      final Offset pinAt;
      if (drops.isEmpty) {
        pinAt = Offset(_origin + 2 + 4.0 * g, fallbackY);
      } else {
        // spread several ground symbols across the drop points
        final idx = grounds.length == 1
            ? 0
            : (g * (drops.length - 1) / (grounds.length - 1)).round();
        final d = drops[idx];
        pinAt = Offset(d.dx, d.dy + 3);
      }
      _putPin(grounds[g], 0, 0, pinAt);
    }

    // Two grounds on the same drop point would overlap: nudge them apart.
    final seen = <Offset>{};
    for (final g in grounds) {
      while (!seen.add(g.gridPosition)) {
        g.gridPosition += const Offset(4, 0);
      }
    }
  }

  // -------------------------------------------------------------------
  // digital: columns from inputs to outputs
  // -------------------------------------------------------------------

  void _layoutDigital() {
    final list = [...parts]
      ..sort((a, b) => _comparePins(PinRef(a.id, 0), PinRef(b.id, 0)));
    // edges: output pin (not on the left edge) -> input pin on the same net
    final drivers = <int, Set<String>>{};
    for (final p in list) {
      for (var i = 0; i < p.def.pins.length; i++) {
        if (!_leftPin(p.def, i)) {
          (drivers[_netOf(p, i)] ??= {}).add(p.id);
        }
      }
    }
    final preds = <String, Set<String>>{
      for (final p in list)
        p.id: {
          for (var i = 0; i < p.def.pins.length; i++)
            if (_leftPin(p.def, i)) ...?drivers[_netOf(p, i)],
        }..remove(p.id),
    };
    final layer = <String, int>{for (final p in list) p.id: 0};
    // longest path, bounded so feedback loops terminate
    for (var round = 0; round < list.length; round++) {
      var changed = false;
      for (final p in list) {
        if (_isSource(p)) continue;
        for (final q in preds[p.id]!) {
          final want = layer[q]! + 1;
          if (want > layer[p.id]! && want < list.length) {
            layer[p.id] = want;
            changed = true;
          }
        }
      }
      if (!changed) break;
    }
    final maxLayer = layer.values.fold(0, math.max);
    final columns = List.generate(maxLayer + 1, (_) => <PlacedComponent>[]);
    for (final p in list) {
      columns[layer[p.id]!].add(p);
    }
    // order each column by the average row of its drivers (fewer crossings)
    final row = <String, double>{};
    var x = _origin + 2;
    for (final col in columns) {
      if (col.isEmpty) continue;
      double key(PlacedComponent p) {
        final ps = preds[p.id]!.where(row.containsKey).toList();
        if (ps.isEmpty) return double.infinity;
        return ps.map((q) => row[q]!).reduce((a, b) => a + b) / ps.length;
      }

      final keys = {for (final p in col) p.id: key(p)};
      col.sort((a, b) {
        final c = keys[a.id]!.compareTo(keys[b.id]!);
        return c != 0 ? c : _comparePins(PinRef(a.id, 0), PinRef(b.id, 0));
      });
      var y = _origin + 2;
      var w = 0.0;
      for (var i = 0; i < col.length; i++) {
        final p = col[i];
        p.rotationQuarterTurns = 0;
        p.gridPosition = Offset(x, y);
        row[p.id] = i.toDouble();
        y += p.def.size.height + 4;
        w = math.max(w, p.def.size.width);
      }
      x += w + 8;
    }
  }

  // -------------------------------------------------------------------
  // modify mode: new parts go next to what they connect to
  // -------------------------------------------------------------------

  void _placeNearNeighbours(List<PlacedComponent> movable) {
    final occupied = <Rect>[
      for (final p in parts)
        if (fixed.contains(p.id)) _bounds(p),
    ];
    bool free(Rect r) =>
        r.left >= 1 &&
        r.top >= 1 &&
        r.right <= CircuitBoard.gridExtent - 1 &&
        r.bottom <= CircuitBoard.gridExtent - 1 &&
        !occupied.any(
          (o) => r.inflate(CircuitBoard.componentSpacing / 2 + 0.5)
              .overlaps(o.inflate(CircuitBoard.componentSpacing / 2 + 0.5)),
        );

    final done = <String>{};
    Rect all = occupied.isEmpty
        ? Rect.fromLTWH(_origin, _origin, 1, 1)
        : occupied.reduce((a, b) => a.expandToInclude(b));

    for (final p in movable) {
      p.rotationQuarterTurns = 0;
      // average position of already placed pins on the same nets
      final targets = <Offset>[];
      for (var i = 0; i < p.def.pins.length; i++) {
        for (final ref in _pinsOfNet[_netOf(p, i)] ?? const <PinRef>[]) {
          if (ref.componentId == p.id) continue;
          final q = _byId[ref.componentId]!;
          if (fixed.contains(q.id) || done.contains(q.id)) {
            targets.add(q.pinWorldPosition(ref.pinIndex));
          }
        }
      }
      var want = targets.isEmpty
          ? Offset(all.right + 4, all.top)
          : targets.reduce((a, b) => a + b) / targets.length.toDouble();
      if (p.def.isGround) want += const Offset(0, 3);
      final half = Offset(p.def.size.width / 2, p.def.size.height / 2);
      final start = Offset(
        (want.dx - half.dx).roundToDouble(),
        (want.dy - half.dy).roundToDouble(),
      );
      Offset? spot;
      for (var r = 0; r < 60 && spot == null; r++) {
        for (var dx = -r; dx <= r && spot == null; dx++) {
          for (var dy = -r; dy <= r; dy++) {
            if (dx.abs() != r && dy.abs() != r) continue;
            p.gridPosition = start + Offset(dx.toDouble(), dy.toDouble());
            if (free(_bounds(p))) {
              spot = p.gridPosition;
              break;
            }
          }
        }
      }
      if (spot == null) throw StateError('no room');
      occupied.add(_bounds(p));
      done.add(p.id);
      all = all.expandToInclude(_bounds(p));
    }
  }

  void _checkFits() {
    final rects = [for (final p in parts) _bounds(p)];
    for (final r in rects) {
      if (r.left < 0.5 ||
          r.top < 0.5 ||
          r.right > CircuitBoard.gridExtent - 0.5 ||
          r.bottom > CircuitBoard.gridExtent - 0.5) {
        throw StateError('outside the canvas');
      }
    }
    for (var i = 0; i < rects.length; i++) {
      for (var j = i + 1; j < rects.length; j++) {
        if (rects[i].deflate(0.01).overlaps(rects[j].deflate(0.01))) {
          throw StateError('overlap');
        }
      }
    }
  }

  // -------------------------------------------------------------------
  // re-wiring: minimum spanning tree per net
  // -------------------------------------------------------------------

  List<Wire> _rewire() {
    // In modify mode, wires between two untouched parts stay as they were.
    final kept = <Wire>[
      for (final w in wires)
        if (fixed.contains(w.fromRef.componentId) &&
            fixed.contains(w.toRef.componentId))
          w,
    ];
    final used = <String>{for (final w in kept) w.id};
    var nextWire = 0;
    String wireId() {
      while (used.contains('w$nextWire')) {
        nextWire++;
      }
      used.add('w$nextWire');
      return 'w$nextWire';
    }

    // Groups of pins to join. With several Ground symbols (all of them are
    // the same 0 V node in the engine), each ground pin joins its nearest
    // symbol instead of one long rail.
    final groups = <List<PinRef>>[];
    final groundSymbols = [
      for (final p in parts)
        if (p.def.isGround) PinRef(p.id, 0),
    ];
    _pinsOfNet.forEach((net, pins) {
      if (pins.length < 2) return;
      if (_isGroundNet(net) && groundSymbols.length > 1 && fixed.isEmpty) {
        final buckets = <PinRef, List<PinRef>>{
          for (final g in groundSymbols) g: [g],
        };
        for (final pin in pins) {
          if (groundSymbols.contains(pin)) continue;
          final at = _pos(pin);
          final g = groundSymbols.reduce(
            (a, b) => _manhattan(_pos(a), at) <= _manhattan(_pos(b), at) ? a : b,
          );
          buckets[g]!.add(pin);
        }
        groups.addAll(buckets.values.where((b) => b.length > 1));
      } else {
        groups.add(pins);
      }
    });

    final out = <Wire>[...kept];
    for (final pins in groups) {
      // union-find seeded with the kept wires
      final parent = {for (final p in pins) p: p};
      PinRef find(PinRef x) {
        while (parent[x] != x) {
          x = parent[x]!;
        }
        return x;
      }

      for (final w in kept) {
        if (parent.containsKey(w.fromRef) && parent.containsKey(w.toRef)) {
          final a = find(w.fromRef), b = find(w.toRef);
          if (a != b) parent[a] = b;
        }
      }
      final edges = <(double, PinRef, PinRef)>[];
      for (var i = 0; i < pins.length; i++) {
        for (var j = i + 1; j < pins.length; j++) {
          final a = pins[i], b = pins[j];
          if (a.componentId == b.componentId) {
            // two pins of one part on the same net: still needs a wire
            edges.add((1e6, a, b));
            continue;
          }
          final pa = _pos(a), pb = _pos(b);
          final straight = pa.dx == pb.dx || pa.dy == pb.dy;
          edges.add((_manhattan(pa, pb) + (straight ? 0 : 1.5), a, b));
        }
      }
      edges.sort((x, y) {
        final c = x.$1.compareTo(y.$1);
        if (c != 0) return c;
        final d = _comparePins(x.$2, y.$2);
        return d != 0 ? d : _comparePins(x.$3, y.$3);
      });
      for (final (_, a, b) in edges) {
        final ra = find(a), rb = find(b);
        if (ra == rb) continue;
        parent[ra] = rb;
        out.add(Wire(id: wireId(), fromRef: a, toRef: b));
      }
    }
    return out;
  }

  Offset _pos(PinRef r) => _byId[r.componentId]!.pinWorldPosition(r.pinIndex);

  static double _manhattan(Offset a, Offset b) =>
      (a.dx - b.dx).abs() + (a.dy - b.dy).abs();
}

class _El {
  _El(this.p, this.top, this.bottom, this.rot, this.len);
  final PlacedComponent p;
  final int top; // pin drawn at the top of the element
  final int bottom;
  final int rot;
  final double len; // distance between the top and bottom pins
}

/// One vertical column hanging from a rail net down to ground.
class _Stack {
  _Stack(this.els);
  final List<_El> els;
  (PlacedComponent, int)? side; // transistor + its base/gate pin
  PlacedComponent? feeder; // part drawn straight into the side pin

  double get height =>
      els.fold<double>(0, (h, e) => h + e.len) + 2.0 * (els.length - 1);

  /// -1: the feeder sits on the left of the column, 1: right, 0: none.
  int get feederSide {
    if (feeder == null || side == null) return 0;
    final q = side!.$1;
    final rot = els.firstWhere((e) => e.p == q).rot;
    return rot == 2 ? 1 : -1;
  }

  double get slotWidth =>
      SchematicLayout._shuntPitch +
      (feederSide != 0 ? SchematicLayout._feederPad : 0);
}

class _Slot {
  const _Slot(this.lane, this.col);
  final int lane;
  final int col;
}
