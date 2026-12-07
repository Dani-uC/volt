import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import 'lesson_markup.dart';

/// Colours taken from the lesson-player design that are not in [AppColors].
class LessonColors {
  LessonColors._();

  static const deep = Color(0xFF050D16); // bars, sheets
  static const screen = Color(0xFF07111C);
  static const canvas = Color(0xFF070F18);
  static const panel = Color(0xFF0D1A28);
  static const card = Color(0xFF122337);
  static const raised = Color(0xFF172B41);
  static const line = Color(0xFF2F4A66);
  static const chipLine = Color(0xFF4A637E);
  static const correctBg = Color(0xFF123A36);
  static const wrongBg = Color(0xFF3A1D26);
  static const heart = Color(0xFFFF4D6D);
  static const wrong = Color(0xFFFF6B6B);
  static const streak = Color(0xFFFFA41B);
  static const ai = Color(0xFFA78BFA);
  static const live = Color(0xFF46F0A0);
  static const draftBg = Color(0xFF4A3915);
}

const String kMono = 'monospace';

/// Bold teal call-to-action. [enabled] false renders the grey "CHECK" look.
class LessonButton extends StatelessWidget {
  const LessonButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.color = AppColors.accent,
    this.textColor = const Color(0xFF04201A),
    this.outlined = false,
    this.height = 52,
  });

  final String label;
  final VoidCallback? onPressed;
  final Color color;
  final Color textColor;
  final bool outlined;
  final double height;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final bg = outlined
        ? Colors.transparent
        : enabled
        ? color
        : LessonColors.raised;
    final fg = outlined
        ? color
        : enabled
        ? textColor
        : AppColors.textSecondary;
    return SizedBox(
      width: double.infinity,
      height: height,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onPressed,
          child: Container(
            alignment: Alignment.center,
            decoration: outlined
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: color, width: 2),
                  )
                : null,
            child: Text(
              label,
              style: TextStyle(
                color: fg,
                fontSize: 16,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.5,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum ChoiceState { idle, selected, correct, wrong }

/// Big answer button used by multiple choice and multi-select.
class ChoiceTile extends StatelessWidget {
  const ChoiceTile({
    super.key,
    required this.label,
    required this.state,
    required this.onTap,
    this.checkbox = false,
  });

  final String label;
  final ChoiceState state;
  final VoidCallback? onTap;

  /// Multi-select draws a square tick box at the left.
  final bool checkbox;

  /// Darker blue for the thick bottom edge of a picked tile.
  static const _blueEdge = Color(0xFF3F7FD9);

  /// Correct answers use the same green as the action buttons.
  static const _greenEdge = AppColors.accentStrong;

  @override
  Widget build(BuildContext context) {
    final border = switch (state) {
      ChoiceState.idle => LessonColors.line,
      ChoiceState.selected => _blueEdge,
      ChoiceState.correct => _greenEdge,
      ChoiceState.wrong => LessonColors.wrong,
    };
    // Picked answers are solid blue, correct ones solid green, both with dark text, not a faded
    // tint.
    final bg = switch (state) {
      ChoiceState.idle => LessonColors.card,
      ChoiceState.selected => AppColors.blue,
      ChoiceState.correct => AppColors.accent,
      ChoiceState.wrong => LessonColors.wrongBg,
    };
    final ticked =
        state == ChoiceState.selected || state == ChoiceState.correct;
    return Semantics(
      button: true,
      checked: checkbox ? ticked : null,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        // The thick bottom edge: an outer border-coloured plate that peeks
        // out 2px below the bordered tile (Flutter cannot combine unequal
        // border widths with a border radius).
        child: Container(
          height: 64,
          padding: const EdgeInsets.only(bottom: 2),
          decoration: BoxDecoration(
            color: border,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: border, width: 2),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (checkbox)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: ticked ? AppColors.background : Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                      border: ticked
                          ? null
                          : Border.all(color: LessonColors.chipLine, width: 2),
                    ),
                    child: ticked
                        ? Icon(
                            Icons.check_rounded,
                            size: 22,
                            color: state == ChoiceState.correct
                                ? AppColors.accent
                                : AppColors.blue,
                          )
                        : null,
                  ),
                ),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: checkbox ? 44 : 0),
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: kMono,
                    fontSize: 16,
                    fontWeight: ticked ? FontWeight.w700 : FontWeight.w500,
                    color: ticked
                        ? AppColors.background
                        : AppColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          ),
        ),
      ),
    );
  }
}

/// Rounded dark card with the design's 1.5px border ([bordered] false drops it).
class LessonCard extends StatelessWidget {
  const LessonCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.borderColor = LessonColors.line,
    this.bordered = true,
    this.color = LessonColors.panel,
  });

  final Widget child;
  final EdgeInsets padding;
  final Color borderColor;
  final bool bordered;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(16),
      border: bordered ? Border.all(color: borderColor, width: 1.5) : null,
    ),
    child: child,
  );
}

/// The lesson player's progress bar: slim, glossy and smoothly animated.
/// [hot] swaps the teal for the amber of an on-fire answer streak.
class LessonProgressBar extends StatelessWidget {
  const LessonProgressBar({super.key, required this.fraction, this.hot = false});

  final double fraction;
  final bool hot;

  static const double _h = 10;

  @override
  Widget build(BuildContext context) {
    final base = hot ? LessonColors.streak : AppColors.accent;
    final light = Color.lerp(base, Colors.white, 0.32)!;
    return LayoutBuilder(
      builder: (context, c) {
        return TweenAnimationBuilder<double>(
          tween: Tween<double>(end: fraction.clamp(0.0, 1.0)),
          duration: const Duration(milliseconds: 550),
          curve: Curves.easeOutCubic,
          builder: (context, v, _) {
            // Never narrower than the bar is tall, so the rounded end stays round.
            final w = v <= 0 ? 0.0 : math.max(_h, c.maxWidth * v);
            return Container(
              height: _h,
              width: double.infinity,
              decoration: BoxDecoration(
                color: LessonColors.deep,
                borderRadius: BorderRadius.circular(_h / 2),
              ),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  width: w,
                  height: _h,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(_h / 2),
                    gradient: LinearGradient(colors: [base, light]),
                    boxShadow: [
                      BoxShadow(
                        color: base.withValues(alpha: 0.38),
                        blurRadius: 9,
                      ),
                    ],
                  ),
                  // Soft highlight along the top edge of the fill.
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(5, 2, 5, 0),
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: Container(
                        height: 2.5,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.34),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// Lesson prose. Supports the full styling of [LessonMarkup] (bold, italic,
/// underline, colours, highlight, sub/superscript, headings, lists, tips…);
/// lessons written with only **bold** look exactly as before.
class RichLessonText extends StatelessWidget {
  const RichLessonText(this.text, {super.key, this.fontSize = 17});

  final String text;
  final double fontSize;

  @override
  Widget build(BuildContext context) => LessonMarkup(text, fontSize: fontSize);
}
