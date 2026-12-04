import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import 'lesson_ui.dart' show kMono;

/// Lesson text styling, written as plain text so lessons stay simple to store
/// and older lessons (which only used **bold**) render exactly as before.
///
/// Inline
///   **bold**   *italic*   __underline__   ~~strike~~   ==highlight==
///   `code`     V^2^ (superscript)   R~1~ (subscript)
///   {teal:coloured text}  colours: teal amber red blue purple pink white
///   \* escapes a marker
///
/// Lines
///   # Heading          ## Subheading
///   - bullet           1. numbered
///   > tip / callout    --- divider
const Map<String, Color> kLessonTextColors = {
  'teal': Color(0xFF35D6B0),
  'amber': Color(0xFFFFB547),
  'red': Color(0xFFFF5C6C),
  'blue': Color(0xFF5AA9FF),
  'purple': Color(0xFFB388FF),
  'pink': Color(0xFFFF7EB6),
  'white': Colors.white,
};

final RegExp _colorOpen = RegExp(r'\{([a-z]+):');

/// Parses the inline markers of [text] into spans on top of [base].
List<InlineSpan> parseLessonInline(String text, TextStyle base) {
  final spans = <InlineSpan>[];
  final buf = StringBuffer();
  var bold = false,
      italic = false,
      underline = false,
      strike = false,
      highlight = false;
  final colors = <Color>[];

  TextStyle style() {
    var s = base;
    if (colors.isNotEmpty) s = s.copyWith(color: colors.last);
    if (bold) {
      s = s.copyWith(
        fontWeight: FontWeight.w700,
        color: colors.isEmpty ? Colors.white : null,
      );
    }
    if (italic) s = s.copyWith(fontStyle: FontStyle.italic);
    final deco = <TextDecoration>[
      if (underline) TextDecoration.underline,
      if (strike) TextDecoration.lineThrough,
    ];
    if (deco.isNotEmpty) {
      s = s.copyWith(
        decoration: TextDecoration.combine(deco),
        decorationColor: s.color,
      );
    }
    if (highlight) {
      s = s.copyWith(
        // Solid blue with dark text (not a faded tint).
        backgroundColor: AppColors.blue,
        color: colors.isEmpty ? AppColors.background : null,
      );
    }
    return s;
  }

  void flush() {
    if (buf.isEmpty) return;
    spans.add(TextSpan(text: buf.toString(), style: style()));
    buf.clear();
  }

  bool closes(String m, int from) => text.indexOf(m, from) >= 0;

  var i = 0;
  while (i < text.length) {
    final c = text[i];
    final two = i + 1 < text.length ? text.substring(i, i + 2) : c;

    // Escape: \* \_ \~ \^ \= \` \{ \} \\ print literally.
    if (c == '\\' && i + 1 < text.length) {
      buf.write(text[i + 1]);
      i += 2;
      continue;
    }

    // `code`: taken verbatim, nothing inside is parsed.
    if (c == '`') {
      final end = text.indexOf('`', i + 1);
      if (end > i + 1) {
        flush();
        spans.add(TextSpan(
          text: ' ${text.substring(i + 1, end)} ',
          style: style().copyWith(
            fontFamily: kMono,
            fontSize: (base.fontSize ?? 17) * 0.9,
            color: const Color(0xFFE7ECF2),
            backgroundColor: const Color(0xFF243041),
          ),
        ));
        i = end + 1;
        continue;
      }
    }

    // Two-character toggles.
    bool toggle2(String m, bool on, void Function(bool) set) {
      if (two != m) return false;
      if (!on && !closes(m, i + 2)) return false;
      flush();
      set(!on);
      i += 2;
      return true;
    }

    if (toggle2('**', bold, (v) => bold = v)) continue;
    if (toggle2('__', underline, (v) => underline = v)) continue;
    if (toggle2('~~', strike, (v) => strike = v)) continue;
    if (toggle2('==', highlight, (v) => highlight = v)) continue;

    // ^superscript^ and ~subscript~ (single markers, short content).
    if ((c == '^' || c == '~') && two != '~~') {
      final end = text.indexOf(c, i + 1);
      if (end > i + 1 && end - i <= 24 && !text.substring(i + 1, end).contains('\n')) {
        flush();
        final up = c == '^';
        final small = style().copyWith(fontSize: (base.fontSize ?? 17) * 0.68);
        spans.add(WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: Transform.translate(
            offset: Offset(0, (base.fontSize ?? 17) * (up ? -0.42 : 0.22)),
            child: Text(text.substring(i + 1, end), style: small),
          ),
        ));
        i = end + 1;
        continue;
      }
    }

    // *italic* (a single star, not part of **).
    if (c == '*' && two != '**') {
      if (italic || closes('*', i + 1)) {
        flush();
        italic = !italic;
        i += 1;
        continue;
      }
    }

    // {colour: ... }
    if (c == '{') {
      final m = _colorOpen.matchAsPrefix(text, i);
      final col = m == null ? null : kLessonTextColors[m.group(1)];
      if (m != null && col != null && closes('}', m.end)) {
        flush();
        colors.add(col);
        i = m.end;
        continue;
      }
    }
    if (c == '}' && colors.isNotEmpty) {
      flush();
      colors.removeLast();
      i += 1;
      continue;
    }

    buf.write(c);
    i += 1;
  }
  flush();
  return spans;
}

/// True when [text] uses any line-level markup (headings, lists…).
bool _hasBlocks(String text) => RegExp(
      r'^(#{1,2} |[-•] |\d+[.)] |> ?|---\s*$)',
      multiLine: true,
    ).hasMatch(text);

/// Lesson prose with full styling. Plain lines stay one [Text.rich]; line
/// markup turns into headings, lists, callouts and dividers.
class LessonMarkup extends StatelessWidget {
  const LessonMarkup(this.text, {super.key, this.fontSize = 17});

  final String text;
  final double fontSize;

  TextStyle get _base => TextStyle(
        fontSize: fontSize,
        height: 1.55,
        color: AppColors.textSecondary,
      );

  Widget _rich(String t, TextStyle base) =>
      Text.rich(TextSpan(children: parseLessonInline(t, base)), style: base);

  @override
  Widget build(BuildContext context) {
    final base = _base;
    if (!_hasBlocks(text)) return _rich(text, base);

    final blocks = <Widget>[];
    final para = <String>[];
    final callout = <String>[];

    void endPara() {
      if (para.isEmpty) return;
      blocks.add(_rich(para.join('\n'), base));
      para.clear();
    }

    void endCallout() {
      if (callout.isEmpty) return;
      blocks.add(Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        decoration: BoxDecoration(
          color: AppColors.blue,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.only(top: fontSize * 0.2),
              child: Icon(Icons.lightbulb_outline_rounded,
                  size: fontSize * 1.1, color: AppColors.background),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _rich(
                callout.join('\n'),
                base.copyWith(
                  color: AppColors.background,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ));
      callout.clear();
    }

    Widget listRow(String marker, String body) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: fontSize * 1.6,
              child: Text(marker,
                  style: base.copyWith(
                      color: const Color(0xFF35D6B0),
                      fontWeight: FontWeight.w800)),
            ),
            Expanded(child: _rich(body, base)),
          ],
        );

    final numbered = RegExp(r'^(\d+)[.)] (.*)$');
    for (final raw in text.split('\n')) {
      final line = raw.trimRight();
      if (line.startsWith('>')) {
        endPara();
        callout.add(line.substring(1).trimLeft());
        continue;
      }
      endCallout();
      if (line.startsWith('## ')) {
        endPara();
        blocks.add(_rich(
            line.substring(3),
            base.copyWith(
                fontSize: fontSize * 1.15,
                fontWeight: FontWeight.w700,
                color: Colors.white,
                height: 1.3)));
      } else if (line.startsWith('# ')) {
        endPara();
        blocks.add(_rich(
            line.substring(2),
            base.copyWith(
                fontSize: fontSize * 1.4,
                fontWeight: FontWeight.w800,
                color: Colors.white,
                height: 1.25)));
      } else if (line.startsWith('- ') || line.startsWith('• ')) {
        endPara();
        blocks.add(listRow('•', line.substring(2)));
      } else if (numbered.hasMatch(line)) {
        endPara();
        final m = numbered.firstMatch(line)!;
        blocks.add(listRow('${m.group(1)}.', m.group(2)!));
      } else if (RegExp(r'^---\s*$').hasMatch(line)) {
        endPara();
        blocks.add(const Divider(color: Color(0xFF2A3647), height: 12));
      } else if (line.isEmpty) {
        endPara();
      } else {
        para.add(line);
      }
    }
    endPara();
    endCallout();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < blocks.length; i++) ...[
          if (i > 0) SizedBox(height: fontSize * 0.45),
          blocks[i],
        ],
      ],
    );
  }
}
