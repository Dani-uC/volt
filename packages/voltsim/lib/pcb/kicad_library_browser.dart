import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../voltSim/desktop/workspace.dart';
import 'kicad_library_engine.dart';
import 'pcb_footprints.dart';

class KicadBrowserSelection {
  const KicadBrowserSelection({
    required this.refPrefix,
    required this.value,
    required this.footprint,
  });

  final String refPrefix;
  final String value;
  final Footprint footprint;
}

class KicadSymbolPainter extends CustomPainter {
  KicadSymbolPainter(this.symbol);
  final KicadSymbol symbol;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF0A0D12));
    final b = symbol.bounds;
    final bw = math.max(4.0, b.width);
    final bh = math.max(4.0, b.height);
    final scale = math.min((size.width - 40) / bw, (size.height - 40) / bh);
    final cx = size.width / 2;
    final cy = size.height / 2;
    final bx = (b.left + b.right) / 2;
    final by = (b.top + b.bottom) / 2;

    // KiCad symbol coordinates are y-up -> flip y for screen canvas.
    Offset pt(double x, double y) => Offset(
      cx + (x - bx) * scale,
      cy - (y - by) * scale,
    );

    final outline = Paint()
      ..color = const Color(0xFFFFD166)
      ..strokeWidth = 1.8
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final pinPaint = Paint()
      ..color = const Color(0xFF4CC9F0)
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;

    for (final g in symbol.graphics) {
      switch (g) {
        case KicadSymRect(:final x1, :final y1, :final x2, :final y2):
          canvas.drawRect(Rect.fromPoints(pt(x1, y1), pt(x2, y2)), outline);
        case KicadSymPolyline(:final points):
          if (points.length >= 2) {
            final p0 = pt(points.first.dx, points.first.dy);
            final path = Path()..moveTo(p0.dx, p0.dy);
            for (final q in points.skip(1)) {
              final pq = pt(q.dx, q.dy);
              path.lineTo(pq.dx, pq.dy);
            }
            canvas.drawPath(path, outline);
          }
        case KicadSymCircle(:final cx, :final cy, :final radius):
          canvas.drawCircle(pt(cx, cy), radius * scale, outline);
        case KicadSymArc(:final start, :final mid, :final end):
          final p0 = pt(start.dx, start.dy);
          final p1 = pt(mid.dx, mid.dy);
          final p2 = pt(end.dx, end.dy);
          final path = Path()
            ..moveTo(p0.dx, p0.dy)
            ..quadraticBezierTo(p1.dx, p1.dy, p2.dx, p2.dy);
          canvas.drawPath(path, outline);
      }
    }

    for (final pin in symbol.pins) {
      final rad = pin.angle * math.pi / 180.0;
      final a = pt(pin.x, pin.y);
      final bPos = pt(pin.x + math.cos(rad) * pin.length, pin.y + math.sin(rad) * pin.length);
      canvas.drawLine(a, bPos, pinPaint);
      canvas.drawCircle(a, 2.5, Paint()..color = const Color(0xFFFF595E));

      if (pin.name.isNotEmpty && pin.name != '~') {
        final tp = TextPainter(
          text: TextSpan(
            text: pin.name,
            style: const TextStyle(color: Color(0xFFE7ECF2), fontSize: 10),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, bPos + const Offset(3, -6));
      }
    }
  }

  @override
  bool shouldRepaint(covariant KicadSymbolPainter old) => old.symbol != symbol;
}

class KicadFootprintPreviewPainter extends CustomPainter {
  KicadFootprintPreviewPainter(this.footprint);
  final Footprint footprint;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF0A0D12));
    final bw = math.max(2.0, footprint.halfW * 2);
    final bh = math.max(2.0, footprint.halfH * 2);
    final scale = math.min((size.width - 32) / bw, (size.height - 32) / bh);
    final c = Offset(size.width / 2, size.height / 2);

    Offset pt(double x, double y) => c + Offset(x, y) * scale;

    canvas.drawRect(
      Rect.fromCenter(center: c, width: bw * scale, height: bh * scale),
      Paint()
        ..color = const Color(0xFF2E3744)
        ..style = PaintingStyle.stroke,
    );

    final silk = Paint()
      ..color = const Color(0xFFFFCC00)
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke;

    for (final l in footprint.lines) {
      canvas.drawLine(pt(l.x1, l.y1), pt(l.x2, l.y2), silk);
    }
    for (final ci in footprint.circles) {
      canvas.drawCircle(pt(ci.cx, ci.cy), ci.r * scale, silk);
    }

    for (final pad in footprint.pads) {
      final p = pt(pad.x, pad.y);
      final w = math.max(3.0, pad.w * scale);
      final h = math.max(3.0, pad.h * scale);
      final cu = Paint()
        ..color = pad.isThrough ? const Color(0xFF46F0A0) : const Color(0xFFFF3B3B)
        ..style = PaintingStyle.fill;
      switch (pad.shape) {
        case PadShape.rect:
          canvas.drawRect(Rect.fromCenter(center: p, width: w, height: h), cu);
        case PadShape.oval:
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromCenter(center: p, width: w, height: h),
              Radius.circular(math.min(w, h) * 0.5),
            ),
            cu,
          );
        case PadShape.circle:
          canvas.drawCircle(p, w * 0.5, cu);
      }
      if (pad.isThrough) {
        canvas.drawCircle(
          p,
          math.max(1.2, pad.drill * 0.5 * scale),
          Paint()..color = const Color(0xFF0A0D12),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant KicadFootprintPreviewPainter old) =>
      old.footprint != footprint;
}

class KicadLibraryBrowserScreen extends StatefulWidget {
  const KicadLibraryBrowserScreen({
    super.key,
    this.initialTab = 0,
    this.pickFootprintOnly = false,
    this.allowPlaceOnPcb = false,
  });

  final int initialTab;
  final bool pickFootprintOnly;
  final bool allowPlaceOnPcb;

  static Future<KicadBrowserSelection?> openForPlacement(
    BuildContext context, {
    int initialTab = 0,
  }) =>
      Navigator.of(context).push<KicadBrowserSelection>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => KicadLibraryBrowserScreen(
            initialTab: initialTab,
            allowPlaceOnPcb: true,
          ),
        ),
      );

  static Future<Footprint?> pickFootprint(BuildContext context) async {
    final res = await Navigator.of(context).push<KicadBrowserSelection>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => const KicadLibraryBrowserScreen(
          initialTab: 1,
          pickFootprintOnly: true,
        ),
      ),
    );
    return res?.footprint;
  }

  static Future<void> open(BuildContext context) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => const KicadLibraryBrowserScreen(),
    ),
  );

  @override
  State<KicadLibraryBrowserScreen> createState() => _KicadLibraryBrowserScreenState();
}

class _KicadLibraryBrowserScreenState extends State<KicadLibraryBrowserScreen> {
  static const _bg = Color(0xFF0B0F14);
  static const _panel = Color(0xFF151A22);
  static const _line = Color(0xFF2E3744);
  static const _text = Color(0xFFE7ECF2);
  static const _dim = Color(0xFF8B96A8);
  static const _accent = Color(0xFF4CC9F0);

  final _engine = KicadLibraryEngine.instance;
  late int _tab = widget.pickFootprintOnly ? 1 : widget.initialTab;

  // Symbol state
  KicadSymbolLibEntry? _selSymLib;
  List<KicadSymbol> _libSymbols = const [];
  KicadSymbol? _selSymbol;
  String _symQuery = '';

  // Footprint state
  String? _selFpLib;
  KicadFootprintEntry? _selFpEntry;
  Footprint? _selFootprint;
  String _fpQuery = '';

  @override
  void initState() {
    super.initState();
    _engine.ensureIndexed();
    if (_engine.symbolLibraries.isNotEmpty) {
      _selectSymLib(_engine.symbolLibraries.first);
    }
    if (_engine.footprintLibraries.isNotEmpty) {
      _selFpLib = _engine.footprintLibraries.first;
    }
  }

  void _selectSymLib(KicadSymbolLibEntry lib) {
    final syms = _engine.loadSymbolLibrary(lib);
    setState(() {
      _selSymLib = lib;
      _libSymbols = syms;
      _selSymbol = syms.isNotEmpty ? syms.first : null;
    });
  }

  void _selectFpEntry(KicadFootprintEntry entry) {
    final fp = _engine.loadFootprint(entry);
    setState(() {
      _selFpEntry = entry;
      _selFootprint = fp;
    });
  }

  Future<void> _pickCustomFolder() async {
    final dirPath = await WorkspaceSettings.instance.pickFolder();
    if (dirPath == null || !mounted) return;
    _engine.setCustomRoot(Directory(dirPath));
    _engine.ensureIndexed();
    setState(() {
      _selSymLib = _engine.symbolLibraries.firstOrNull;
      _libSymbols = _selSymLib == null ? const [] : _engine.loadSymbolLibrary(_selSymLib!);
      _selSymbol = _libSymbols.firstOrNull;
      _selFpLib = _engine.footprintLibraries.firstOrNull;
      _selFpEntry = null;
      _selFootprint = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final root = _engine.root;
    return Theme(
      data: ThemeData.dark(useMaterial3: true),
      child: Scaffold(
        backgroundColor: _bg,
        body: SafeArea(
          child: Column(
            children: [
              _header(root),
              const Divider(height: 1, color: _line),
              Expanded(
                child: root == null ||
                        (_engine.symbolLibraries.isEmpty && _engine.footprints.isEmpty)
                    ? _missingView()
                    : (_tab == 0 ? _symbolsView() : _footprintsView()),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(Directory? root) {
    return Container(
      color: _panel,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Back',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.arrow_back, color: _text),
          ),
          const Text(
            'KiCad Component Libraries',
            style: TextStyle(color: _text, fontWeight: FontWeight.w700, fontSize: 14),
          ),
          const SizedBox(width: 16),
          if (!widget.pickFootprintOnly) ...[
            ChoiceChip(
              label: Text('Schematic Symbols (${_engine.symbolLibraries.length} libs)'),
              selected: _tab == 0,
              onSelected: (_) => setState(() => _tab = 0),
            ),
            const SizedBox(width: 8),
          ],
          ChoiceChip(
            label: Text('PCB Footprints (${_engine.footprints.length})'),
            selected: _tab == 1,
            onSelected: (_) => setState(() => _tab = 1),
          ),
          const Spacer(),
          TextButton.icon(
            onPressed: _pickCustomFolder,
            icon: const Icon(Icons.folder_open_outlined, size: 17),
            label: Text(root == null ? 'Select KiCad folder…' : 'Change folder…'),
          ),
        ],
      ),
    );
  }

  Widget _missingView() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.inventory_2_outlined, size: 48, color: _dim),
          const SizedBox(height: 12),
          const Text(
            'No KiCad libraries found in libraries/kicad/',
            style: TextStyle(color: _text, fontSize: 15),
          ),
          const SizedBox(height: 6),
          const Text(
            'Run apps/voltsim_desktop/tool/fetch_kicad_libraries.sh or select your local KiCad library folder.',
            style: TextStyle(color: _dim, fontSize: 12),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _pickCustomFolder,
            icon: const Icon(Icons.folder_open_outlined),
            label: const Text('Select KiCad Library Folder…'),
          ),
        ],
      ),
    );
  }

  Widget _symbolsView() {
    final q = _symQuery.trim().toLowerCase();
    final filteredSyms = _libSymbols
        .where((s) => q.isEmpty || '${s.name} ${s.description} ${s.keywords}'.toLowerCase().contains(q))
        .toList();
    final sym = _selSymbol;
    final linkedFp = (sym != null && sym.defaultFootprint.isNotEmpty)
        ? _engine.loadFootprintByFullName(sym.defaultFootprint)
        : null;

    return Row(
      children: [
        SizedBox(
          width: 240,
          child: ListView(
            children: [
              for (final lib in _engine.symbolLibraries)
                ListTile(
                  dense: true,
                  selected: lib == _selSymLib,
                  title: Text(lib.name, style: const TextStyle(fontSize: 13)),
                  onTap: () => _selectSymLib(lib),
                ),
            ],
          ),
        ),
        const VerticalDivider(width: 1, color: _line),
        SizedBox(
          width: 260,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(8),
                child: TextField(
                  decoration: const InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(Icons.search, size: 18),
                    hintText: 'Filter symbols…',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (v) => setState(() => _symQuery = v),
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: filteredSyms.length,
                  itemBuilder: (_, i) {
                    final s = filteredSyms[i];
                    return ListTile(
                      dense: true,
                      selected: s == _selSymbol,
                      title: Text(s.name, style: const TextStyle(fontSize: 13)),
                      subtitle: Text(
                        '${s.pins.length} pins${s.defaultFootprint.isEmpty ? '' : ' · ${s.defaultFootprint}'}',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, color: _dim),
                      ),
                      onTap: () => setState(() => _selSymbol = s),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        const VerticalDivider(width: 1, color: _line),
        Expanded(
          child: sym == null
              ? const Center(child: Text('Select a symbol', style: TextStyle(color: _dim)))
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                sym.fullName,
                                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: _text),
                              ),
                              if (sym.description.isNotEmpty)
                                Text(sym.description, style: const TextStyle(color: _dim, fontSize: 13)),
                            ],
                          ),
                        ),
                        if (widget.allowPlaceOnPcb && linkedFp != null)
                          FilledButton.icon(
                            onPressed: () => Navigator.pop(
                              context,
                              KicadBrowserSelection(
                                refPrefix: sym.referencePrefix,
                                value: sym.value,
                                footprint: linkedFp,
                              ),
                            ),
                            icon: const Icon(Icons.add_box_outlined, size: 18),
                            label: const Text('Place on PCB'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 240,
                      child: Row(
                        children: [
                          Expanded(
                            child: ClipRect(
                              child: CustomPaint(painter: KicadSymbolPainter(sym)),
                            ),
                          ),
                          if (linkedFp != null) ...[
                            const SizedBox(width: 12),
                            SizedBox(
                              width: 240,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Footprint: ${linkedFp.name}',
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: _accent, fontSize: 12),
                                  ),
                                  const SizedBox(height: 4),
                                  Expanded(
                                    child: ClipRect(
                                      child: CustomPaint(
                                        painter: KicadFootprintPreviewPainter(linkedFp),
                                        size: Size.infinite,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Pins (${sym.pins.length})',
                      style: const TextStyle(fontWeight: FontWeight.w700, color: _text),
                    ),
                    const SizedBox(height: 6),
                    for (final p in sym.pins)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          'Pin ${p.number.padRight(4)}  ${p.name.padRight(16)}  (${p.electricalType})',
                          style: const TextStyle(fontFamily: 'monospace', fontSize: 12, color: _dim),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _footprintsView() {
    final q = _fpQuery.trim().toLowerCase();
    final filtered = q.isNotEmpty
        ? _engine.footprints
            .where((f) => f.fullName.toLowerCase().contains(q))
            .take(300)
            .toList()
        : _engine.footprints.where((f) => f.library == _selFpLib).toList();
    final fp = _selFootprint;

    return Row(
      children: [
        SizedBox(
          width: 240,
          child: ListView(
            children: [
              for (final lib in _engine.footprintLibraries)
                ListTile(
                  dense: true,
                  selected: lib == _selFpLib && q.isEmpty,
                  title: Text(lib, style: const TextStyle(fontSize: 13)),
                  onTap: () => setState(() {
                    _fpQuery = '';
                    _selFpLib = lib;
                  }),
                ),
            ],
          ),
        ),
        const VerticalDivider(width: 1, color: _line),
        SizedBox(
          width: 280,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(8),
                child: TextField(
                  decoration: const InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(Icons.search, size: 18),
                    hintText: 'Search all footprints…',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (v) => setState(() => _fpQuery = v),
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: filtered.length,
                  itemBuilder: (_, i) {
                    final e = filtered[i];
                    return ListTile(
                      dense: true,
                      selected: e == _selFpEntry,
                      title: Text(e.name, style: const TextStyle(fontSize: 13)),
                      subtitle: Text(e.library, style: const TextStyle(fontSize: 11, color: _dim)),
                      onTap: () => _selectFpEntry(e),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        const VerticalDivider(width: 1, color: _line),
        Expanded(
          child: fp == null
              ? const Center(child: Text('Select a footprint', style: TextStyle(color: _dim)))
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            fp.name,
                            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: _text),
                          ),
                        ),
                        if (widget.pickFootprintOnly || widget.allowPlaceOnPcb)
                          FilledButton.icon(
                            onPressed: () => Navigator.pop(
                              context,
                              KicadBrowserSelection(
                                refPrefix: 'U',
                                value: _selFpEntry?.name ?? fp.name,
                                footprint: fp,
                              ),
                            ),
                            icon: const Icon(Icons.check, size: 18),
                            label: Text(
                              widget.pickFootprintOnly ? 'Use Footprint' : 'Place on PCB',
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${fp.pads.length} pads · ${fp.hasSmdPads ? 'SMD' : 'Through-hole'} · '
                      '${(fp.halfW * 2).toStringAsFixed(2)} × ${(fp.halfH * 2).toStringAsFixed(2)} mm',
                      style: const TextStyle(color: _dim, fontSize: 13),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 280,
                      child: ClipRect(
                        child: CustomPaint(painter: KicadFootprintPreviewPainter(fp)),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Pads (${fp.pads.length})',
                      style: const TextStyle(fontWeight: FontWeight.w700, color: _text),
                    ),
                    const SizedBox(height: 6),
                    for (final p in fp.pads.take(64))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          'Pad ${p.number.padRight(4)}  ${p.shape.name.padRight(7)}  '
                          '${p.w.toStringAsFixed(2)}×${p.h.toStringAsFixed(2)} mm  '
                          '${p.isThrough ? 'drill ${p.drill.toStringAsFixed(2)} mm' : 'SMD'}',
                          style: const TextStyle(fontFamily: 'monospace', fontSize: 12, color: _dim),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}
