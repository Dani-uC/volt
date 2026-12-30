part of '../pcb_editor_screen.dart';

const _toolInfo = <_Tool, (IconData, String)>{
  _Tool.select: (Icons.near_me_outlined, 'Select and move (Esc)'),
  _Tool.pan: (Icons.pan_tool_outlined, 'Pan (or right-drag)'),
  _Tool.track: (Icons.timeline, 'Track (W)'),
  _Tool.via: (Icons.radio_button_checked, 'Via (V)'),
  _Tool.pour: (Icons.format_color_fill, 'Copper area (E)'),
  _Tool.keepout: (Icons.block, 'Keep-out area'),
  _Tool.hole: (Icons.trip_origin, 'Mounting hole'),
  _Tool.text: (Icons.text_fields, 'Text (S)'),
  _Tool.line: (Icons.show_chart, 'Line'),
  _Tool.rect: (Icons.crop_square, 'Rectangle'),
  _Tool.circle: (Icons.circle_outlined, 'Circle (C)'),
  _Tool.arc: (Icons.architecture, 'Arc: start, end, middle (U)'),
  _Tool.dimension: (Icons.straighten, 'Dimension (N)'),
  _Tool.measure: (Icons.square_foot, 'Measure distance (M)'),
  _Tool.outline: (Icons.polyline_outlined, 'Draw board outline'),
  _Tool.origin: (Icons.my_location, 'Set canvas origin'),
};

extension _PcbPanels on _PcbEditorScreenState {
  static const _panel = _PcbEditorScreenState._panel;
  static const _line = _PcbEditorScreenState._line;
  static const _text = _PcbEditorScreenState._text;
  static const _dim = _PcbEditorScreenState._dim;
  static const _accent = _PcbEditorScreenState._accent;

  // ------------------------------------------------------------------
  // menus and toolbars
  // ------------------------------------------------------------------

  Widget _menu(String label, List<Widget> children) => SubmenuButton(menuChildren: children, child: Text(label));

  Widget _item(String label, VoidCallback? run, {String? keys, bool? checked, bool requireLayout = true}) => MenuItemButton(
    onPressed: (requireLayout && _layout == null) ? null : run,
    leadingIcon: checked == null ? null : Icon(checked ? Icons.check : null, size: 16),
    trailingIcon: keys == null ? null : Text(keys, style: const TextStyle(color: _dim, fontSize: 11)),
    child: Text(label),
  );

  Widget _menuRow() {
    return Container(
      color: _panel,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(
        children: [
          IconButton(tooltip: 'Back to the circuit', onPressed: _close, icon: const Icon(Icons.arrow_back)),
          MenuBar(
            style: const MenuStyle(
              backgroundColor: WidgetStatePropertyAll(_panel),
              elevation: WidgetStatePropertyAll(0),
            ),
            children: [
              _menu('File', [
                _item('Save', _save, keys: 'Ctrl+S'),
                _item('Open external board (.kicad_pcb / .voltpcb / Gerber)…', _openExternalBoard, requireLayout: false),
                _item('Open Gerber / Drill viewer…', () => GerberViewerScreen.open(context), requireLayout: false),
                _item('Export Gerber and drill files…', _exportGerber),
                _item('Export BOM (CSV)…', () => _exportText('bom.csv', PcbOutputs.bom)),
                _item('Export pick-and-place (CSV)…', () => _exportText('cpl.csv', PcbOutputs.placement)),
                _item('Export top view (SVG)…', () => _exportText('top.svg', PcbOutputs.svg)),
                _item(
                  'Export bottom view (SVG)…',
                  () => _exportText('bottom.svg', (l) => PcbOutputs.svg(l, side: kBottomLayer)),
                ),
              ]),
              _menu('Edit', [
                _item('Undo', () => _step(_undo, _redo), keys: 'Ctrl+Z'),
                _item('Redo', () => _step(_redo, _undo), keys: 'Ctrl+Y'),
                _item('Select all', _selectAll, keys: 'Ctrl+A'),
                _item('Copy', _copy, keys: 'Ctrl+C'),
                _item('Paste', _paste, keys: 'Ctrl+V'),
                _item('Duplicate', _duplicate, keys: 'Ctrl+D'),
                _item('Delete', _deleteSelected, keys: 'Del'),
                _item('Rotate', _rotate, keys: 'R'),
                _item('Flip to other side', _flipSide, keys: 'Shift+F'),
                _item('Lock / unlock', _toggleLock),
                _menu('Align', [
                  for (final (how, name) in const [
                    ('left', 'Left'),
                    ('centreX', 'Centre'),
                    ('right', 'Right'),
                    ('top', 'Top'),
                    ('centreY', 'Middle'),
                    ('bottom', 'Bottom'),
                    ('spreadX', 'Spread across'),
                    ('spreadY', 'Spread down'),
                  ])
                    _item(name, () => _align(how)),
                ]),
              ]),
              _menu('Place', [
                _item('KiCad Symbol / Footprint library…', _browseKicadLibraries, requireLayout: false),
                const Divider(height: 8),
                for (final e in _toolInfo.entries)
                  if (e.key != _Tool.select && e.key != _Tool.pan) _item(e.value.$2, () => _setTool(e.key)),
              ]),
              _menu('Route', [
                _item('Route track', () => _setTool(_Tool.track), keys: 'W'),
                _item('Auto-route', _autoRoute),
                _item('Stitch vias between pours', _stitch),
                _item(
                  'Teardrops',
                  () => _set(() {
                    _layout!.teardrops = !_layout!.teardrops;
                    _dirty = true;
                  }),
                  checked: _layout?.teardrops ?? false,
                ),
                _item('Unroute all', _unrouteAll),
              ]),
              _menu('Tools', [
                _item('Check design rules', _runDrc),
                _item('Design rules…', _editRules),
                _item('Auto-place parts', _autoPlace),
                _item('Shrink board to fit parts', _fitBoard),
              ]),
              _menu('View', [
                for (final v in _LayerView.values)
                  _item(v.label, () => _set(() => _view = v), checked: _view == v),
                const Divider(height: 8),
                _item('Board preview', () => _set(() => _preview = !_preview), keys: 'P', checked: _preview),
                _item(
                  'View from bottom',
                  () => _set(() {
                    _flipped = !_flipped;
                    _needFit = true;
                  }),
                  checked: _flipped,
                ),
                _item('Grid', () => _set(() => _showGrid = !_showGrid), keys: 'G', checked: _showGrid),
                _item('Units in mil', () => _set(() => _mil = !_mil), keys: 'Q', checked: _mil),
                _item('Fit board to window', () => _set(() => _needFit = true), keys: 'F'),
                _item('3D view', _open3d),
              ]),
            ],
          ),
          const Spacer(),
          Text(
            '$_boardName${_dirty ? '  •' : ''}',
            style: const TextStyle(color: _text, fontWeight: FontWeight.w700),
          ),
          const SizedBox(width: 8),
        ],
      ),
    );
  }

  Widget _drop<T>(String label, T value, List<T> values, String Function(T) show, void Function(T) onSet) {
    return Padding(
      padding: const EdgeInsets.only(right: 14),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$label ', style: const TextStyle(color: _dim, fontSize: 12)),
          DropdownButton<T>(
            value: value,
            isDense: true,
            focusColor: Colors.transparent,
            style: const TextStyle(color: _text, fontSize: 12),
            items: [
              // A saved value that is not in the list still has to show.
              for (final v in {value, ...values}) DropdownMenuItem(value: v, child: Text(show(v))),
            ],
            onChanged: (v) {
              if (v != null) onSet(v);
              _focus.requestFocus();
            },
          ),
        ],
      ),
    );
  }

  Widget _optionsRow() {
    Widget act(IconData icon, String tip, VoidCallback? run, {bool on = false}) => IconButton(
      tooltip: tip,
      visualDensity: VisualDensity.compact,
      onPressed: _layout == null ? null : run,
      isSelected: on,
      color: on ? _accent : _text,
      icon: Icon(icon, size: 18),
    );
    final grids = _mil ? const [0.127, 0.254, 0.635, 1.27, 2.54] : const [0.1, 0.25, 0.5, 1.0, 1.27, 2.54];
    return Container(
      color: _panel,
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          act(Icons.undo, 'Undo (Ctrl+Z)', _undo.isEmpty ? null : () => _step(_undo, _redo)),
          act(Icons.redo, 'Redo (Ctrl+Y)', _redo.isEmpty ? null : () => _step(_redo, _undo)),
          act(Icons.save_outlined, 'Save (Ctrl+S)', _save),
          act(Icons.fit_screen_outlined, 'Fit (F)', () => _set(() => _needFit = true)),
          act(Icons.auto_fix_high, 'Auto-route', _autoRoute),
          act(Icons.fact_check_outlined, 'Check rules', _runDrc),
          act(Icons.visibility_outlined, 'Preview (P)', () => _set(() => _preview = !_preview), on: _preview),
          act(Icons.folder_zip_outlined, 'Gerber', _exportGerber),
          act(Icons.view_in_ar_outlined, '3D view', _open3d),
          const SizedBox(width: 10),
          Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _drop<double>('Grid', _grid, grids, _fmtU, (v) => _set(() => _grid = v)),
                _drop<double>(
                  'Width',
                  _route?.width ?? _trackWidth,
                  const [0.15, 0.2, 0.25, 0.3, 0.4, 0.5, 0.6, 0.8, 1.0, 1.5, 2.0],
                  _fmtU,
                  _setWidth,
                ),
                _drop<CornerMode>(
                  'Corners',
                  _corner,
                  CornerMode.values,
                  (m) => switch (m) {
                    CornerMode.diagonal => '45°',
                    CornerMode.square => '90°',
                    CornerMode.free => 'Any angle',
                  },
                  (v) => _set(() => _corner = v),
                ),
                _drop<(double, double)>(
                  'Via',
                  (_viaDia, _viaDrill),
                  const [(0.6, 0.3), (0.8, 0.4), (1.0, 0.5), (1.2, 0.6)],
                  (v) => '${v.$1} / ${v.$2} mm',
                  (v) => _set(() {
                    _viaDia = v.$1;
                    _viaDrill = v.$2;
                  }),
                ),
                if (_netNames.isNotEmpty)
                  _drop<String>('Net', _net ?? _netNames.first, _netNames, (n) => n, (v) => _set(() => _net = v)),
                _drop<GraphicLayer>(
                  'Draw on',
                  _drawLayer,
                  GraphicLayer.values,
                  (g) => switch (g) {
                    GraphicLayer.topSilk => 'Top silk',
                    GraphicLayer.bottomSilk => 'Bottom silk',
                    GraphicLayer.document => 'Document',
                  },
                  (v) => _set(() => _drawLayer = v),
                ),
                if (_tool == _Tool.hole)
                  _drop<double>('Hole', _holeDia, const [2.2, 2.7, 3.2, 4.3], _fmtU, (v) => _set(() => _holeDia = v)),
                if (_tool == _Tool.text)
                  _drop<double>(
                    'Text',
                    _textHeight,
                    const [1.0, 1.5, 2.0, 3.0],
                    _fmtU,
                    (v) => _set(() => _textHeight = v),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _toolPalette() {
    return Container(
      color: _panel,
      width: 44,
      child: ListView(
        children: [
          for (final e in _toolInfo.entries)
            IconButton(
              tooltip: e.value.$2,
              visualDensity: VisualDensity.compact,
              style: IconButton.styleFrom(
                backgroundColor: _tool == e.key ? const Color(0x334CC9F0) : null,
              ),
              color: _tool == e.key ? _accent : _text,
              onPressed: () => _setTool(e.key),
              icon: Icon(e.value.$1, size: 19),
            ),
        ],
      ),
    );
  }

  /// Layer tabs along the bottom, one colour per copper layer.
  Widget _layerBar(PcbLayout l) {
    return Container(
      color: _panel,
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (final z in l.stack)
            InkWell(
              onTap: () => _switchLayer(z),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(width: 3, color: z == _layer ? _Colors.layer(z) : Colors.transparent),
                  ),
                ),
                child: Row(
                  children: [
                    Container(width: 12, height: 12, color: _Colors.layer(z)),
                    const SizedBox(width: 6),
                    Text(
                      layerName(z),
                      style: TextStyle(
                        color: z == _layer ? _text : _dim,
                        fontSize: 12,
                        fontWeight: z == _layer ? FontWeight.w700 : FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(width: 16),
          for (final v in _LayerView.values)
            Padding(
              padding: const EdgeInsets.only(right: 6, top: 2),
              child: ChoiceChip(
                label: Text(v.label, style: const TextStyle(fontSize: 11)),
                visualDensity: VisualDensity.compact,
                selected: _view == v,
                onSelected: (_) => _set(() {
                  _finishRoute();
                  _draw.clear();
                  _view = v;
                }),
              ),
            ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------------
  // side panel
  // ------------------------------------------------------------------

  Widget _label(String t) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 6),
    child: Text(
      t.toUpperCase(),
      style: const TextStyle(color: _dim, fontSize: 11, letterSpacing: 1.2, fontWeight: FontWeight.w700),
    ),
  );

  Widget _note(String t) => Text(t, style: const TextStyle(color: _dim, fontSize: 12, height: 1.4));

  /// A length box in the current unit. Enter applies it.
  Widget _lengthField(String label, double mm, void Function(double) onSet) {
    return Padding(
      padding: const EdgeInsets.only(right: 8, bottom: 8),
      child: TextFormField(
        key: ValueKey('$label-$_unit-${mm.toStringAsFixed(3)}'),
        initialValue: _fmt(mm),
        style: const TextStyle(color: _text, fontSize: 13),
        decoration: InputDecoration(labelText: '$label ($_unit)', isDense: true, border: const OutlineInputBorder()),
        onFieldSubmitted: (s) {
          final v = double.tryParse(s.trim());
          if (v != null && v.isFinite) {
            _set(() {
              onSet(_mil ? v * 0.0254 : v);
              _dirty = true;
            });
          }
          _focus.requestFocus();
        },
      ),
    );
  }

  Widget _pair(Widget a, Widget b) => Row(children: [Expanded(child: a), Expanded(child: b)]);

  Widget _sidePanel(PcbLayout l) {
    return Container(
      color: _panel,
      child: Column(
        children: [
          Row(
            children: [
              for (final (tab, name) in const [
                (_Tab.properties, 'Props'),
                (_Tab.layers, 'Layers'),
                (_Tab.nets, 'Nets'),
                (_Tab.parts, 'Parts'),
                (_Tab.drc, 'DRC'),
              ])
                Expanded(
                  child: InkWell(
                    onTap: () => _set(() => _tab = tab),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      decoration: BoxDecoration(
                        border: Border(bottom: BorderSide(width: 2, color: _tab == tab ? _accent : _line)),
                      ),
                      child: Text(
                        name,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: _tab == tab ? _text : _dim, fontSize: 12),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
              children: switch (_tab) {
                _Tab.properties => _properties(l),
                _Tab.layers => _layersTab(l),
                _Tab.nets => _netsTab(l),
                _Tab.parts => _partsTab(l),
                _Tab.drc => _drcTab(),
              },
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _properties(PcbLayout l) {
    if (_selection.isEmpty) return _boardProperties(l);
    if (_selection.length > 1) {
      return [
        _label('${_selection.length} selected'),
        _note('Drag to move. Arrows nudge. Edit > Align lines parts and objects up.'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            OutlinedButton(onPressed: _rotate, child: const Text('Rotate')),
            OutlinedButton(onPressed: _flipSide, child: const Text('Flip side')),
            OutlinedButton(onPressed: _toggleLock, child: const Text('Lock')),
            OutlinedButton(onPressed: _deleteSelected, child: const Text('Delete')),
          ],
        ),
      ];
    }
    final (kind, id) = _selection.first;
    final delete = Align(
      alignment: Alignment.centerLeft,
      child: TextButton(onPressed: _deleteSelected, child: const Text('Delete')),
    );
    switch (kind) {
      case _Kind.part:
        final p = l.partByRef(id as String);
        if (p == null) return const [];
        return [
          _label('Part ${p.ref}'),
          _note('${p.type}\n${p.value}\n${p.footprint.name}'),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: () => _changeFootprint(p), child: const Text('Change footprint…')),
          const SizedBox(height: 10),
          _pair(
            _lengthField('X', p.x - l.canvasOrigin.dx, (v) => p.x = v + l.canvasOrigin.dx),
            _lengthField('Y', p.y - l.canvasOrigin.dy, (v) => p.y = v + l.canvasOrigin.dy),
          ),
          _note('Turned ${p.rotation}°  ·  ${layerName(p.side)} side'),
          Wrap(
            spacing: 6,
            children: [
              TextButton(onPressed: _rotate, child: const Text('Rotate')),
              TextButton(onPressed: _flipSide, child: const Text('Flip side')),
              TextButton(onPressed: _toggleLock, child: Text(p.locked ? 'Unlock' : 'Lock')),
            ],
          ),
        ];
      case _Kind.track:
        final t = l.tracks.where((t) => t.id == id).firstOrNull;
        if (t == null) return const [];
        return [
          _label('Track ${t.id}'),
          _note('Net ${t.net}\nLength ${_fmtU(t.length)}\nDrag a corner to reshape it.'),
          const SizedBox(height: 10),
          _lengthField('Width', t.width, (v) => t.width = v.clamp(0.05, 20.0)),
          _drop<int>('Layer', t.layer, l.stack, layerName, (z) => _set(() {
            t.layer = z;
            _dirty = true;
          })),
          delete,
          TextButton(onPressed: () => _unroute(net: t.net), child: const Text('Unroute whole net')),
        ];
      case _Kind.via:
        final v = l.vias.where((v) => v.id == id).firstOrNull;
        if (v == null) return const [];
        return [
          _label('Via ${v.id}'),
          _note('Net ${v.net}\n${_fmtU(v.diameter)} across, ${_fmtU(v.drill)} drill\nThrough all ${l.copperLayers} layers'),
          delete,
        ];
      case _Kind.pour:
        final q = l.pours.where((q) => q.id == id).firstOrNull;
        if (q == null) return const [];
        return [
          _label('Copper area ${q.id}'),
          _note('Net ${q.net}  ·  ${layerName(q.layer)}'),
          delete,
        ];
      case _Kind.item:
        final i = l.items.where((i) => i.id == id).firstOrNull;
        if (i == null) return const [];
        return [
          ...switch (i) {
            PcbHole() => [
              _label('Mounting hole'),
              _lengthField('Diameter', i.diameter, (v) => i.diameter = v.clamp(0.3, 30.0)),
            ],
            PcbText() => [
              _label('Text'),
              OutlinedButton(
                onPressed: () async {
                  final s = await _askText('Edit text', i.text);
                  if (s != null && s.trim().isNotEmpty && mounted) {
                    _set(() {
                      i.text = s.trim();
                      _dirty = true;
                    });
                  }
                },
                child: Text(i.text, overflow: TextOverflow.ellipsis),
              ),
              const SizedBox(height: 10),
              _lengthField('Height', i.height, (v) => i.height = v.clamp(0.5, 20.0)),
              _note('${i.layer.name}  ·  turned ${i.rotation}°'),
            ],
            PcbGraphic() => [
              _label('${i.kind.name} drawing'),
              _lengthField('Line width', i.width, (v) => i.width = v.clamp(0.05, 5.0)),
              _note(i.layer.name),
            ],
            PcbKeepout() => [_label('Keep-out area'), _note('No tracks, vias or poured copper inside.')],
            PcbDimension() => [_label('Dimension'), _note(_fmtU(i.length))],
          },
          TextButton(onPressed: _toggleLock, child: Text(i.locked ? 'Unlock' : 'Lock')),
          delete,
        ];
    }
  }

  List<Widget> _boardProperties(PcbLayout l) => [
    _label('Copper layers'),
    Wrap(
      spacing: 6,
      children: [
        for (final n in const [2, 4, 6, 8])
          ChoiceChip(label: Text('$n'), selected: l.copperLayers == n, onSelected: (_) => _setLayerCount(n)),
      ],
    ),
    _label('Board shape'),
    Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final (shape, name) in const [
          (BoardShape.rectangle, 'Rectangle'),
          (BoardShape.rounded, 'Rounded'),
          (BoardShape.circle, 'Circle'),
          (BoardShape.custom, 'Draw my own'),
        ])
          ChoiceChip(
            label: Text(name, style: const TextStyle(fontSize: 12)),
            selected: _tool == _Tool.outline ? shape == BoardShape.custom : l.shape == shape,
            onSelected: (_) => _setShape(shape),
          ),
      ],
    ),
    if (l.shape != BoardShape.custom) ...[
      _label('Board size'),
      _pair(
        _lengthField('Width', l.width, (v) {
          l.width = v.clamp(10.0, 500.0).toDouble();
          _needFit = true;
        }),
        _lengthField('Height', l.height, (v) {
          l.height = v.clamp(10.0, 500.0).toDouble();
          _needFit = true;
        }),
      ),
    ],
    _label('Copper area'),
    OutlinedButton(
      onPressed: () => _set(() => _addPour(const [])),
      child: Text('Pour whole ${layerName(_layer)} layer with ${_net ?? '—'}'),
    ),
  ];

  Widget _eye(String name, Color colour, bool shown, VoidCallback toggle, {VoidCallback? pick, bool active = false}) {
    return InkWell(
      onTap: pick ?? toggle,
      child: Container(
        color: active ? const Color(0x224CC9F0) : null,
        child: Row(
          children: [
            const SizedBox(width: 4),
            Container(width: 14, height: 14, color: colour),
            const SizedBox(width: 8),
            Expanded(child: Text(name, style: const TextStyle(color: _text, fontSize: 12.5))),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: shown ? 'Hide' : 'Show',
              onPressed: toggle,
              icon: Icon(shown ? Icons.visibility : Icons.visibility_off, size: 16, color: shown ? _text : _dim),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _layersTab(PcbLayout l) {
    void toggle<T>(Set<T> set, T v) => _set(() => set.contains(v) ? set.remove(v) : set.add(v));
    return [
      _label('Copper (top to bottom)'),
      for (final z in l.stack)
        _eye(
          layerName(z),
          _Colors.layer(z),
          !_hiddenLayers.contains(z),
          () => toggle(_hiddenLayers, z),
          pick: () => _switchLayer(z),
          active: z == _layer,
        ),
      _label('Other'),
      for (final (s, name, colour) in const [
        (_Show.topSilk, 'Top silk', _Colors.topSilk),
        (_Show.bottomSilk, 'Bottom silk', _Colors.bottomSilk),
        (_Show.pads, 'Multi-layer pads and vias', _Colors.multi),
        (_Show.ratlines, 'Ratlines', _Colors.ratline),
        (_Show.netNames, 'Net names', _Colors.select),
        (_Show.courtyard, 'Courtyards', Color(0xFF666666)),
        (_Show.keepout, 'Keep-outs', _Colors.keepout),
        (_Show.document, 'Document and dimensions', _Colors.document),
      ])
        _eye(name, colour, !_hidden.contains(s), () => toggle(_hidden, s)),
    ];
  }

  List<Widget> _netsTab(PcbLayout l) {
    final open = <String, int>{};
    for (final w in PcbDrc.airWires(l)) {
      open[w.net] = (open[w.net] ?? 0) + 1;
    }
    return [
      _label('Nets (${_netNames.length})'),
      _note('Click to highlight. The pencil sets the width used when routing that net.'),
      for (final n in _netNames)
        InkWell(
          onTap: () => _set(() => _highlight = _highlight == n ? null : n),
          child: Container(
            color: _highlight == n ? const Color(0x334CC9F0) : null,
            padding: const EdgeInsets.only(left: 4),
            child: Row(
              children: [
                Expanded(child: Text(n, style: const TextStyle(color: _text, fontSize: 12.5))),
                Text(
                  '${open[n] == null ? 'routed' : '${open[n]} open'}'
                  '${l.netWidths[n] == null ? '' : ' · ${_fmtU(l.netWidths[n]!)}'}',
                  style: TextStyle(color: open[n] == null ? _dim : _Colors.topSilk, fontSize: 11),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Track width for $n',
                  icon: const Icon(Icons.edit_outlined, size: 14),
                  onPressed: () async {
                    final s = await _askText('Track width for $n (mm, empty = default)', '${l.netWidths[n] ?? ''}');
                    if (s == null || !mounted) return;
                    final v = double.tryParse(s.trim());
                    _set(() {
                      if (v != null && v > 0 && v <= 20) {
                        l.netWidths[n] = v;
                      } else if (s.trim().isEmpty) {
                        l.netWidths.remove(n);
                      }
                      _dirty = true;
                    });
                  },
                ),
              ],
            ),
          ),
        ),
    ];
  }

  List<Widget> _partsTab(PcbLayout l) {
    final bad = l.problemRefs();
    return [
      _label('Parts (${l.parts.length})'),
      for (final p in l.parts)
        InkWell(
          onTap: () {
            _set(() {
              _selection
                ..clear()
                ..add((_Kind.part, p.ref));
            });
            _jumpTo(Offset(p.x, p.y));
          },
          child: Container(
            color: _selection.contains((_Kind.part, p.ref)) ? const Color(0x224CC9F0) : null,
            padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 4),
            child: Row(
              children: [
                SizedBox(
                  width: 40,
                  child: Text(
                    p.ref,
                    style: TextStyle(
                      color: bad.contains(p.ref) ? const Color(0xFFFF6B6B) : _accent,
                      fontFamily: 'monospace',
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    '${p.value}  ·  ${p.footprint.name}',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: _text, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        ),
    ];
  }

  List<Widget> _drcTab() => [
    const SizedBox(height: 10),
    OutlinedButton(onPressed: _runDrc, child: const Text('Check design rules')),
    TextButton(onPressed: _editRules, child: const Text('Edit rules…')),
    if (_checked)
      _label(_issues.isEmpty ? 'All good' : '${_issues.length} found (check again after edits)'),
    for (final i in _issues.take(100))
      InkWell(
        onTap: () => _jumpTo(i.at),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text(
            i.message,
            style: TextStyle(
              color: i.kind == 'unrouted' ? const Color(0xFFFFD84D) : const Color(0xFFFF6B6B),
              fontSize: 12,
            ),
          ),
        ),
      ),
    if (_issues.length > 100) _note('… and ${_issues.length - 100} more'),
  ];

  Widget _statusBar(PcbLayout? l) {
    var text = '';
    if (l != null) {
      final at = _cursorWorld - l.canvasOrigin;
      final d = _cursorWorld - _cursorRef;
      final open = PcbDrc.airWires(l).length;
      final bad = l.problemRefs().length;
      text =
          'X ${_fmt(at.dx)}  Y ${_fmt(at.dy)}  $_unit    dX ${_fmt(d.dx)}  dY ${_fmt(d.dy)}    '
          '${_fmt(l.width)} × ${_fmt(l.height)} $_unit  ·  ${l.copperLayers} layers  ·  '
          '${l.parts.length} parts  ·  ${l.nets.length} nets  ·  '
          '${open == 0 ? 'all connections routed' : '$open to route'}'
          '${bad == 0 ? '' : '  ·  $bad parts overlap or hang off the board'}';
    }
    final hint = switch (_tool) {
      _Tool.track =>
        'Click a pad to start, click corners, click the same net to finish · V via to next layer · T/B/1–6 via to a layer · L corner style · Space flips bend · +/- width · Esc stops',
      _Tool.pour || _Tool.keepout || _Tool.outline => 'Click corners · click the first one, right-click or Enter to close · Esc cancels',
      _Tool.line => 'Click points · right-click or Enter to finish',
      _Tool.arc => 'Click the start, the end, then a point the arc passes through',
      _Tool.rect || _Tool.circle || _Tool.dimension || _Tool.measure => 'Click two points',
      _Tool.select => 'Drag to move or box-select · Shift-click adds · right-drag pans · wheel zooms · right-click for more',
      _ => 'Click to place · Esc stops',
    };
    return Container(
      color: _panel,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      child: Text(
        '$text\n$hint',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: _dim, fontSize: 11, height: 1.5),
      ),
    );
  }
}
