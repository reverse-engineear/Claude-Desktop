import 'package:material_ui/material_ui.dart';

/// Warm, paper-like palette inspired by Claude Desktop's light and dark themes.
class AppColors {
  final Brightness brightness;
  final Color bg;
  final Color sidebar;
  final Color surface;
  final Color card;
  final Color cardHover;
  final Color border;
  final Color text;
  final Color muted;
  final Color faint;
  final Color accent;
  final Color accentSoft;
  final Color userBubble;
  final Color codeBg;
  final Color codeHeader;
  final Color success;
  final Color warning;
  final Color danger;
  final Color dangerSoft;
  final Color thinkingBg;

  const AppColors({
    required this.brightness,
    required this.bg,
    required this.sidebar,
    required this.surface,
    required this.card,
    required this.cardHover,
    required this.border,
    required this.text,
    required this.muted,
    required this.faint,
    required this.accent,
    required this.accentSoft,
    required this.userBubble,
    required this.codeBg,
    required this.codeHeader,
    required this.success,
    required this.warning,
    required this.danger,
    required this.dangerSoft,
    required this.thinkingBg,
  });

  bool get isDark => brightness == Brightness.dark;

  static const light = AppColors(
    brightness: Brightness.light,
    bg: Color(0xFFFFFFFF),
    sidebar: Color(0xFFF4F3EE),
    surface: Color(0xFFFFFFFF),
    card: Color(0xFFF7F6F2),
    cardHover: Color(0xFFECEAE3),
    border: Color(0xFFE7E5DD),
    text: Color(0xFF1F1E1D),
    muted: Color(0xFF6E6C66),
    faint: Color(0xFF9B9890),
    accent: Color(0xFFD97757),
    accentSoft: Color(0xFFF8E8E0),
    userBubble: Color(0xFFF1EFE9),
    codeBg: Color(0xFFF5F4EF),
    codeHeader: Color(0xFFECEAE3),
    success: Color(0xFF2E8B57),
    warning: Color(0xFFB7791F),
    danger: Color(0xFFBF3B2B),
    dangerSoft: Color(0xFFFBE7E4),
    thinkingBg: Color(0xFFF6F5F0),
  );

  static const dark = AppColors(
    brightness: Brightness.dark,
    bg: Color(0xFF1F1E1C),
    sidebar: Color(0xFF262522),
    surface: Color(0xFF2B2A27),
    card: Color(0xFF32312D),
    cardHover: Color(0xFF3B3934),
    border: Color(0xFF403E38),
    text: Color(0xFFF2F0E8),
    muted: Color(0xFFB0ACA2),
    faint: Color(0xFF807C73),
    accent: Color(0xFFD97757),
    accentSoft: Color(0xFF46312A),
    userBubble: Color(0xFF35332E),
    codeBg: Color(0xFF191816),
    codeHeader: Color(0xFF242320),
    success: Color(0xFF57B382),
    warning: Color(0xFFD9A441),
    danger: Color(0xFFE0715F),
    dangerSoft: Color(0xFF3F2420),
    thinkingBg: Color(0xFF2A2926),
  );

  static AppColors of(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark ? dark : light;
  }
}

ThemeData buildTheme(AppColors c) {
  final base = ColorScheme.fromSeed(
    seedColor: c.accent,
    brightness: c.brightness,
  );
  final scheme = base.copyWith(
    primary: c.accent,
    onPrimary: Colors.white,
    secondary: c.accent,
    onSecondary: Colors.white,
    surface: c.bg,
    onSurface: c.text,
    surfaceContainerLowest: c.surface,
    surfaceContainerLow: c.sidebar,
    surfaceContainer: c.card,
    surfaceContainerHigh: c.card,
    surfaceContainerHighest: c.cardHover,
    outline: c.border,
    outlineVariant: c.border,
    error: c.danger,
    onError: Colors.white,
  );
  final radius = BorderRadius.circular(12);
  return ThemeData(
    useMaterial3: true,
    brightness: c.brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: c.bg,
    canvasColor: c.bg,
    dividerColor: c.border,
    fontFamily: 'Segoe UI',
    splashFactory: InkSparkle.splashFactory,
    visualDensity: VisualDensity.standard,
    textTheme: TextTheme(
      bodyLarge: TextStyle(color: c.text, fontSize: 15, height: 1.55),
      bodyMedium: TextStyle(color: c.text, fontSize: 14, height: 1.5),
      bodySmall: TextStyle(color: c.muted, fontSize: 12.5, height: 1.4),
      titleLarge: TextStyle(color: c.text, fontSize: 20, fontWeight: FontWeight.w600),
      titleMedium: TextStyle(color: c.text, fontSize: 16, fontWeight: FontWeight.w600),
      titleSmall: TextStyle(color: c.text, fontSize: 14, fontWeight: FontWeight.w600),
      labelLarge: TextStyle(color: c.text, fontSize: 13.5, fontWeight: FontWeight.w500),
      labelMedium: TextStyle(color: c.muted, fontSize: 12.5, fontWeight: FontWeight.w500),
      labelSmall: TextStyle(color: c.muted, fontSize: 11.5, fontWeight: FontWeight.w500),
    ),
    iconTheme: IconThemeData(color: c.muted, size: 20),
    dividerTheme: DividerThemeData(color: c.border, thickness: 1, space: 1),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.surface,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      hintStyle: TextStyle(color: c.faint, fontSize: 14),
      labelStyle: TextStyle(color: c.muted, fontSize: 13.5),
      border: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide(color: c.border)),
      enabledBorder: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide(color: c.border)),
      focusedBorder: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide(color: c.accent, width: 1.5)),
      errorBorder: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide(color: c.danger)),
      focusedErrorBorder: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide(color: c.danger, width: 1.5)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: c.accent,
        foregroundColor: Colors.white,
        disabledBackgroundColor: c.border,
        disabledForegroundColor: c.faint,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: c.text,
        side: BorderSide(color: c.border),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: c.accent,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: c.muted,
        highlightColor: c.cardHover,
        hoverColor: c.cardHover,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.selected) ? Colors.white : c.muted),
      trackColor: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.selected) ? c.accent : c.border),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
    ),
    dropdownMenuTheme: DropdownMenuThemeData(
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.surface,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide(color: c.border)),
        enabledBorder: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide(color: c.border)),
      ),
      menuStyle: MenuStyle(
        backgroundColor: WidgetStateProperty.all(c.surface),
        shape: WidgetStateProperty.all(RoundedRectangleBorder(borderRadius: radius)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      titleTextStyle: TextStyle(color: c.text, fontSize: 18, fontWeight: FontWeight.w600),
      contentTextStyle: TextStyle(color: c.text, fontSize: 14, height: 1.5),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: c.isDark ? const Color(0xFF3C3A36) : const Color(0xFF2B2A27),
      contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13.5),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(color: c.isDark ? const Color(0xFF48453F) : const Color(0xFF2B2A27), borderRadius: BorderRadius.circular(6)),
      textStyle: const TextStyle(color: Colors.white, fontSize: 12),
      waitDuration: const Duration(milliseconds: 500),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: c.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: radius, side: BorderSide(color: c.border)),
      textStyle: TextStyle(color: c.text, fontSize: 13.5),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStateProperty.all(c.faint.withValues(alpha: 0.45)),
      radius: const Radius.circular(8),
      thickness: WidgetStateProperty.all(6),
    ),
    cardTheme: CardThemeData(
      color: c.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: c.border)),
      margin: EdgeInsets.zero,
    ),
    chipTheme: ChipThemeData(
      backgroundColor: c.card,
      selectedColor: c.accentSoft,
      side: BorderSide(color: c.border),
      labelStyle: TextStyle(color: c.text, fontSize: 12.5),
      secondaryLabelStyle: TextStyle(color: c.text, fontSize: 12.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    ),
  );
}

const List<String> kEffortLevels = ['low', 'medium', 'high', 'xhigh', 'max'];

const Map<String, String> kEffortLabels = {
  'low': 'Low',
  'medium': 'Medium',
  'high': 'High',
  'xhigh': 'Extra',
  'max': 'Max',
};
