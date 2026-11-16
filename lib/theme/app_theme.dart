import 'package:material_ui/material_ui.dart';

class AppColors {
  AppColors._();

  // A restrained engineering palette: deep navy surfaces + electric teal.
  static const background = Color(0xFF07111C);
  static const surface = Color(0xFF0D1A28);
  static const surfaceElevated = Color(0xFF122337);
  static const surfaceHighest = Color(0xFF172B41);
  static const border = Color(0xFF20364D);

  static const textPrimary = Color(0xFFF2F7FB);
  static const textSecondary = Color(0xFFA8B8C8);
  static const textMuted = Color(0xFF708397);

  static const accent = Color(0xFF35D6B0);
  static const accentStrong = Color(0xFF18B894);
  static const blue = Color(0xFF66A8FF);
  static const amber = Color(0xFFFFC857);
  static const danger = Color(0xFFFF6B6B);

  static const accentTint = Color(0xFF123A36);
}

class AppTheme {
  AppTheme._();

  static ThemeData _build(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final scheme = ColorScheme(
      brightness: brightness,
      primary: AppColors.accent,
      onPrimary: AppColors.background,
      primaryContainer: AppColors.accentTint,
      onPrimaryContainer: AppColors.textPrimary,
      secondary: AppColors.blue,
      onSecondary: AppColors.background,
      secondaryContainer: const Color(0xFF183252),
      onSecondaryContainer: AppColors.textPrimary,
      tertiary: AppColors.amber,
      onTertiary: AppColors.background,
      tertiaryContainer: const Color(0xFF4A3915),
      onTertiaryContainer: AppColors.textPrimary,
      error: AppColors.danger,
      onError: Colors.white,
      surface: dark ? AppColors.surface : const Color(0xFFF7FAFC),
      onSurface: dark ? AppColors.textPrimary : const Color(0xFF17212B),
      surfaceContainerHighest:
          dark ? AppColors.surfaceHighest : const Color(0xFFE8EEF3),
      onSurfaceVariant:
          dark ? AppColors.textSecondary : const Color(0xFF536474),
      outline: dark ? AppColors.border : const Color(0xFFD0DAE3),
      outlineVariant:
          dark ? const Color(0xFF172A3D) : const Color(0xFFE0E7ED),
      inverseSurface: dark ? const Color(0xFFE8EEF3) : AppColors.surface,
      onInverseSurface: dark ? const Color(0xFF17212B) : Colors.white,
      inversePrimary: AppColors.accentStrong,
      scrim: Colors.black,
      shadow: Colors.black,
    );

    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
    );

    final text = base.textTheme;

    return base.copyWith(
      scaffoldBackgroundColor:
          dark ? AppColors.background : const Color(0xFFF7FAFC),
      textTheme: text.copyWith(
        headlineSmall: const TextStyle(
          fontSize: 25,
          height: 1.15,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.4,
          color: AppColors.textPrimary,
        ),
        titleLarge: const TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.2,
          color: AppColors.textPrimary,
        ),
        titleMedium: const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          color: AppColors.textPrimary,
        ),
        bodyLarge: const TextStyle(
          fontSize: 16,
          height: 1.45,
          color: AppColors.textPrimary,
        ),
        bodyMedium: const TextStyle(
          fontSize: 14,
          height: 1.45,
          color: AppColors.textSecondary,
        ),
        labelLarge: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
        labelSmall: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
          color: AppColors.textMuted,
        ),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.background,
        foregroundColor: AppColors.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: AppColors.textPrimary,
          fontSize: 22,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.3,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 76,
        backgroundColor: dark ? AppColors.surface : Colors.white,
        indicatorColor: AppColors.accentTint,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontSize: 12,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w800
                : FontWeight.w600,
            color: states.contains(WidgetState.selected)
                ? AppColors.textPrimary
                : AppColors.textMuted,
          ),
        ),
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            size: 24,
            color: states.contains(WidgetState.selected)
                ? AppColors.accent
                : AppColors.textMuted,
          ),
        ),
      ),
      cardTheme: CardThemeData(
        color: dark ? AppColors.surface : Colors.white,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: dark ? AppColors.surface : Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.outline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.outline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: AppColors.accent, width: 2),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: dark ? AppColors.border : const Color(0xFFE0E7ED),
        thickness: 1,
      ),
    );
  }

  static ThemeData get dark => _build(Brightness.dark);
  static ThemeData get light => _build(Brightness.light);
}

BoxDecoration panelDecoration({
  Color? color,
  double radius = 20,
  Color? borderColor,
}) {
  return BoxDecoration(
    color: color ?? AppColors.surface,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(
      color: borderColor ?? AppColors.border,
      width: 1,
    ),
  );
}

class VoltButton extends StatefulWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final Color color;
  final Color foreground;

  const VoltButton({
    super.key,
    required this.label,
    this.icon,
    required this.onPressed,
    this.color = AppColors.accent,
    this.foreground = AppColors.background,
  });

  @override
  State<VoltButton> createState() => _VoltButtonState();
}

class _VoltButtonState extends State<VoltButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;

    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
        onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
        onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
        onTap: widget.onPressed,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          transform: Matrix4.translationValues(0, _pressed ? 2 : 0, 0),
          height: 52,
          decoration: BoxDecoration(
            color: enabled ? widget.color : AppColors.textMuted,
            borderRadius: BorderRadius.circular(15),
            boxShadow: enabled
                ? [
                    BoxShadow(
                      color: AppColors.accent.withValues(alpha: 0.18),
                      blurRadius: 14,
                      offset: const Offset(0, 5),
                    ),
                  ]
                : null,
          ),
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.icon != null) ...[
                  Icon(widget.icon, color: widget.foreground, size: 19),
                  const SizedBox(width: 8),
                ],
                Text(
                  widget.label,
                  style: TextStyle(
                    color: widget.foreground,
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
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
