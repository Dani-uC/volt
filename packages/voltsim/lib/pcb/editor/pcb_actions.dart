part of '../pcb_editor_screen.dart';

/// Edit, route, tool and export commands.
extension _PcbActions on _PcbEditorScreenState {
  void _setTool(_Tool t) {
    _set(() {
      _preview = false;
      if (_view == _LayerView.split) _view = _LayerView.all;
      _finishRoute();
      _draw.clear();
      _measureA = _measureB = null;
      _tool = t;
    });
    _focus.requestFocus();
  }

  void _switchLayer(int layer) {
    if (_route != null) {
      // While routing, changing layer drops a via.
      _set(() => _viaAndSwitch(layer));
    } else {
      _set(() {
        _layer = layer;
        _hiddenLayers.remove(layer);
      });
    }
  }

  List<BoardItem> get _selectedItems => [
    for (final i in _layout!.items)
      if (_selection.contains((_Kind.item, i.id))) i,
  ];

  List<PlacedPart> get _selectedParts => [
    for (final p in _layout?.parts ?? const <PlacedPart>[])
      if (_selection.contains((_Kind.part, p.ref))) p,
  ];

  /// Moves everything selected that is not locked.
  void _moveSelection(Offset d) {
    final l = _layout!;
    for (final p in _selectedParts) {
      if (p.locked) continue;
      p.x += d.dx;
      p.y += d.dy;
    }
    for (final t in l.tracks) {
      if (!_selection.contains((_Kind.track, t.id))) continue;
      for (var i = 0; i < t.points.length; i++) {
        t.points[i] += d;
      }
    }
    for (final v in l.vias) {
      if (!_selection.contains((_Kind.via, v.id))) continue;
      v.x += d.dx;
      v.y += d.dy;
    }
    for (final q in l.pours) {
      if (!_selection.contains((_Kind.pour, q.id))) continue;
      for (var i = 0; i < q.points.length; i++) {
        q.points[i] += d;
      }
    }
    for (final i in _selectedItems) {
      if (!i.locked) i.move(d);
    }
    _dirty = true;
  }

  void _nudge(Offset d) {
    if (_selection.isEmpty) return;
    _set(() => _moveSelection(d));
  }

  void _rotate() {
    _set(() {
      for (final p in _selectedParts) {
        if (p.locked) continue;
        p.rotate90();
        _dirty = true;
      }
      for (final i in _selectedItems) {
        if (i is PcbText && !i.locked) {
          i.rotation = (i.rotation + 90) % 360;
          _dirty = true;
        }
      }
    });
  }

  /// Moves parts, text and drawings to the other side of the board.
  void _flipSide() {
    _set(() {
      for (final p in _selectedParts) {
        if (p.locked) continue;
        p.side = p.side == kTopLayer ? kBottomLayer : kTopLayer;
        _dirty = true;
      }
      GraphicLayer other(GraphicLayer g) => switch (g) {
        GraphicLayer.topSilk => GraphicLayer.bottomSilk,
        GraphicLayer.bottomSilk => GraphicLayer.topSilk,
        GraphicLayer.document => GraphicLayer.document,
      };
      for (final i in _selectedItems) {
        if (i.locked) continue;
        if (i is PcbText) i.layer = other(i.layer);
        if (i is PcbGraphic) i.layer = other(i.layer);
        _dirty = true;
      }
    });
  }

  bool get _allLocked =>
      [..._selectedParts.map((p) => p.locked), ..._selectedItems.map((i) => i.locked)].every((v) => v);

  void _toggleLock() {
    _set(() {
      final lock = !_allLocked;
      for (final p in _selectedParts) {
        p.locked = lock;
      }
      for (final i in _selectedItems) {
        i.locked = lock;
      }
      _dirty = true;
    });
  }

  void _deleteSelected() {
    final l = _layout;
    if (l == null || _selection.isEmpty) return;
    final parts = _selectedParts.length;
    _set(() {
      bool gone(_Kind k, int id) => _selection.contains((k, id));
      l.tracks.removeWhere((t) => gone(_Kind.track, t.id));
      l.vias.removeWhere((v) => gone(_Kind.via, v.id));
      l.pours.removeWhere((q) => gone(_Kind.pour, q.id));
      l.items.removeWhere((i) => !i.locked && gone(_Kind.item, i.id));
      _selection.clear();
      _invalidateCheck();
      _dirty = true;
    });
    if (parts > 0) _toast('Parts come from the circuit: delete them there.');
  }

  void _selectAll() {
    final l = _layout!;
    _set(() {
      _selection
        ..clear()
        ..addAll([for (final p in l.parts) (_Kind.part, p.ref)])
        ..addAll([for (final t in l.tracks) (_Kind.track, t.id)])
        ..addAll([for (final v in l.vias) (_Kind.via, v.id)])
        ..addAll([for (final q in l.pours) (_Kind.pour, q.id)])
        ..addAll([for (final i in l.items) (_Kind.item, i.id)]);
    });
  }

  /// Copies holes, text and drawings. (Parts and copper belong to the circuit.)
  void _copy() {
    final items = _selectedItems;
    if (items.isEmpty) {
      _toast('Select holes, text or drawings to copy.');
      return;
    }
    _PcbEditorScreenState._clipboard
      ..clear()
      ..addAll(items.map((i) => i.toJson()));
    _toast('Copied ${items.length}');
  }

  void _paste() {
    final l = _layout!;
    if (_PcbEditorScreenState._clipboard.isEmpty) return;
    _set(() {
      _selection.clear();
      final shift = Offset(math.max(_grid, 2.0), math.max(_grid, 2.0));
      for (final j in _PcbEditorScreenState._clipboard) {
        final item = BoardItem.fromJson(j)?.copy(l.newId());
        if (item == null) continue;
        item.move(shift);
        l.items.add(item);
        _selection.add((_Kind.item, item.id));
      }
      _dirty = true;
    });
  }

  void _duplicate() {
    _copy();
    if (_selectedItems.isNotEmpty) _paste();
  }

  /// Lines up the selected parts and objects.
  void _align(String how) {
    final things = <(Rect, void Function(Offset))>[
      for (final p in _selectedParts)
        if (!p.locked)
          (p.bounds, (d) {
            p.x += d.dx;
            p.y += d.dy;
          }),
      for (final i in _selectedItems)
        if (!i.locked) (i.bounds, i.move),
    ];
    final spread = how.startsWith('spread');
    if (things.length < (spread ? 3 : 2)) {
      _toast(spread ? 'Select three or more to spread.' : 'Select two or more to line up.');
      return;
    }
    var all = things.first.$1;
    for (final t in things) {
      all = all.expandToInclude(t.$1);
    }
    _set(() {
      if (spread) {
        final x = how == 'spreadX';
        things.sort((a, b) => x
            ? a.$1.center.dx.compareTo(b.$1.center.dx)
            : a.$1.center.dy.compareTo(b.$1.center.dy));
        final from = things.first.$1.center, to = things.last.$1.center;
        for (var i = 1; i < things.length - 1; i++) {
          final want = from + (to - from) * (i / (things.length - 1));
          final have = things[i].$1.center;
          things[i].$2(x ? Offset(want.dx - have.dx, 0) : Offset(0, want.dy - have.dy));
        }
      } else {
        for (final (r, move) in things) {
          move(switch (how) {
            'left' => Offset(all.left - r.left, 0),
            'right' => Offset(all.right - r.right, 0),
            'top' => Offset(0, all.top - r.top),
            'bottom' => Offset(0, all.bottom - r.bottom),
            'centreX' => Offset(all.center.dx - r.center.dx, 0),
            _ => Offset(0, all.center.dy - r.center.dy),
          });
        }
      }
      _dirty = true;
    });
  }

  String? _netOfSelection() {
    final l = _layout!;
    for (final (kind, id) in _selection) {
      switch (kind) {
        case _Kind.track:
          return l.tracks.where((t) => t.id == id).firstOrNull?.net;
        case _Kind.via:
          return l.vias.where((v) => v.id == id).firstOrNull?.net;
        case _Kind.pour:
          return l.pours.where((q) => q.id == id).firstOrNull?.net;
        case _Kind.part:
          final pad = _padAt(_cursorWorld);
          if (pad != null) return l.padNet['${pad.$1.ref}/${pad.$2.number}'];
        case _Kind.item:
          break;
      }
    }
    return null;
  }

  void _toggleHighlight() {
    final net = _netOfSelection();
    _set(() => _highlight = net == _highlight ? null : net);
  }

  void _nudgeWidth(int dir) {
    const widths = [0.15, 0.2, 0.25, 0.3, 0.4, 0.5, 0.6, 0.8, 1.0, 1.5, 2.0];
    final current = _route?.width ?? _trackWidth;
    final next = dir > 0
        ? widths.firstWhere((w) => w > current + 1e-9, orElse: () => widths.last)
        : widths.lastWhere((w) => w < current - 1e-9, orElse: () => widths.first);
    _setWidth(next);
  }

  void _setWidth(double w) {
    _set(() {
      _trackWidth = w;
      _route?.width = w;
      for (final t in _layout?.tracks ?? const <PcbTrack>[]) {
        if (_selection.contains((_Kind.track, t.id))) {
          t.width = w;
          _dirty = true;
        }
      }
    });
  }

  void _setLayerCount(int count) async {
    final l = _layout!;
    final lost =
        l.tracks.where((t) => t.layer >= count).length + l.pours.where((q) => q.layer >= count).length;
    if (lost > 0 && !await _confirm('Remove inner layers?', '$lost tracks and pours on them will be deleted.')) {
      return;
    }
    _set(() {
      _route = null;
      l.setCopperLayers(count);
      if (_layer >= count) _layer = kTopLayer;
      _hiddenLayers.removeWhere((z) => z >= count);
      _selection.clear();
      _invalidateCheck();
      _dirty = true;
    });
  }

  Future<bool> _confirm(String title, String body) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Continue')),
          ],
        ),
      ) ??
      false;

  // ------------------------------------------------------------------
  // route and tools
  // ------------------------------------------------------------------

  Future<void> _autoRoute() async {
    final l = _layout;
    if (l == null || _busy) return;
    _set(() {
      _finishRoute();
      _busy = true;
    });
    // Let the progress bar paint before the search starts.
    await Future<void>.delayed(const Duration(milliseconds: 60));
    if (!mounted) return;
    try {
      final r = AutoRouter(l, trackWidth: _trackWidth, viaDiameter: _viaDia, viaDrill: _viaDrill).run();
      _set(() {
        _dirty = true;
        _invalidateCheck();
      });
      _toast(
        r.failed == 0
            ? 'Auto-route done: ${r.routed} connections routed.'
            : 'Routed ${r.routed}; ${r.failed} had no path. Move parts apart or add layers.',
      );
    } finally {
      if (mounted) _set(() => _busy = false);
    }
  }

  void _unroute({String? net}) {
    final l = _layout!;
    _set(() {
      _route = null;
      l.tracks.removeWhere((t) => net == null || t.net == net);
      l.vias.removeWhere((v) => net == null || v.net == net);
      _selection.clear();
      _invalidateCheck();
      _dirty = true;
    });
  }

  Future<void> _unrouteAll() async {
    final l = _layout!;
    if (l.tracks.isEmpty && l.vias.isEmpty) return;
    if (await _confirm('Remove all tracks?', '${l.tracks.length} tracks and ${l.vias.length} vias will be deleted.')) {
      _unroute();
    }
  }

  void _stitch() {
    final l = _layout!;
    final net = _net;
    if (net == null) return;
    _set(() {
      final n = PcbTools.stitch(l, net, diameter: _viaDia, drill: _viaDrill);
      _dirty = _dirty || n > 0;
      _toast(n > 0 ? 'Added $n stitching vias on $net.' : 'Pour $net on two or more layers first.');
    });
  }

  void _addPour(List<Offset> points, {int? layer}) {
    final l = _layout;
    final net = _net;
    if (l == null) return;
    if (net == null) {
      _toast('Choose a net for the pour first.');
      return;
    }
    final q = PcbPour(id: l.newId(), layer: layer ?? _layer, net: net, points: points);
    l.pours.add(q);
    _selection
      ..clear()
      ..add((_Kind.pour, q.id));
    _dirty = true;
    if (!PourFiller.fill(l).any((f) => f.pour.id == q.id && f.rects.isNotEmpty)) {
      _toast('The pour is empty: it must touch a pad, via or track on $net.');
    }
  }

  void _setShape(BoardShape shape) {
    final l = _layout;
    if (l == null) return;
    if (shape == BoardShape.custom) {
      _setTool(_Tool.outline);
      return;
    }
    _set(() {
      l.shape = shape;
      if (shape == BoardShape.circle) l.width = l.height = math.max(l.width, l.height);
      _dirty = true;
      _needFit = true;
    });
  }

  void _autoPlace() async {
    final l = _layout;
    if (l == null) return;
    if (l.tracks.isNotEmpty && !await _confirm('Auto-place parts?', 'Placing again removes all tracks.')) {
      return;
    }
    _set(() {
      _route = null;
      l.clearRouting();
      _selection.clear();
      _invalidateCheck();
      l.placeAll();
      _dirty = true;
      _needFit = true;
    });
  }

  void _fitBoard() {
    final l = _layout;
    if (l == null) return;
    _set(() {
      l.fitBoardToParts();
      _dirty = true;
      _needFit = true;
    });
  }

  void _runDrc() {
    final l = _layout;
    if (l == null) return;
    _set(() {
      _finishRoute();
      _issues = PcbDrc.run(l);
      _checked = true;
      _jumpMark = null;
      _tab = _Tab.drc;
    });
  }

  void _jumpTo(Offset at) {
    _set(() {
      if (_view == _LayerView.split) _view = _LayerView.all;
      _scale = math.max(_scale, 16.0);
      _jumpMark = at;
      _origin += Offset(_viewSize.width / 2, _viewSize.height / 2) - _toScreen(at);
    });
  }

  // ------------------------------------------------------------------
  // dialogs
  // ------------------------------------------------------------------

  Future<String?> _askText(String title, String initial) {
    var value = initial;
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextFormField(
          initialValue: initial,
          autofocus: true,
          onChanged: (s) => value = s,
          onFieldSubmitted: (s) => Navigator.pop(context, s),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, value), child: const Text('OK')),
        ],
      ),
    );
  }

  void _placeText(Offset at) async {
    final text = await _askText('Board text', '');
    if (!mounted) return;
    _focus.requestFocus();
    if (text == null || text.trim().isEmpty) return;
    _set(
      () => _addItem(
        PcbText(_layout!.newId(), at, text.trim(), height: _textHeight, layer: _drawLayer),
      ),
    );
  }

  Future<void> _editRules() async {
    final l = _layout!;
    final values = <String, double>{
      'Clearance': l.rules.clearance,
      'Minimum track width': l.rules.minTrackWidth,
      'Minimum drill': l.rules.minDrill,
      'Minimum annular ring': l.rules.minAnnularRing,
      'Copper to board edge': l.rules.edgeClearance,
    };
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Design rules (mm)'),
        content: SizedBox(
          width: 320,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final k in values.keys)
                TextFormField(
                  initialValue: '${values[k]}',
                  decoration: InputDecoration(labelText: k),
                  onChanged: (s) {
                    final v = double.tryParse(s.trim());
                    if (v != null && v > 0 && v < 20) values[k] = v;
                  },
                ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Apply')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    _set(() {
      l.rules = DesignRules(
        clearance: values['Clearance']!,
        minTrackWidth: values['Minimum track width']!,
        minDrill: values['Minimum drill']!,
        minAnnularRing: values['Minimum annular ring']!,
        edgeClearance: values['Copper to board edge']!,
      );
      _invalidateCheck();
      _dirty = true;
    });
  }

  Future<void> _changeFootprint(PlacedPart part) async {
    final needed = part.defaultFootprint.pads.map((p) => p.number).toList();
    final options = [
      part.defaultFootprint,
      ...kFootprintLibrary.where((f) => f.name != part.defaultFootprint.name && f.covers(needed)),
    ];
    var query = '';
    final chosen = await showDialog<Footprint>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) {
          final shown = options
              .where((f) => '${f.name} ${f.category}'.toLowerCase().contains(query))
              .toList();
          return AlertDialog(
            title: Text('Footprint for ${part.ref} (${needed.length} pins)'),
            content: SizedBox(
              width: 520,
              height: 460,
              child: Column(
                children: [
                  TextField(
                    autofocus: true,
                    decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search'),
                    onChanged: (s) => setLocal(() => query = s.trim().toLowerCase()),
                  ),
                  if (part.defaultFootprint.category == 'Transistor')
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                        'Pin order differs between transistor packages and makers. '
                        'Check pads 1-2-3 against the datasheet.',
                        style: TextStyle(color: Color(0xFFFFB020), fontSize: 12),
                      ),
                    ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: shown.length,
                      itemBuilder: (context, i) {
                        final f = shown[i];
                        return ListTile(
                          leading: SizedBox(width: 56, height: 56, child: CustomPaint(painter: _FootprintPainter(f))),
                          title: Text(f.name),
                          subtitle: Text(
                            '${f.category} · ${f.pads.length} pads · ${f.hasSmdPads ? 'SMD' : 'through-hole'}',
                          ),
                          selected: f.name == part.footprint.name,
                          onTap: () => Navigator.pop(context, f),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton.icon(
                onPressed: () async {
                  final kfp = await KicadLibraryBrowserScreen.pickFootprint(context);
                  if (kfp != null && context.mounted) Navigator.pop(context, kfp);
                },
                icon: const Icon(Icons.inventory_2_outlined, size: 17),
                label: const Text('Browse KiCad Footprints…'),
              ),
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            ],
          );
        },
      ),
    );
    if (chosen == null || !mounted) return;
    _set(() {
      part.footprint = chosen;
      _invalidateCheck();
      _dirty = true;
    });
  }

  void _contextMenu(Offset at) async {
    if (_selection.isEmpty) return;
    final net = _netOfSelection();
    PopupMenuItem<VoidCallback> item(String label, VoidCallback run) =>
        PopupMenuItem(value: run, height: 34, child: Text(label));
    final parts = _selectedParts;
    final run = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: [
        item('Rotate (R)', _rotate),
        item('Flip to other side (Shift+F)', _flipSide),
        item(_allLocked ? 'Unlock' : 'Lock', _toggleLock),
        if (parts.length == 1) item('Change footprint…', () => _changeFootprint(parts.first)),
        item('Copy (Ctrl+C)', _copy),
        item('Delete (Del)', _deleteSelected),
        if (net != null) item('Highlight net $net (H)', _toggleHighlight),
        if (net != null) item('Unroute net $net', () => _unroute(net: net)),
      ],
    );
    run?.call();
    _focus.requestFocus();
  }

  // ------------------------------------------------------------------
  // export
  // ------------------------------------------------------------------

  void _open3d() {
    final l = _layout;
    if (l == null) return;
    _set(_finishRoute);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => Pcb3dScreen(layout: l, name: _boardName),
      ),
    );
  }

  Future<void> _exportGerber() async {
    final l = _layout;
    if (l == null) return;
    _set(_finishRoute);
    final issues = PcbDrc.run(l);
    if (issues.isNotEmpty) {
      final go = await _confirm(
        'Rule check found problems',
        '${issues.length} problems (short circuits, tight spacing or missing tracks). '
            'A maker may reject or mis-build this board. Export anyway?',
      );
      if (!mounted) return;
      if (!go) {
        _runDrc();
        return;
      }
    }
    if (_dirty) await _save();
    try {
      final r = await PcbGerberFiles.export(l, _boardName);
      if (r != null) _toast('Gerber files saved: $r');
    } catch (e) {
      _toast('Could not export Gerber files: $e');
    }
  }

  Future<void> _exportText(String suffix, String Function(PcbLayout) make) async {
    final l = _layout;
    if (l == null) return;
    _set(_finishRoute);
    try {
      final folder = await WorkspaceSettings.instance.pickFolder();
      if (folder == null) return;
      final stem = widget.name.replaceAll(RegExp(r'[^A-Za-z0-9 ._-]+'), '_').trim();
      final file = File('$folder${Platform.pathSeparator}${stem.isEmpty ? 'circuit' : stem}-$suffix');
      await file.writeAsString(make(l), flush: true);
      _toast('Saved ${file.path}');
    } catch (e) {
      _toast('Could not export: $e');
    }
  }
}
