import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../voltSim/circuit_model.dart';
import '../voltSim/desktop/workbench.dart'
    show kWbAccent, kWbBg, kWbBorder, kWbDim, kWbGreen, kWbPanel, kWbText;
import '../voltSim/sim_view.dart';
import 'cpu_asm.dart';
import 'cpu_examples.dart';
import 'mcu_examples.dart';
import 'mcu_lang.dart';

// =====================================================================
// session: which MCU is open and what has been typed but not uploaded
// =====================================================================

/// Holds the code being edited for each MCU in the circuit. Typing only
/// changes a draft; [commit] ("Upload") writes the drafts into the parts,
/// which restarts the simulation with the new program.
bool isAsmPart(PlacedComponent? c) => c?.def.engineType == 'dgCpu';

class McuCodeSession extends ChangeNotifier {
  McuCodeSession(this.board);

  final CircuitBoard board;
  String? selectedId;
  final Map<String, String> _drafts = {};

  /// Called when the set of un-uploaded edits changes.
  VoidCallback? onPendingChanged;

  List<PlacedComponent> get mcus => [
    for (final c in board.components.values)
      if (c.def.engineType == 'dgMcu' || c.def.engineType == 'dgCpu') c,
  ];

  PlacedComponent? get selected {
    final all = mcus;
    if (all.isEmpty) return null;
    for (final c in all) {
      if (c.id == selectedId) return c;
    }
    return all.first;
  }

  String boardCode(PlacedComponent c) {
    final v = c.params['code'];
    return v is String ? v : '';
  }

  String codeOf(PlacedComponent c) => _drafts[c.id] ?? boardCode(c);

  bool isPending(PlacedComponent c) {
    final d = _drafts[c.id];
    return d != null && d != boardCode(c);
  }

  bool get hasPending => mcus.any(isPending);

  void select(String id) {
    selectedId = id;
    notifyListeners();
  }

  void edit(PlacedComponent c, String text) {
    if (text == boardCode(c)) {
      _drafts.remove(c.id);
    } else {
      _drafts[c.id] = text;
    }
    notifyListeners();
    onPendingChanged?.call();
  }

  /// Writes every edited sketch into its part. Returns true if anything
  /// changed (and so the simulation is restarting).
  bool commit() {
    var any = false;
    for (final c in mcus) {
      final d = _drafts[c.id];
      if (d != null && d != boardCode(c)) {
        board.setComponentParamValue(c.id, 'code', d);
        any = true;
      }
    }
    _drafts.clear();
    notifyListeners();
    onPendingChanged?.call();
    return any;
  }
}

// =====================================================================
// editor pieces
// =====================================================================

const Color _cComment = Color(0xFF6A9955);
const Color _cString = Color(0xFFCE9178);
const Color _cNumber = Color(0xFFB5CEA8);
const Color _cKeyword = Color(0xFF569CD6);
const Color _cType = Color(0xFF4EC9B0);
const Color _cFunction = Color(0xFFDCDCAA);
const Color _cConstant = Color(0xFF4FC1FF);
const Color _cPreproc = Color(0xFFC586C0);
const Color _cError = Color(0xFFFF6B6B);

const Set<String> _keywords = {
  'if', 'else', 'for', 'while', 'do', 'switch', 'case', 'default', 'break',
  'continue', 'return', 'sizeof', 'true', 'false', 'const', 'static',
  'volatile', 'unsigned', 'signed',
};
const Set<String> _types = {
  'void', 'int', 'long', 'short', 'char', 'byte', 'word', 'bool', 'boolean',
  'float', 'double', 'String', 'uint8_t', 'int8_t', 'uint16_t', 'int16_t',
  'uint32_t', 'int32_t', 'size_t',
};

final RegExp _highlightRe = RegExp(
  r'(//[^\n]*|/\*[\s\S]*?(?:\*/|$))' // 1 comment
  r'''|("(?:\\.|[^"\\\n])*"?|'(?:\\.|[^'\\\n])*'?)''' // 2 string / char
  r'|(#[ \t]*\w+)' // 3 preprocessor
  r'|(\b0[xX][0-9a-fA-F]+\b|\b0[bB][01]+\b|\b\d+\.?\d*(?:[eE][-+]?\d+)?[uUlLfF]*\b)' // 4 number
  r'|([A-Za-z_]\w*)', // 5 identifier
);

final RegExp _asmRe = RegExp(
  r'(;[^\n]*|//[^\n]*)' // 1 comment
  r'|(\b[A-Za-z_]\w*:)' // 2 label
  r'|(\.\w+)' // 3 directive
  r"|(0[xX][0-9a-fA-F]+\b|0[bB][01]+\b|\b\d+\b|'.')" // 4 number / char
  r'|(\b[A-Za-z_]\w*\b)', // 5 word
);

TextSpan _asmSpan(String src, TextStyle? style) {
  final spans = <TextSpan>[];
  var last = 0;
  for (final m in _asmRe.allMatches(src)) {
    if (m.start > last) spans.add(TextSpan(text: src.substring(last, m.start)));
    Color? color;
    if (m.group(1) != null) {
      color = _cComment;
    } else if (m.group(2) != null) {
      color = _cFunction;
    } else if (m.group(3) != null) {
      color = _cPreproc;
    } else if (m.group(4) != null) {
      color = _cNumber;
    } else {
      final w = m.group(5)!.toUpperCase();
      if (kCpuMnemonics.contains(w)) {
        color = _cKeyword;
      } else if (w == 'A' || w == 'B' || w == 'X') {
        color = _cConstant;
      }
    }
    spans.add(TextSpan(text: m.group(0), style: color == null ? null : TextStyle(color: color)));
    last = m.end;
  }
  if (last < src.length) spans.add(TextSpan(text: src.substring(last)));
  return TextSpan(style: style, children: spans);
}

/// A text controller that colours the Arduino-style C++ as you type.
class McuCodeController extends TextEditingController {
  McuCodeController({super.text});

  /// True for VS8 assembly, false for the Arduino-style C++.
  bool asm = false;

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final src = text;
    if (asm) return _asmSpan(src, style);
    final spans = <TextSpan>[];
    var last = 0;
    for (final m in _highlightRe.allMatches(src)) {
      if (m.start > last) spans.add(TextSpan(text: src.substring(last, m.start)));
      Color? color;
      if (m.group(1) != null) {
        color = _cComment;
      } else if (m.group(2) != null) {
        color = _cString;
      } else if (m.group(3) != null) {
        color = _cPreproc;
      } else if (m.group(4) != null) {
        color = _cNumber;
      } else {
        final w = m.group(5)!;
        if (_keywords.contains(w)) {
          color = _cKeyword;
        } else if (_types.contains(w)) {
          color = _cType;
        } else if (kMcuBuiltins.containsKey(w) || w == 'Serial') {
          color = _cFunction;
        } else if (kMcuConstants.containsKey(w)) {
          color = _cConstant;
        }
      }
      spans.add(TextSpan(text: m.group(0), style: color == null ? null : TextStyle(color: color)));
      last = m.end;
    }
    if (last < src.length) spans.add(TextSpan(text: src.substring(last)));
    return TextSpan(style: style, children: spans);
  }
}

/// Keeps the indentation of the previous line, and indents after a `{`.
class _AutoIndent extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    if (newValue.text.length != oldValue.text.length + 1) return newValue;
    final pos = newValue.selection.baseOffset;
    if (pos <= 0 || pos > newValue.text.length || newValue.text[pos - 1] != '\n') {
      return newValue;
    }
    final before = newValue.text.substring(0, pos - 1);
    final lineStart = before.lastIndexOf('\n') + 1;
    final prev = before.substring(lineStart);
    final indent = RegExp(r'^[ \t]*').stringMatch(prev) ?? '';
    final opens = prev.trimRight().endsWith('{');
    final inner = opens ? '$indent  ' : indent;
    final after = newValue.text.substring(pos);
    if (opens && after.startsWith('}')) {
      final text = '$before\n$inner\n$indent$after';
      return TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: before.length + 1 + inner.length),
      );
    }
    final text = '${newValue.text.substring(0, pos)}$inner$after';
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: pos + inner.length),
    );
  }
}

// =====================================================================
// the panel
// =====================================================================

enum _BottomTab { problems, serial }

/// What the Verify / Upload buttons are doing right now.
enum _Busy { none, verifying, uploading }

class McuCodePanel extends StatefulWidget {
  const McuCodePanel({
    super.key,
    required this.session,
    required this.sim,
    required this.onUpload,
    required this.onToggleRun,
    required this.onClose,
  });

  final McuCodeSession session;
  final SimView sim;

  /// Upload (Ctrl+U): the screen commits the drafts and restarts the sketch.
  final VoidCallback onUpload;

  /// Run / pause (Ctrl+Enter), same as everywhere else in the workbench.
  final VoidCallback onToggleRun;
  final VoidCallback onClose;

  @override
  State<McuCodePanel> createState() => _McuCodePanelState();
}

class _McuCodePanelState extends State<McuCodePanel> {
  static const double _fontSize = 13;
  static const double _lineHeight = 1.5;
  static const List<String> _fontFallback = [
    'Consolas', 'Menlo', 'DejaVu Sans Mono', 'Liberation Mono', 'Courier New',
  ];
  static const TextStyle _codeStyle = TextStyle(
    fontFamily: 'monospace',
    fontFamilyFallback: _fontFallback,
    fontSize: _fontSize,
    height: _lineHeight,
    color: kWbText,
  );

  final McuCodeController _ctl = McuCodeController();
  final FocusNode _focus = FocusNode();
  final ScrollController _vScroll = ScrollController();
  final ScrollController _hScroll = ScrollController();
  final TextEditingController _serialInput = TextEditingController();
  final ScrollController _serialScroll = ScrollController();

  String? _boundId;
  bool _syncing = false;
  Timer? _checkTimer;
  List<McuDiagnostic> _diags = const [];
  _BottomTab _tab = _BottomTab.problems;
  double _bottomH = 190;
  double _charW = 7.8;

  @override
  void initState() {
    super.initState();
    _measure();
    _ctl.addListener(_onText);
    widget.session.addListener(_onSession);
    widget.sim.mcuConsole?.addListener(_onConsole);
    _bind();
  }

  @override
  void didUpdateWidget(McuCodePanel old) {
    super.didUpdateWidget(old);
    if (old.session != widget.session) {
      old.session.removeListener(_onSession);
      widget.session.addListener(_onSession);
      _boundId = null;
      _bind();
    }
    if (old.sim != widget.sim) {
      old.sim.mcuConsole?.removeListener(_onConsole);
      widget.sim.mcuConsole?.addListener(_onConsole);
    }
  }

  @override
  void dispose() {
    _noteTimer?.cancel();
    _checkTimer?.cancel();
    widget.session.removeListener(_onSession);
    widget.sim.mcuConsole?.removeListener(_onConsole);
    _ctl.dispose();
    _focus.dispose();
    _vScroll.dispose();
    _hScroll.dispose();
    _serialInput.dispose();
    _serialScroll.dispose();
    super.dispose();
  }

  void _measure() {
    final tp = TextPainter(
      text: const TextSpan(text: 'MMMMMMMMMM', style: _codeStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    if (tp.width > 10) _charW = tp.width / 10;
  }

  // ---- text <-> session -----------------------------------------------------

  void _bind() {
    final sel = widget.session.selected;
    _boundId = sel?.id;
    _ctl.asm = isAsmPart(sel);
    _setText(sel == null ? '' : widget.session.codeOf(sel));
    _runCheck();
  }

  void _setText(String text) {
    if (_ctl.text == text) return;
    _syncing = true;
    final offset = math.min(_ctl.selection.baseOffset < 0 ? 0 : _ctl.selection.baseOffset, text.length);
    _ctl.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: offset));
    _syncing = false;
  }

  void _onText() {
    if (!_syncing) {
      final sel = widget.session.selected;
      if (sel != null && _ctl.text != widget.session.codeOf(sel)) {
        widget.session.edit(sel, _ctl.text);
        _scheduleCheck();
      }
    }
    if (mounted) setState(() {});
  }

  void _onSession() {
    final sel = widget.session.selected;
    if (sel?.id != _boundId) {
      _bind();
    } else if (sel != null) {
      final want = widget.session.codeOf(sel);
      if (_ctl.text != want) {
        _setText(want);
        _runCheck();
      }
    }
    if (mounted) setState(() {});
  }

  void _onConsole() {
    if (!mounted) return;
    setState(() {});
    // Keep the serial monitor scrolled to the newest line.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_serialScroll.hasClients) {
        _serialScroll.jumpTo(_serialScroll.position.maxScrollExtent);
      }
    });
  }

  void _scheduleCheck() {
    _checkTimer?.cancel();
    _checkTimer = Timer(const Duration(milliseconds: 250), () {
      if (mounted) _runCheck();
    });
  }

  void _runCheck() {
    final List<McuDiagnostic> diags;
    if (_ctl.asm) {
      diags = assembleCpu(_ctl.text).diagnostics;
    } else {
      diags = compileSketch(_ctl.text).diagnostics;
    }
    setState(() => _diags = diags);
  }

  _Busy _busy = _Busy.none;
  String? _note;
  Timer? _noteTimer;

  // Checking a sketch takes a few milliseconds, which is too short to see.
  // The busy state is held for a minimum time so the person can tell that
  // something happened and what the result was.
  static const Duration _minVerifyTime = Duration(milliseconds: 450);
  static const Duration _minUploadTime = Duration(milliseconds: 750);

  void _flash(String text) {
    _noteTimer?.cancel();
    setState(() => _note = text);
    _noteTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _note = null);
    });
  }

  String _errorCountText() {
    final n = _diags.where((d) => d.isError).length;
    return n == 1 ? '1 error' : '$n errors';
  }

  Future<void> _verify() async {
    if (_busy != _Busy.none) return;
    setState(() {
      _busy = _Busy.verifying;
      _note = null;
      _tab = _BottomTab.problems;
    });
    final started = DateTime.now();
    await Future<void>.delayed(const Duration(milliseconds: 40)); // paint first
    if (!mounted) return;
    _runCheck();
    final left = _minVerifyTime - DateTime.now().difference(started);
    if (left > Duration.zero) await Future<void>.delayed(left);
    if (!mounted) return;
    setState(() => _busy = _Busy.none);
    final hasErrors = _diags.any((d) => d.isError);
    _flash(hasErrors ? 'Verify failed: ${_errorCountText()}' : 'Verified: no errors');
  }

  Future<void> _upload() async {
    if (_busy != _Busy.none) return;
    setState(() {
      _busy = _Busy.uploading;
      _note = null;
    });
    final started = DateTime.now();
    await Future<void>.delayed(const Duration(milliseconds: 40)); // paint first
    if (!mounted) return;
    _runCheck();
    final blocked = _diags.any((d) => d.isError);
    if (blocked) {
      setState(() => _tab = _BottomTab.problems);
    } else {
      widget.onUpload();
    }
    final left = _minUploadTime - DateTime.now().difference(started);
    if (left > Duration.zero) await Future<void>.delayed(left);
    if (!mounted) return;
    setState(() => _busy = _Busy.none);
    _flash(blocked ? 'Upload blocked: ${_errorCountText()}' : 'Uploaded');
  }

  // ---- actions ----------------------------------------------------------------

  void _insertAtSelection(String s) {
    final v = _ctl.value;
    final sel = v.selection;
    if (!sel.isValid) return;
    final text = v.text.replaceRange(sel.start, sel.end, s);
    _ctl.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: sel.start + s.length),
    );
  }

  void _toggleComment() {
    final v = _ctl.value;
    final sel = v.selection;
    if (!sel.isValid) return;
    final text = v.text;
    final start = text.lastIndexOf('\n', math.max(0, sel.start - 1)) + 1;
    var endSearch = sel.end;
    if (endSearch > sel.start && endSearch <= text.length && text[endSearch - 1] == '\n') {
      endSearch--;
    }
    var end = text.indexOf('\n', endSearch);
    if (end < 0) end = text.length;
    final lines = text.substring(start, end).split('\n');
    final mark = _ctl.asm ? ';' : '//';
    final allCommented = lines.every((l) => l.trim().isEmpty || l.trimLeft().startsWith(mark));
    final out = <String>[];
    for (final l in lines) {
      if (l.trim().isEmpty) {
        out.add(l);
      } else if (allCommented) {
        out.add(l.replaceFirst(RegExp('${RegExp.escape(mark)}[ ]?'), ''));
      } else {
        final indent = RegExp(r'^[ \t]*').stringMatch(l) ?? '';
        out.add('$indent$mark ${l.substring(indent.length)}');
      }
    }
    final replaced = out.join('\n');
    _ctl.value = TextEditingValue(
      text: text.replaceRange(start, end, replaced),
      selection: TextSelection(baseOffset: start, extentOffset: start + replaced.length),
    );
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final ctrl = HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    final key = e.logicalKey;
    if (key == LogicalKeyboardKey.tab && !ctrl) {
      _insertAtSelection('  ');
      return KeyEventResult.handled;
    }
    if (ctrl && key == LogicalKeyboardKey.slash) {
      _toggleComment();
      return KeyEventResult.handled;
    }
    if (ctrl && key == LogicalKeyboardKey.keyU) {
      if (e is KeyDownEvent) _upload();
      return KeyEventResult.handled;
    }
    if (ctrl &&
        (key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter)) {
      // Run / pause. Handled here so Ctrl+Enter never inserts a new line.
      if (e is KeyDownEvent) widget.onToggleRun();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _jumpToLine(int line) {
    final text = _ctl.text;
    var offset = 0;
    for (var i = 1; i < line; i++) {
      final nl = text.indexOf('\n', offset);
      if (nl < 0) break;
      offset = nl + 1;
    }
    _ctl.selection = TextSelection.collapsed(offset: offset);
    _focus.requestFocus();
    final y = math.max(0.0, (line - 3) * _fontSize * _lineHeight);
    if (_vScroll.hasClients) {
      _vScroll.jumpTo(math.min(y, _vScroll.position.maxScrollExtent));
    }
  }

  List<McuExample> get _examples => _ctl.asm ? kCpuExamples : kMcuExamples;

  Future<void> _loadExample(McuExample ex) async {
    final sel = widget.session.selected;
    if (sel == null) return;
    final current = _ctl.text.trim();
    final isKnown = current.isEmpty || _examples.any((e) => e.code.trim() == current);
    if (!isKnown) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('Replace the code of ${sel.label}?'),
          content: Text('"${ex.name}" will replace what is in the editor now.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep mine')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Replace')),
          ],
        ),
      );
      if (ok != true) return;
    }
    widget.session.edit(sel, ex.code);
    _setText(ex.code);
    _runCheck();
  }

  // ---- build ------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final sel = session.selected;
    return Material(
      color: kWbBg,
      child: Focus(
        onKeyEvent: _onKey,
        child: Column(
          children: [
            _header(sel),
            SizedBox(
              height: 2,
              child: _busy == _Busy.none
                  ? const ColoredBox(color: kWbBorder)
                  : const LinearProgressIndicator(
                      minHeight: 2,
                      color: kWbAccent,
                      backgroundColor: kWbBorder,
                    ),
            ),
            if (sel == null)
              const Expanded(child: _EmptyState())
            else ...[
              Expanded(child: _editor()),
              _statusLine(),
              _splitter(),
              SizedBox(height: _bottomH, child: _bottom(sel)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _header(PlacedComponent? sel) {
    final session = widget.session;
    final mcus = session.mcus;
    final pending = sel != null && session.isPending(sel);
    final hasErrors = _diags.any((d) => d.isError);
    return LayoutBuilder(builder: (context, box) {
    // The panel can be dragged down to ~360 px: drop labels before the row
    // would overflow.
    final compact = box.maxWidth < 600;
    final tight = box.maxWidth < 440;
    return Container(
      height: 38,
      color: kWbPanel,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          const Icon(Icons.code, size: 17, color: kWbAccent),
          const SizedBox(width: 6),
          if (mcus.length > 1)
            DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: sel?.id,
                isDense: true,
                dropdownColor: kWbPanel,
                style: const TextStyle(color: kWbText, fontSize: 12.5, fontWeight: FontWeight.w700),
                items: [
                  for (final c in mcus) DropdownMenuItem(value: c.id, child: Text(c.label)),
                ],
                onChanged: (id) {
                  if (id != null) session.select(id);
                },
              ),
            )
          else
            Text(
              sel?.label ?? 'Code',
              style: const TextStyle(color: kWbText, fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          if (!compact) ...[
            const SizedBox(width: 6),
            Text(
              _ctl.asm ? 'program.asm' : 'sketch.ino',
              style: const TextStyle(color: kWbDim, fontSize: 12),
            ),
          ],
          if (pending)
            const Padding(
              padding: EdgeInsets.only(left: 6),
              child: Tooltip(
                message: 'Edited since the last upload',
                child: Icon(Icons.circle, size: 8, color: kWbAccent),
              ),
            ),
          const Spacer(),
          if (sel != null) ...[
            _HeaderButton(
              icon: Icons.check_rounded,
              label: _busy == _Busy.verifying ? 'Verifying…' : 'Verify',
              tooltip: 'Check the code for errors',
              busy: _busy == _Busy.verifying,
              compact: compact,
              onTap: _busy == _Busy.none ? _verify : null,
            ),
            const SizedBox(width: 4),
            _HeaderButton(
              icon: Icons.upload_rounded,
              label: _busy == _Busy.uploading ? 'Uploading…' : 'Upload',
              tooltip: hasErrors
                  ? 'Fix the errors first (Ctrl+U)'
                  : 'Put this code on the MCU and restart it (Ctrl+U)',
              accent: true,
              busy: _busy == _Busy.uploading,
              compact: compact,
              onTap: _busy == _Busy.none ? _upload : null,
            ),
            const SizedBox(width: 4),
            PopupMenuButton<McuExample>(
              tooltip: 'Examples',
              color: kWbPanel,
              onSelected: _loadExample,
              itemBuilder: (c) => [
                for (final ex in _examples)
                  PopupMenuItem(
                    value: ex,
                    height: 40,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(ex.name, style: const TextStyle(color: kWbText, fontSize: 13, fontWeight: FontWeight.w600)),
                        Text(ex.description, style: const TextStyle(color: kWbDim, fontSize: 11)),
                      ],
                    ),
                  ),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.lightbulb_outline, size: 16, color: kWbDim),
                    if (!tight) ...[
                      const SizedBox(width: 4),
                      const Text('Examples', style: TextStyle(color: kWbDim, fontSize: 12)),
                    ],
                  ],
                ),
              ),
            ),
          ],
          IconButton(
            tooltip: 'Close the code editor',
            visualDensity: VisualDensity.compact,
            iconSize: 17,
            color: kWbDim,
            icon: const Icon(Icons.close),
            onPressed: widget.onClose,
          ),
        ],
      ),
    );
    });
  }

  Widget _editor() {
    final text = _ctl.text;
    final lineCount = '\n'.allMatches(text).length + 1;
    var longest = 0;
    for (final l in text.split('\n')) {
      if (l.length > longest) longest = l.length;
    }
    final errorLines = {
      for (final d in _diags)
        if (d.isError) d.line,
    };
    final digits = math.max(2, '$lineCount'.length);
    final gutterW = digits * _charW + 22;
    final lineH = _fontSize * _lineHeight;

    return LayoutBuilder(
      builder: (context, box) {
        final minLines = math.max(1, (box.maxHeight / lineH).ceil());
        final width = math.max(box.maxWidth - gutterW, (longest + 6) * _charW);
        return Scrollbar(
          controller: _vScroll,
          child: SingleChildScrollView(
            controller: _vScroll,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: gutterW,
                  color: kWbPanel,
                  padding: const EdgeInsets.only(right: 10),
                  constraints: BoxConstraints(minHeight: box.maxHeight),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (var i = 1; i <= lineCount; i++)
                        SizedBox(
                          height: lineH,
                          child: Text(
                            '$i',
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontFamilyFallback: _fontFallback,
                              fontSize: _fontSize,
                              height: _lineHeight,
                              color: errorLines.contains(i) ? _cError : kWbDim,
                              fontWeight: errorLines.contains(i) ? FontWeight.w700 : FontWeight.w400,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    controller: _hScroll,
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: width,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: TextField(
                          controller: _ctl,
                          focusNode: _focus,
                          style: _codeStyle,
                          cursorColor: kWbAccent,
                          maxLines: null,
                          minLines: minLines,
                          keyboardType: TextInputType.multiline,
                          inputFormatters: [_AutoIndent()],
                          autocorrect: false,
                          enableSuggestions: false,
                          smartDashesType: SmartDashesType.disabled,
                          smartQuotesType: SmartQuotesType.disabled,
                          scrollPadding: const EdgeInsets.all(48),
                          decoration: const InputDecoration.collapsed(hintText: null),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _statusLine() {
    final sel = _ctl.selection;
    var line = 1, col = 1;
    if (sel.isValid && sel.baseOffset >= 0 && sel.baseOffset <= _ctl.text.length) {
      final before = _ctl.text.substring(0, sel.baseOffset);
      line = '\n'.allMatches(before).length + 1;
      col = before.length - (before.lastIndexOf('\n') + 1) + 1;
    }
    return Container(
      height: 22,
      color: kWbPanel,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          Flexible(
            child: Text(
              switch (_busy) {
                _Busy.verifying => 'Verifying…',
                _Busy.uploading => 'Uploading…',
                _Busy.none => _note ?? (_ctl.asm ? 'VS8 assembly' : 'C++ (Arduino subset)'),
              },
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: _busy != _Busy.none || _note != null ? kWbAccent : kWbDim,
                fontSize: 11,
                fontWeight: _busy != _Busy.none || _note != null
                    ? FontWeight.w700
                    : FontWeight.w400,
              ),
            ),
          ),
          const Spacer(),
          Text('Ln $line, Col $col', style: const TextStyle(color: kWbDim, fontSize: 11)),
        ],
      ),
    );
  }

  Widget _splitter() => MouseRegion(
    cursor: SystemMouseCursors.resizeRow,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragUpdate: (d) => setState(() {
        _bottomH = (_bottomH - d.delta.dy).clamp(90.0, 520.0).toDouble();
      }),
      child: Container(height: 5, color: kWbBorder),
    ),
  );

  // ---- bottom: problems and serial monitor -------------------------------------------

  Widget _bottom(PlacedComponent sel) {
    final console = widget.sim.mcuConsole;
    final runtimeError = console?.errorOf(sel.label);
    final problemCount = _diags.where((d) => d.isError).length + (runtimeError == null ? 0 : 1);
    return Container(
      color: kWbBg,
      child: Column(
        children: [
          Container(
            height: 30,
            color: kWbPanel,
            child: Row(
              children: [
                _TabLabel(
                  text: problemCount == 0 ? 'PROBLEMS' : 'PROBLEMS  $problemCount',
                  active: _tab == _BottomTab.problems,
                  alert: problemCount > 0,
                  onTap: () => setState(() => _tab = _BottomTab.problems),
                ),
                _TabLabel(
                  text: 'SERIAL MONITOR',
                  active: _tab == _BottomTab.serial,
                  onTap: () => setState(() => _tab = _BottomTab.serial),
                ),
                const Spacer(),
                if (_tab == _BottomTab.serial)
                  IconButton(
                    tooltip: 'Clear',
                    visualDensity: VisualDensity.compact,
                    iconSize: 16,
                    color: kWbDim,
                    icon: const Icon(Icons.delete_sweep_outlined),
                    onPressed: () => console?.clearLabel(sel.label),
                  ),
              ],
            ),
          ),
          const Divider(height: 1, thickness: 1, color: kWbBorder),
          Expanded(
            child: _tab == _BottomTab.problems ? _problems(runtimeError) : _serial(sel),
          ),
        ],
      ),
    );
  }

  Widget _problems(String? runtimeError) {
    final rows = <Widget>[];
    if (runtimeError != null) {
      rows.add(_ProblemRow(
        icon: Icons.error_outline,
        color: _cError,
        text: runtimeError,
        onTap: null,
      ));
    }
    for (final d in _diags) {
      rows.add(_ProblemRow(
        icon: d.isError ? Icons.error_outline : Icons.warning_amber_rounded,
        color: d.isError ? _cError : const Color(0xFFFFB454),
        text: 'Line ${d.line}: ${d.message}',
        onTap: () => _jumpToLine(d.line),
      ));
    }
    if (rows.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(Icons.check_circle_outline, size: 16, color: kWbGreen),
            SizedBox(width: 8),
            Text('No problems found.', style: TextStyle(color: kWbDim, fontSize: 12.5)),
          ],
        ),
      );
    }
    return ListView(padding: EdgeInsets.zero, children: rows);
  }

  Widget _serial(PlacedComponent sel) {
    final console = widget.sim.mcuConsole;
    final text = console?.textOf(sel.label) ?? '';
    return Column(
      children: [
        Expanded(
          child: Scrollbar(
            controller: _serialScroll,
            child: SingleChildScrollView(
              controller: _serialScroll,
              padding: const EdgeInsets.all(10),
              child: SizedBox(
                width: double.infinity,
                child: SelectableText(
                  text.isEmpty
                      ? 'Run the simulation. Serial.print() output from ${sel.label} shows up here.'
                      : text,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontFamilyFallback: _fontFallback,
                    fontSize: 12.5,
                    height: 1.4,
                    color: text.isEmpty ? kWbDim : kWbText,
                  ),
                ),
              ),
            ),
          ),
        ),
        const Divider(height: 1, thickness: 1, color: kWbBorder),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 32,
                  child: TextField(
                    controller: _serialInput,
                    style: const TextStyle(color: kWbText, fontSize: 12.5),
                    cursorColor: kWbAccent,
                    decoration: const InputDecoration(
                      isDense: true,
                      hintText: 'Type a message for the MCU and press Enter',
                      hintStyle: TextStyle(color: kWbDim, fontSize: 12),
                      border: OutlineInputBorder(borderSide: BorderSide(color: kWbBorder)),
                      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: kWbBorder)),
                      focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: kWbAccent)),
                      contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    ),
                    onSubmitted: (v) => _sendSerial(sel, v),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              TextButton(
                onPressed: () => _sendSerial(sel, _serialInput.text),
                child: const Text('Send'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _sendSerial(PlacedComponent sel, String text) {
    if (text.isEmpty) return;
    widget.sim.sendSerial(sel.label, '$text\n');
    _serialInput.clear();
  }
}

// =====================================================================
// small widgets
// =====================================================================

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Padding(
        padding: EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.memory, size: 40, color: kWbDim),
            SizedBox(height: 12),
            Text(
              'No microcontroller in this circuit',
              style: TextStyle(color: kWbText, fontSize: 14, fontWeight: FontWeight.w700),
            ),
            SizedBox(height: 6),
            Text(
              'Open Parts, find "Mixed: Microcontrollers", and drop an '
              'Arduino-style MCU on the canvas. Its code shows up here.',
              textAlign: TextAlign.center,
              style: TextStyle(color: kWbDim, fontSize: 12.5, height: 1.4),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeaderButton extends StatelessWidget {
  const _HeaderButton({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onTap,
    this.accent = false,
    this.busy = false,
    this.compact = false,
  });

  final IconData icon;
  final String label;
  final String tooltip;

  /// Null while another action is running: the button is shown disabled.
  final VoidCallback? onTap;
  final bool accent;

  /// Shows a small spinner in place of the icon.
  final bool busy;

  /// Icon only (the tooltip still carries the name); used in narrow panels.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: onTap,
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: compact ? 7 : 9, vertical: 5),
          decoration: BoxDecoration(
            color: accent ? kWbAccent : Colors.transparent,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: accent ? kWbAccent : kWbBorder),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy)
                SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: accent ? kWbBg : kWbAccent,
                  ),
                )
              else
                Icon(icon, size: 15, color: accent ? kWbBg : kWbText),
              if (!compact) ...[
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    color: accent ? kWbBg : kWbText,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _TabLabel extends StatelessWidget {
  const _TabLabel({
    required this.text,
    required this.active,
    required this.onTap,
    this.alert = false,
  });

  final String text;
  final bool active;
  final bool alert;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: active ? kWbAccent : Colors.transparent, width: 2),
          ),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.4,
            color: alert ? _cError : (active ? kWbText : kWbDim),
          ),
        ),
      ),
    );
  }
}

class _ProblemRow extends StatelessWidget {
  const _ProblemRow({
    required this.icon,
    required this.color,
    required this.text,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String text;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 15, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                style: const TextStyle(color: kWbText, fontSize: 12.5, height: 1.35),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
