part of '../pcb_editor_screen.dart';

/// What a drag is moving.
class _Drag {
  _Drag({required this.start, this.vertex, this.vertexOwner});

  final Offset start;
  Offset applied = Offset.zero;

  /// Set when one corner of a track or shape is being dragged.
  final int? vertex;
  final List<Offset>? vertexOwner;

  /// Track ends that follow the parts and vias being moved.
  final List<(PcbTrack, int)> ends = [];
}

extension _PcbInput on _PcbEditorScreenState {
  Offset _snap(Offset p) => Offset(PcbLayout.snap(p.dx, _grid), PcbLayout.snap(p.dy, _grid));

  // ------------------------------------------------------------------
  // hit tests
  // ------------------------------------------------------------------

  double get _reach => math.max(0.15, 5 / _scale);

  (PlacedPart, PcbPad)? _padAt(Offset world) {
    final l = _layout;
    if (l == null) return null;
    final probe = CopperShape.capsule(world, world, 0.1);
    (PlacedPart, PcbPad)? found;
    for (final part in l.parts) {
      if (!part.bounds.inflate(1).contains(world)) continue;
      for (final pad in part.footprint.pads) {
        if (!pad.isThrough && !_layerShown(part.side)) continue;
        if (PcbDrc.padShape(part, pad).gapTo(probe) > 0) continue;
        // Prefer a pad on the layer being worked on.
        if (found == null || pad.isThrough || part.side == _layer) found = (part, pad);
      }
    }
    return found;
  }

  PcbVia? _viaAt(Offset world) {
    for (final v in _layout?.vias.reversed ?? const <PcbVia>[]) {
      if ((v.at - world).distance <= v.diameter / 2 + _reach / 2) return v;
    }
    return null;
  }

  PcbTrack? _trackAt(Offset world) {
    PcbTrack? best;
    var bestD = double.infinity;
    for (final t in _layout?.tracks ?? const <PcbTrack>[]) {
      if (!_layerShown(t.layer)) continue;
      for (var i = 1; i < t.points.length; i++) {
        var d = distPointSeg(world, t.points[i - 1], t.points[i]) - t.width / 2;
        if (d > _reach) continue;
        if (t.layer != _layer) d += _reach; // prefer the active layer
        if (d < bestD) {
          bestD = d;
          best = t;
        }
      }
    }
    return best;
  }

  (PcbTrack, Offset)? _trackEndAt(Offset world, {int? layer}) {
    for (final t in _layout?.tracks.reversed ?? const <PcbTrack>[]) {
      if (layer != null && t.layer != layer) continue;
      if (!_layerShown(t.layer)) continue;
      final reach = math.max(0.4, t.width);
      for (final p in [t.start, t.end]) {
        if ((p - world).distance <= reach) return (t, p);
      }
    }
    return null;
  }

  bool _nearPath(Offset p, List<Offset> path, double reach) {
    for (var i = 1; i < path.length; i++) {
      if (distPointSeg(p, path[i - 1], path[i]) <= reach) return true;
    }
    return false;
  }

  BoardItem? _itemAt(Offset world) {
    for (final i in _layout?.items.reversed ?? const <BoardItem>[]) {
      final hit = switch (i) {
        PcbHole() => (i.at - world).distance <= i.diameter / 2 + _reach,
        PcbText() => i.bounds.inflate(_reach).contains(world),
        PcbGraphic() => _nearPath(world, i.path, _reach + i.width / 2),
        PcbKeepout() => _nearPath(world, [...i.points, i.points.first], _reach),
        PcbDimension() => _nearPath(world, [i.a, i.b], _reach * 2),
      };
      if (hit) return i;
    }
    return null;
  }

  PcbPour? _pourAt(Offset world) {
    final l = _layout;
    if (l == null) return null;
    PcbPour? found;
    for (final q in l.pours) {
      if (!_layerShown(q.layer)) continue;
      final area = q.points.isEmpty ? l.outline : q.points;
      if (pointInPolygon(world, area) && (found == null || q.layer == _layer)) found = q;
    }
    return found;
  }

  /// The topmost thing under the pointer.
  _Sel? _pick(Offset world) {
    final v = _viaAt(world);
    if (v != null) return (_Kind.via, v.id);
    final pad = _padAt(world);
    if (pad != null) return (_Kind.part, pad.$1.ref);
    final t = _trackAt(world);
    if (t != null) return (_Kind.track, t.id);
    final item = _itemAt(world);
    if (item != null) return (_Kind.item, item.id);
    for (final p in _layout!.parts.reversed) {
      if (p.bounds.inflate(0.2).contains(world)) return (_Kind.part, p.ref);
    }
    final q = _pourAt(world);
    if (q != null) return (_Kind.pour, q.id);
    return null;
  }

  // ------------------------------------------------------------------
  // routing
  // ------------------------------------------------------------------

  /// Where the next click would put the track.
  ({Offset p, bool end, String? block}) _probe(Offset world) {
    final raw = _snap(world);
    final r = _route;
    final l = _layout;
    if (r == null || l == null) return (p: raw, end: false, block: null);
    final pad = _padAt(world);
    if (pad != null) {
      final (part, p) = pad;
      final net = l.padNet['${part.ref}/${p.number}'];
      if (net != r.net) {
        return (
          p: raw,
          end: false,
          block: net == null
              ? '${part.ref} pad ${p.number} is not part of any net.'
              : '${part.ref} pad ${p.number} is on net $net, not ${r.net}.',
        );
      }
      if (!p.isThrough && part.side != r.layer) {
        return (
          p: raw,
          end: false,
          block: '${part.ref} pad ${p.number} is on the ${layerName(part.side)} layer. Add a via first (V).',
        );
      }
      return (p: part.padPosition(p), end: true, block: null);
    }
    for (final v in l.vias) {
      if (v.net == r.net && (v.at - world).distance <= v.diameter / 2 + 0.2) {
        return (p: v.at, end: true, block: null);
      }
    }
    final end = _trackEndAt(world, layer: r.layer);
    if (end != null && end.$1.net == r.net) return (p: end.$2, end: true, block: null);
    return (p: raw, end: false, block: null);
  }

  /// True when the path would come closer than the rules allow to copper of
  /// another net: the live rule check shown while routing.
  bool _violates(List<Offset> pts, String net, int layer, double width) {
    final l = _layout!;
    final items = PcbDrc.items(l);
    for (var i = 1; i < pts.length; i++) {
      final seg = CopperShape.capsule(pts[i - 1], pts[i], width / 2);
      final box = seg.bounds.inflate(l.rules.clearance);
      for (final it in items) {
        if (it.net == net || it.mask & layerBit(layer) == 0 || !box.overlaps(it.shape.bounds)) continue;
        if (seg.gapTo(it.shape) < l.rules.clearance - 1e-9) return true;
      }
    }
    return false;
  }

  /// Starts a track at a pad, via or track end. Returns false when the click
  /// was on none of them.
  bool _startRoute(Offset world) {
    final l = _layout!;
    _RouteDraft draft(String net, Offset at) =>
        _RouteDraft(net, _layer, l.netWidths[net] ?? _trackWidth, [at]);
    final pad = _padAt(world);
    if (pad != null) {
      final (part, p) = pad;
      final net = l.padNet['${part.ref}/${p.number}'];
      if (net == null) {
        _toast('${part.ref} pad ${p.number} is not connected to anything in the circuit.');
        return true;
      }
      if (!p.isThrough) _layer = part.side;
      _selection.clear();
      _route = draft(net, part.padPosition(p));
      return true;
    }
    final v = _viaAt(world);
    if (v != null) {
      _selection.clear();
      _route = draft(v.net, v.at);
      return true;
    }
    final end = _trackEndAt(world, layer: _layer) ?? _trackEndAt(world);
    if (end != null) {
      _selection.clear();
      _layer = end.$1.layer;
      _route = _RouteDraft(end.$1.net, _layer, end.$1.width, [end.$2]);
      return true;
    }
    return false;
  }

  void _extendRoute(Offset to) {
    final r = _route!;
    r.points.addAll(cornerPoints(r.points.last, to, flip: _elbowFlip, mode: _corner));
  }

  void _routeClick(Offset world) {
    final pr = _probe(world);
    if (pr.block != null) {
      _toast(pr.block!);
      return;
    }
    _extendRoute(pr.p);
    if (pr.end) _finishRoute();
  }

  /// Keeps what has been drawn so far and stops.
  void _finishRoute() {
    final r = _route;
    final l = _layout;
    _route = null;
    if (r == null || l == null) return;
    final pts = PcbTrack.simplify(r.points);
    if (pts.length < 2) return;
    final t = PcbTrack(id: l.newId(), layer: r.layer, width: r.width, net: r.net, points: pts);
    l.tracks.add(t);
    _selection
      ..clear()
      ..add((_Kind.track, t.id));
    _dirty = true;
  }

  /// Ends the track here, drops a via and carries on on [next].
  void _viaAndSwitch([int? next]) {
    final r = _route;
    final l = _layout;
    if (r == null || l == null) return;
    final pr = _probe(_cursorWorld);
    if (pr.block != null) {
      _toast(pr.block!);
      return;
    }
    final stack = l.stack;
    final to = next ?? stack[(stack.indexOf(r.layer) + 1) % stack.length];
    if (to == r.layer) return;
    final at = pr.p;
    // The via goes through every layer, so it must fit on all of them.
    final blockedOn = l.stack.where((z) => _violates([at, at], r.net, z, _viaDia)).firstOrNull;
    if (blockedOn != null) {
      _toast('No room for a via here: too close to copper on the ${layerName(blockedOn)} layer.');
      return;
    }
    _extendRoute(at);
    final net = r.net;
    final width = r.width;
    _finishRoute();
    l.vias.add(PcbVia(id: l.newId(), x: at.dx, y: at.dy, net: net, diameter: _viaDia, drill: _viaDrill));
    _selection.clear();
    _layer = to;
    _route = _RouteDraft(net, to, width, [at]);
    _dirty = true;
  }

  void _routeBack() {
    final r = _route;
    if (r == null) return;
    if (r.points.length <= 1) {
      _route = null;
    } else {
      r.points.removeLast();
    }
  }

  // ------------------------------------------------------------------
  // placing things
  // ------------------------------------------------------------------

  void _dropVia(Offset world) {
    final l = _layout!;
    final there = _viaAt(world);
    if (there != null) {
      _selection
        ..clear()
        ..add((_Kind.via, there.id));
      return;
    }
    if (_padAt(world) != null) {
      _toast('Place the via beside the pad, not on it.');
      return;
    }
    var at = _snap(world);
    final track = _trackAt(world);
    var net = _net;
    if (track != null) {
      net = track.net;
      // Sit exactly on the track, even if the grid point is beside it.
      var best = double.infinity;
      for (var i = 1; i < track.points.length; i++) {
        final a = track.points[i - 1], b = track.points[i], ab = b - a;
        if (ab.distanceSquared < 1e-12) continue;
        final t = (((world - a).dx * ab.dx + (world - a).dy * ab.dy) / ab.distanceSquared).clamp(0.0, 1.0);
        final q = a + ab * t;
        if ((q - world).distance < best) {
          best = (q - world).distance;
          at = q;
        }
      }
    }
    if (net == null) {
      _toast('Choose a net for the via first.');
      return;
    }
    if (!pointInPolygon(at, l.outline)) {
      _toast('That point is off the board.');
      return;
    }
    final v = PcbVia(id: l.newId(), x: at.dx, y: at.dy, net: net, diameter: _viaDia, drill: _viaDrill);
    l.vias.add(v);
    _selection
      ..clear()
      ..add((_Kind.via, v.id));
    _dirty = true;
  }

  void _addItem(BoardItem item) {
    _layout!.items.add(item);
    _selection
      ..clear()
      ..add((_Kind.item, item.id));
    _dirty = true;
  }

  /// Handles one click of a drawing tool.
  void _toolClick(Offset world) {
    final l = _layout!;
    final at = _snap(world);
    switch (_tool) {
      case _Tool.via:
        _dropVia(world);
      case _Tool.hole:
        _addItem(PcbHole(l.newId(), at, _holeDia));
      case _Tool.text:
        _placeText(at);
      case _Tool.origin:
        l.canvasOrigin = at;
        _tool = _Tool.select;
        _dirty = true;
      case _Tool.measure:
        if (_measureA == null || _measureB != null) {
          _measureA = at;
          _measureB = null;
        } else {
          _measureB = at;
        }
      case _Tool.dimension || _Tool.rect || _Tool.circle:
        _draw.add(at);
        if (_draw.length == 2) {
          if ((_draw[0] - _draw[1]).distance > 1e-6) {
            _addItem(switch (_tool) {
              _Tool.dimension => PcbDimension(l.newId(), _draw[0], _draw[1]),
              _Tool.rect => PcbGraphic(l.newId(), GraphicKind.rect, _draw, layer: _drawLayer),
              _ => PcbGraphic(l.newId(), GraphicKind.circle, _draw, layer: _drawLayer),
            });
          }
          _draw.clear();
        }
      case _Tool.arc:
        // Start, end, then a point the arc passes through.
        _draw.add(at);
        if (_draw.length == 3) {
          _addItem(PcbGraphic(l.newId(), GraphicKind.arc, [_draw[0], _draw[2], _draw[1]], layer: _drawLayer));
          _draw.clear();
        }
      case _Tool.line || _Tool.pour || _Tool.keepout || _Tool.outline:
        final closes = _tool != _Tool.line && _draw.length >= 3 && (_draw.first - world).distance * _scale < 10;
        if (closes) {
          _closeShape();
        } else if (_draw.isEmpty || (_draw.last - at).distance > 1e-6) {
          _draw.add(at);
        }
      case _Tool.select || _Tool.pan || _Tool.track:
        break;
    }
  }

  void _closeShape() {
    final l = _layout;
    if (l == null) return;
    if (_tool == _Tool.line) {
      if (_draw.length >= 2) {
        _addItem(PcbGraphic(l.newId(), GraphicKind.line, _draw, layer: _drawLayer));
      }
      _draw.clear();
      return;
    }
    if (_draw.length < 3) {
      _toast('Click at least three corners.');
      return;
    }
    switch (_tool) {
      case _Tool.outline:
        l.setCustomOutline(List.of(_draw));
        _needFit = true;
      case _Tool.keepout:
        _addItem(PcbKeepout(l.newId(), _draw));
      case _:
        _addPour(List.of(_draw));
    }
    _draw.clear();
    _tool = _Tool.select;
    _dirty = true;
  }

  // ------------------------------------------------------------------
  // dragging
  // ------------------------------------------------------------------

  /// The editable corner points of the only selected thing, if it has any.
  List<Offset>? get _vertices {
    if (_selection.length != 1) return null;
    final (kind, id) = _selection.first;
    final l = _layout!;
    switch (kind) {
      case _Kind.track:
        return l.tracks.where((t) => t.id == id).firstOrNull?.points;
      case _Kind.pour:
        final pts = l.pours.where((q) => q.id == id).firstOrNull?.points;
        return pts == null || pts.isEmpty ? null : pts;
      case _Kind.item:
        return switch (l.items.where((i) => i.id == id).firstOrNull) {
          PcbGraphic g when !g.locked => g.points,
          PcbKeepout k when !k.locked => k.points,
          _ => null,
        };
      case _Kind.part || _Kind.via:
        return null;
    }
  }

  void _startDrag(Offset world) {
    final l = _layout!;
    final corners = _vertices;
    if (corners != null) {
      for (var i = 0; i < corners.length; i++) {
        if ((corners[i] - world).distance <= math.max(0.3, 7 / _scale)) {
          _drag = _Drag(start: world, vertex: i, vertexOwner: corners);
          return;
        }
      }
    }
    final drag = _Drag(start: world);
    final anchors = <(Offset, int, String)>[];
    for (final (kind, id) in _selection) {
      if (kind == _Kind.part) {
        final part = l.partByRef(id as String);
        if (part == null || part.locked) continue;
        for (final pad in part.footprint.pads) {
          final net = l.padNet['${part.ref}/${pad.number}'];
          if (net != null) anchors.add((part.padPosition(pad), PcbDrc.padMask(part, pad, l.copperLayers), net));
        }
      } else if (kind == _Kind.via) {
        for (final v in l.vias.where((v) => v.id == id)) {
          anchors.add((v.at, (1 << l.copperLayers) - 1, v.net));
        }
      }
    }
    for (final t in l.tracks) {
      if (_selection.contains((_Kind.track, t.id))) continue;
      for (final i in [0, t.points.length - 1]) {
        if (anchors.any(
          (a) => a.$3 == t.net && a.$2 & layerBit(t.layer) != 0 && (a.$1 - t.points[i]).distance < 0.01,
        )) {
          drag.ends.add((t, i));
        }
      }
    }
    _drag = drag;
  }

  void _dragTo(Offset world) {
    final d = _drag!;
    final corner = d.vertex;
    if (corner != null) {
      d.vertexOwner![corner] = _snap(world);
      _dirty = true;
      return;
    }
    final total = _snap(world - d.start);
    final step = total - d.applied;
    if (step == Offset.zero) return;
    d.applied = total;
    _moveSelection(step);
    for (final (t, i) in d.ends) {
      t.points[i] += step;
    }
  }

  // ------------------------------------------------------------------
  // pointer input
  // ------------------------------------------------------------------

  void _onHover(PointerHoverEvent e) => _set(() => _cursorWorld = _toWorld(e.localPosition));

  void _onDown(PointerDownEvent e) {
    _focus.requestFocus();
    final l = _layout;
    if (l == null || _busy) return;
    final world = _toWorld(e.localPosition);
    _set(() {
      _cursorWorld = world;
      _cursorRef = world;
      _pressAt = e.localPosition;
      _pressMoved = false;
      _pressButtons = e.buttons;
      // Right and middle drags pan; a right click without moving is handled
      // on release.
      if (_preview || _view == _LayerView.split || _tool == _Tool.pan || e.buttons != kPrimaryButton) {
        _panning = true;
        return;
      }
      if (_tool == _Tool.track) {
        if (_route != null) {
          _routeClick(world);
        } else if (!_startRoute(world)) {
          final hit = _pick(world);
          _selection.clear();
          if (hit != null) _selection.add(hit);
        }
        return;
      }
      if (_tool != _Tool.select) {
        _toolClick(world);
        return;
      }
      final keys = HardwareKeyboard.instance;
      final adding = keys.isShiftPressed || keys.isControlPressed || keys.isMetaPressed;
      final hit = _pick(world);
      // A pour is only picked by a click: dragging on it draws a selection box.
      if (hit == null || (hit.$1 == _Kind.pour && !_selection.contains(hit))) {
        if (!adding) _selection.clear();
        _band = Rect.fromPoints(world, world);
        return;
      }
      if (adding) {
        if (!_selection.remove(hit)) _selection.add(hit);
        return;
      }
      if (!_selection.contains(hit)) {
        _selection
          ..clear()
          ..add(hit);
      }
      _tab = _Tab.properties;
      _startDrag(world);
    });
  }

  void _onMove(PointerMoveEvent e) {
    final world = _toWorld(e.localPosition);
    final press = _pressAt;
    if (press != null && (e.localPosition - press).distance > 4) _pressMoved = true;
    _set(() {
      _cursorWorld = world;
      if (_panning) {
        _origin += e.delta;
      } else if (_drag != null) {
        if (_pressMoved) _dragTo(world);
      } else if (_band != null) {
        _band = Rect.fromPoints(_cursorRef, world);
        _bandCrossing = e.localPosition.dx < (press?.dx ?? 0);
      }
    });
  }

  void _onUp(PointerEvent e) {
    final wasRight = _pressButtons == kSecondaryButton;
    _set(() {
      final band = _band;
      if (band != null && _pressMoved) {
        _selectBand(band, _bandCrossing);
      } else if (band != null) {
        final q = _pourAt(_cursorWorld);
        if (q != null) _selection.add((_Kind.pour, q.id));
      }
      _band = null;
      _drag = null;
      _panning = false;
      _pressAt = null;
    });
    if (e is PointerUpEvent && wasRight && !_pressMoved) _rightClick(e);
    _pressButtons = 0;
  }

  void _rightClick(PointerEvent e) {
    if (_route != null) {
      _set(_finishRoute);
    } else if (_draw.isNotEmpty) {
      _set(_closeShape);
    } else if (_tool != _Tool.select) {
      _setTool(_Tool.select);
    } else {
      final hit = _pick(_toWorld(e.localPosition));
      _set(() {
        if (hit != null && !_selection.contains(hit)) {
          _selection
            ..clear()
            ..add(hit);
        }
      });
      _contextMenu(e.position);
    }
  }

  void _selectBand(Rect band, bool crossing) {
    final l = _layout!;
    bool take(Rect r) => crossing
        ? band.overlaps(r.inflate(0.01))
        : band.contains(r.topLeft) && band.contains(r.bottomRight);
    Rect around(List<Offset> pts) {
      var r = Rect.fromPoints(pts.first, pts.first);
      for (final p in pts) {
        r = r.expandToInclude(Rect.fromPoints(p, p));
      }
      return r;
    }

    for (final p in l.parts) {
      if (take(p.bounds)) _selection.add((_Kind.part, p.ref));
    }
    for (final t in l.tracks) {
      if (_layerShown(t.layer) && take(around(t.points))) _selection.add((_Kind.track, t.id));
    }
    for (final v in l.vias) {
      if (take(Rect.fromCircle(center: v.at, radius: v.diameter / 2))) _selection.add((_Kind.via, v.id));
    }
    for (final i in l.items) {
      if (take(i.bounds)) _selection.add((_Kind.item, i.id));
    }
  }

  void _zoomAt(Offset local, double factor) {
    final next = (_scale * factor).clamp(2.0, 120.0).toDouble();
    final k = next / _scale;
    _origin = local - (local - _origin) * k;
    _scale = next;
  }

  void _onSignal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent) return;
    _set(() => _zoomAt(e.localPosition, math.exp(-e.scrollDelta.dy / 300)));
  }

  void _onPanZoomStart(PointerPanZoomStartEvent e) {
    _panZoomLast = Offset.zero;
    _panZoomScale = 1;
  }

  void _onPanZoomUpdate(PointerPanZoomUpdateEvent e) {
    _set(() {
      _origin += e.pan - _panZoomLast;
      _zoomAt(e.localPosition, e.scale / _panZoomScale);
      _panZoomLast = e.pan;
      _panZoomScale = e.scale;
    });
  }

  // ------------------------------------------------------------------
  // keyboard
  // ------------------------------------------------------------------

  bool _typing() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    return ctx.widget is EditableText || ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (_typing() || _layout == null || _busy) return KeyEventResult.ignored;
    final k = e.logicalKey;
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isMetaPressed) {
      if (k == LogicalKeyboardKey.keyZ && !keys.isShiftPressed) {
        _step(_undo, _redo);
      } else if (k == LogicalKeyboardKey.keyY || k == LogicalKeyboardKey.keyZ) {
        _step(_redo, _undo);
      } else if (k == LogicalKeyboardKey.keyS) {
        _save();
      } else if (k == LogicalKeyboardKey.keyA) {
        _selectAll();
      } else if (k == LogicalKeyboardKey.keyC) {
        _copy();
      } else if (k == LogicalKeyboardKey.keyV) {
        _paste();
      } else if (k == LogicalKeyboardKey.keyD) {
        _duplicate();
      } else {
        return KeyEventResult.ignored;
      }
      return KeyEventResult.handled;
    }
    final step = _grid <= 0 ? 0.5 : _grid;
    final actions = <LogicalKeyboardKey, VoidCallback>{
      LogicalKeyboardKey.keyW: () => _setTool(_Tool.track),
      LogicalKeyboardKey.keyX: () => _setTool(_tool == _Tool.track ? _Tool.select : _Tool.track),
      LogicalKeyboardKey.keyV: () => _route != null ? _set(_viaAndSwitch) : _setTool(_Tool.via),
      LogicalKeyboardKey.keyT: () => _switchLayer(kTopLayer),
      LogicalKeyboardKey.keyB: () => _switchLayer(kBottomLayer),
      for (var i = 0; i < 6; i++)
        [
          LogicalKeyboardKey.digit1,
          LogicalKeyboardKey.digit2,
          LogicalKeyboardKey.digit3,
          LogicalKeyboardKey.digit4,
          LogicalKeyboardKey.digit5,
          LogicalKeyboardKey.digit6,
        ][i]: () {
          if (i + 2 < _layout!.copperLayers) _switchLayer(i + 2);
        },
      LogicalKeyboardKey.keyE: () => _setTool(_Tool.pour),
      LogicalKeyboardKey.keyN: () => _setTool(_Tool.dimension),
      LogicalKeyboardKey.keyM: () => _setTool(_Tool.measure),
      LogicalKeyboardKey.keyS: () => _setTool(_Tool.text),
      LogicalKeyboardKey.keyC: () => _setTool(_Tool.circle),
      LogicalKeyboardKey.keyU: () => _setTool(_Tool.arc),
      LogicalKeyboardKey.keyL: () => _set(() {
        _corner = CornerMode.values[(_corner.index + 1) % CornerMode.values.length];
      }),
      LogicalKeyboardKey.keyQ: () => _set(() => _mil = !_mil),
      LogicalKeyboardKey.keyG: () => _set(() => _showGrid = !_showGrid),
      LogicalKeyboardKey.keyH: _toggleHighlight,
      LogicalKeyboardKey.keyF: () => keys.isShiftPressed ? _flipSide() : _set(() => _needFit = true),
      LogicalKeyboardKey.keyP: () => _set(() {
        _finishRoute();
        _draw.clear();
        _preview = !_preview;
      }),
      LogicalKeyboardKey.keyR: _rotate,
      LogicalKeyboardKey.space: () => _route != null ? _set(() => _elbowFlip = !_elbowFlip) : _rotate(),
      LogicalKeyboardKey.slash: () => _set(() => _elbowFlip = !_elbowFlip),
      LogicalKeyboardKey.equal: () => _nudgeWidth(1),
      LogicalKeyboardKey.numpadAdd: () => _nudgeWidth(1),
      LogicalKeyboardKey.minus: () => _nudgeWidth(-1),
      LogicalKeyboardKey.numpadSubtract: () => _nudgeWidth(-1),
      LogicalKeyboardKey.enter: () => _set(() => _draw.isNotEmpty ? _closeShape() : _finishRoute()),
      LogicalKeyboardKey.escape: _escape,
      LogicalKeyboardKey.delete: _backOrDelete,
      LogicalKeyboardKey.backspace: _backOrDelete,
      LogicalKeyboardKey.arrowLeft: () => _nudge(Offset(_flipped ? step : -step, 0)),
      LogicalKeyboardKey.arrowRight: () => _nudge(Offset(_flipped ? -step : step, 0)),
      LogicalKeyboardKey.arrowUp: () => _nudge(Offset(0, -step)),
      LogicalKeyboardKey.arrowDown: () => _nudge(Offset(0, step)),
    };
    final action = actions[k];
    if (action == null) return KeyEventResult.ignored;
    action();
    return KeyEventResult.handled;
  }

  void _escape() {
    _set(() {
      if (_route != null) {
        _finishRoute();
      } else if (_draw.isNotEmpty) {
        _draw.clear();
      } else if (_tool != _Tool.select) {
        _tool = _Tool.select;
        _measureA = _measureB = null;
      } else {
        _selection.clear();
        _highlight = null;
        _preview = false;
      }
    });
  }

  void _backOrDelete() {
    if (_route != null) {
      _set(_routeBack);
    } else if (_draw.isNotEmpty) {
      _set(_draw.removeLast);
    } else {
      _deleteSelected();
    }
  }
}
