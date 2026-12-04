import 'package:material_ui/material_ui.dart';

import '../lessons/lesson_markup.dart';
import '../lessons/lesson_ui.dart' show LessonColors;
import '../theme/app_theme.dart';
import 'admin_widgets.dart';

/// Text field for lesson prose with a formatting toolbar and a live preview.
///
/// The styling is stored as light markup (see [LessonMarkup]), so it needs
/// no database change and older lessons keep working. Select text and tap a
/// button to style it; with nothing selected the markers are inserted and the
/// cursor is placed between them. Tapping a button again removes the style.
class LessonRichField extends StatefulWidget {
  const LessonRichField({
    super.key,
    required this.initial,
    required this.onChanged,
    this.hint,
    this.minLines = 3,
    this.maxLines = 12,
    this.blocks = true,
  });

  final String initial;
  final ValueChanged<String> onChanged;
  final String? hint;
  final int minLines;
  final int maxLines;

  /// Show headings / lists / tip buttons (off for one-line fields).
  final bool blocks;

  @override
  State<LessonRichField> createState() => _LessonRichFieldState();
}

class _LessonRichFieldState extends State<LessonRichField> {
  late final TextEditingController _c =
      TextEditingController(text: widget.initial);
  final FocusNode _focus = FocusNode();
  bool _preview = false;

  @override
  void dispose() {
    _c.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _commit(String text, TextSelection sel) {
    _c.value = TextEditingValue(text: text, selection: sel);
    widget.onChanged(text);
    setState(() {});
    if (!_preview) _focus.requestFocus();
  }

  TextSelection get _sel {
    final s = _c.selection;
    if (!s.isValid) return TextSelection.collapsed(offset: _c.text.length);
    return s;
  }

  // ---- inline: wrap / unwrap the selection ---------------------------

  void _wrap(String open, String close) {
    final t = _c.text;
    final sel = _sel;
    final start = sel.start, end = sel.end;

    // Already wrapped just outside the selection -> remove.
    if (start >= open.length &&
        end + close.length <= t.length &&
        t.substring(start - open.length, start) == open &&
        t.substring(end, end + close.length) == close) {
      final nt = t.replaceRange(end, end + close.length, '')
          .replaceRange(start - open.length, start, '');
      _commit(
          nt,
          TextSelection(
              baseOffset: start - open.length,
              extentOffset: end - open.length));
      return;
    }
    // Selection itself includes the markers -> remove.
    final inner = t.substring(start, end);
    if (inner.length >= open.length + close.length &&
        inner.startsWith(open) &&
        inner.endsWith(close)) {
      final stripped =
          inner.substring(open.length, inner.length - close.length);
      _commit(
          t.replaceRange(start, end, stripped),
          TextSelection(
              baseOffset: start, extentOffset: start + stripped.length));
      return;
    }
    final nt = t.replaceRange(start, end, '$open$inner$close');
    _commit(
      nt,
      inner.isEmpty
          ? TextSelection.collapsed(offset: start + open.length)
          : TextSelection(
              baseOffset: start + open.length,
              extentOffset: end + open.length),
    );
  }

  // ---- lines: headings, lists, tip ------------------------------------

  static final RegExp _linePrefix = RegExp(r'^(#{1,2} |[-•] |\d+[.)] |> ?)');

  void _linePrefixToggle(String kind) {
    final t = _c.text;
    final sel = _sel;
    final lineStart = t.lastIndexOf('\n', sel.start - 1) + 1;
    var lineEnd = t.indexOf('\n', sel.end);
    if (lineEnd < 0) lineEnd = t.length;
    final lines = t.substring(lineStart, lineEnd).split('\n');

    String prefixFor(int i) => switch (kind) {
          'h1' => '# ',
          'h2' => '## ',
          'bullet' => '- ',
          'number' => '${i + 1}. ',
          _ => '> ',
        };
    bool has(String line, int i) => switch (kind) {
          'h1' => line.startsWith('# '),
          'h2' => line.startsWith('## '),
          'bullet' => line.startsWith('- ') || line.startsWith('• '),
          'number' => RegExp(r'^\d+[.)] ').hasMatch(line),
          _ => line.startsWith('>'),
        };

    final allHave = [
      for (var i = 0; i < lines.length; i++)
        if (lines[i].trim().isNotEmpty) has(lines[i], i),
    ].every((h) => h);

    final out = <String>[];
    var n = 0;
    for (final line in lines) {
      if (line.trim().isEmpty) {
        out.add(line);
        continue;
      }
      final bare = line.replaceFirst(_linePrefix, '');
      out.add(allHave ? bare : '${prefixFor(n)}$bare');
      n++;
    }
    final block = out.join('\n');
    _commit(
      t.replaceRange(lineStart, lineEnd, block),
      TextSelection(baseOffset: lineStart, extentOffset: lineStart + block.length),
    );
  }

  void _divider() {
    final t = _c.text;
    final at = _sel.end;
    final before = at == 0 || t[at - 1] == '\n' ? '' : '\n';
    final insert = '$before---\n';
    _commit(t.replaceRange(at, at, insert),
        TextSelection.collapsed(offset: at + insert.length));
  }

  void _clear() {
    final t = _c.text;
    final sel = _sel;
    if (sel.isCollapsed) return;
    final cleaned = t
        .substring(sel.start, sel.end)
        .replaceAll(RegExp(r'\*\*|__|~~|==|`'), '')
        .replaceAll(RegExp(r'\{[a-z]+:'), '')
        .replaceAll('}', '')
        .replaceAll(RegExp(r'(?<!\\)[*^~]'), '')
        .split('\n')
        .map((l) => l.replaceFirst(_linePrefix, ''))
        .join('\n');
    _commit(
      t.replaceRange(sel.start, sel.end, cleaned),
      TextSelection(baseOffset: sel.start, extentOffset: sel.start + cleaned.length),
    );
  }

  Future<void> _pickColor(BuildContext context, Offset at) async {
    final box = context.findRenderObject() as RenderBox?;
    final origin = box?.localToGlobal(Offset.zero) ?? Offset.zero;
    final name = await showMenu<String>(
      context: context,
      color: AppColors.surfaceElevated,
      position: RelativeRect.fromLTRB(
          origin.dx + at.dx, origin.dy + at.dy, origin.dx + at.dx, 0),
      items: [
        for (final e in kLessonTextColors.entries)
          PopupMenuItem(
            value: e.key,
            child: Row(
              children: [
                Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                      color: e.value, shape: BoxShape.circle),
                ),
                const SizedBox(width: 10),
                Text(e.key[0].toUpperCase() + e.key.substring(1)),
              ],
            ),
          ),
      ],
    );
    if (name != null) _wrap('{$name:', '}');
  }

  void _help() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      builder: (_) => const _MarkupHelp(),
    );
  }

  // ---- UI ---------------------------------------------------------------

  Widget _btn(IconData icon, String tip, VoidCallback onTap) => IconButton(
        tooltip: tip,
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
        padding: EdgeInsets.zero,
        icon: Icon(icon, size: 20, color: AppColors.textSecondary),
        onPressed: _preview ? null : onTap,
      );

  Widget _textBtn(String label, String tip, VoidCallback onTap,
          {TextStyle? style}) =>
      Tooltip(
        message: tip,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: _preview ? null : onTap,
          child: Container(
            constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(
              label,
              style: (style ?? const TextStyle())
                  .copyWith(color: AppColors.textSecondary, fontSize: 15),
            ),
          ),
        ),
      );

  Widget _sep() => Container(
        width: 1,
        height: 22,
        margin: const EdgeInsets.symmetric(horizontal: 4),
        color: AppColors.border,
      );

  @override
  Widget build(BuildContext context) {
    final toolbar = SizedBox(
      height: 42,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          _btn(Icons.format_bold_rounded, 'Bold', () => _wrap('**', '**')),
          _btn(Icons.format_italic_rounded, 'Italic', () => _wrap('*', '*')),
          _btn(Icons.format_underlined_rounded, 'Underline',
              () => _wrap('__', '__')),
          _btn(Icons.strikethrough_s_rounded, 'Strikethrough',
              () => _wrap('~~', '~~')),
          _btn(Icons.border_color_rounded, 'Highlight',
              () => _wrap('==', '==')),
          Builder(
            builder: (ctx) => _btn(Icons.format_color_text_rounded,
                'Text colour', () => _pickColor(ctx, const Offset(0, 40))),
          ),
          _btn(Icons.code_rounded, 'Code / value', () => _wrap('`', '`')),
          _textBtn('x²', 'Superscript (V²)', () => _wrap('^', '^')),
          _textBtn('x₂', 'Subscript (R₁)', () => _wrap('~', '~')),
          if (widget.blocks) ...[
            _sep(),
            _textBtn('H1', 'Heading', () => _linePrefixToggle('h1'),
                style: const TextStyle(fontWeight: FontWeight.w800)),
            _textBtn('H2', 'Subheading', () => _linePrefixToggle('h2'),
                style: const TextStyle(fontWeight: FontWeight.w700)),
            _btn(Icons.format_list_bulleted_rounded, 'Bullet list',
                () => _linePrefixToggle('bullet')),
            _btn(Icons.format_list_numbered_rounded, 'Numbered list',
                () => _linePrefixToggle('number')),
            _btn(Icons.lightbulb_outline_rounded, 'Tip box',
                () => _linePrefixToggle('tip')),
            _btn(Icons.horizontal_rule_rounded, 'Divider', _divider),
          ],
          _sep(),
          _btn(Icons.format_clear_rounded, 'Clear formatting', _clear),
          IconButton(
            tooltip: 'Formatting help',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.help_outline_rounded,
                size: 20, color: AppColors.textMuted),
            onPressed: _help,
          ),
        ],
      ),
    );

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: toolbar),
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: SegmentedButton<bool>(
                  showSelectedIcon: false,
                  style: SegmentedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    textStyle: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                  segments: const [
                    ButtonSegment(value: false, label: Text('Edit')),
                    ButtonSegment(value: true, label: Text('Preview')),
                  ],
                  selected: {_preview},
                  onSelectionChanged: (v) =>
                      setState(() => _preview = v.first),
                ),
              ),
            ],
          ),
          const Divider(height: 1, color: AppColors.border),
          if (_preview)
            Container(
              color: LessonColors.screen,
              constraints: BoxConstraints(minHeight: widget.minLines * 24.0),
              padding: const EdgeInsets.all(14),
              child: _c.text.trim().isEmpty
                  ? const Text('Nothing to preview yet.',
                      style: TextStyle(color: AppColors.textMuted))
                  : _PreviewParagraphs(_c.text),
            )
          else
            TextField(
              controller: _c,
              focusNode: _focus,
              onChanged: (v) {
                widget.onChanged(v);
              },
              minLines: widget.minLines,
              maxLines: widget.maxLines,
              keyboardType: TextInputType.multiline,
              style: const TextStyle(fontSize: 15, height: 1.4),
              decoration: adminDecoration(hint: widget.hint).copyWith(
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
              ),
            ),
        ],
      ),
    );
  }
}

/// Preview exactly as the player shows it: blank line = new paragraph.
class _PreviewParagraphs extends StatelessWidget {
  const _PreviewParagraphs(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final paras = text
        .split(RegExp(r'\n\s*\n'))
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < paras.length; i++) ...[
          if (i > 0) const SizedBox(height: 20),
          LessonMarkup(paras[i]),
        ],
      ],
    );
  }
}

class _MarkupHelp extends StatelessWidget {
  const _MarkupHelp();

  static const _rows = [
    ('**bold**', '**bold**'),
    ('*italic*', '*italic*'),
    ('__underline__', '__underline__'),
    ('~~strike~~', '~~strike~~'),
    ('==highlight==', '==highlight=='),
    ('{amber:colour}', '{amber:colour}'),
    ('`10 kΩ`', '`10 kΩ`'),
    ('P = V^2^ / R', 'P = V^2^ / R'),
    ('R~1~ + R~2~', 'R~1~ + R~2~'),
    ('# Heading', '# Heading'),
    ('## Subheading', '## Subheading'),
    ('- bullet', '- bullet'),
    ('1. step', '1. step'),
    ('> tip', '> Remember: current flows from + to −'),
  ];

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
        children: [
          Text('Text styling', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          const Text(
            'Type these yourself or use the toolbar. Colours: teal, amber, '
            'red, blue, purple, pink, white. Put \\ before a symbol to show it '
            'as-is (e.g. \\*).',
            style: TextStyle(color: AppColors.textMuted, fontSize: 13),
          ),
          const SizedBox(height: 14),
          for (final (code, sample) in _rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 150,
                    child: Text(code,
                        style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 13,
                            color: AppColors.textSecondary)),
                  ),
                  Expanded(child: LessonMarkup(sample, fontSize: 15)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
