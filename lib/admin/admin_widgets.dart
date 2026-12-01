import 'package:material_ui/material_ui.dart';

import '../lessons/lesson_ui.dart';
import '../theme/app_theme.dart';

/// Small caption above a field.
class AdminLabel extends StatelessWidget {
  const AdminLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6, top: 14),
    child: Text(
      text,
      style: const TextStyle(
        color: AppColors.textSecondary,
        fontSize: 12,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

InputDecoration adminDecoration({String? hint}) => InputDecoration(
  hintText: hint,
  filled: true,
  fillColor: LessonColors.panel,
  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
  border: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: const BorderSide(color: LessonColors.line, width: 1.5),
  ),
  enabledBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: const BorderSide(color: LessonColors.line, width: 1.5),
  ),
  focusedBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: const BorderSide(color: AppColors.accent, width: 1.5),
  ),
);

/// A text field that owns its controller, so a parent that rebuilds does not
/// reset the cursor. [onChanged] fires on every edit.
class AdminField extends StatefulWidget {
  const AdminField({
    super.key,
    required this.initial,
    required this.onChanged,
    this.hint,
    this.maxLines = 1,
    this.minLines,
    this.mono = false,
    this.number = false,
  });

  final String initial;
  final ValueChanged<String> onChanged;
  final String? hint;
  final int maxLines;
  final int? minLines;
  final bool mono;
  final bool number;

  @override
  State<AdminField> createState() => _AdminFieldState();
}

class _AdminFieldState extends State<AdminField> {
  late final TextEditingController _c = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _c,
    onChanged: widget.onChanged,
    maxLines: widget.maxLines,
    minLines: widget.minLines,
    keyboardType: widget.number
        ? const TextInputType.numberWithOptions(decimal: true, signed: true)
        : (widget.maxLines > 1 ? TextInputType.multiline : TextInputType.text),
    style: TextStyle(
      fontSize: 15,
      fontFamily: widget.mono ? kMono : null,
    ),
    decoration: adminDecoration(hint: widget.hint),
  );
}

/// Dashed "+ ADD …" button.
class AdminAddButton extends StatelessWidget {
  const AdminAddButton({super.key, required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(14),
    onTap: onTap,
    child: Container(
      height: 50,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.accent.withValues(alpha: 0.6), width: 1.5),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: AppColors.accent,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.5,
        ),
      ),
    ),
  );
}

/// Small rounded tag, e.g. the step type on a row.
class AdminTag extends StatelessWidget {
  const AdminTag(this.text, {super.key, this.color = AppColors.textSecondary});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: LessonColors.raised,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      text,
      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color),
    ),
  );
}

/// Bottom bar with up to three action buttons.
class AdminBottomBar extends StatelessWidget {
  const AdminBottomBar({super.key, required this.children, this.note});
  final List<Widget> children;
  final String? note;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
    decoration: const BoxDecoration(
      color: LessonColors.deep,
      border: Border(top: BorderSide(color: AppColors.border)),
    ),
    child: SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (note != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                note!,
                style: const TextStyle(color: LessonColors.wrong, fontSize: 12),
              ),
            ),
          Row(
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) const SizedBox(width: 10),
                Expanded(child: children[i]),
              ],
            ],
          ),
        ],
      ),
    ),
  );
}
