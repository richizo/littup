import 'package:material_ui/material_ui.dart';
import 'package:xterm/xterm.dart';

/// One terminal color scheme (Moshi-compatible: 8 colors + bg/fg).
///
/// Colors for named themes are extracted verbatim from
/// https://getmoshi.app/themes (full 573-theme catalog; littup ships
/// a curated subset). `matrix` is littup's own green (#00ff41) echoing
/// the Moshi mark.
class LittupTheme {
  final String slug;
  final String name;
  final Brightness brightness;
  final Color background;
  final Color foreground;
  final Color red;
  final Color green;
  final Color yellow;
  final Color blue;
  final Color magenta;
  final Color cyan;
  final Color accent;
  final Color onAccent;

  const LittupTheme({
    required this.slug,
    required this.name,
    required this.brightness,
    required this.background,
    required this.foreground,
    required this.red,
    required this.green,
    required this.yellow,
    required this.blue,
    required this.magenta,
    required this.cyan,
    required this.accent,
    this.onAccent = const Color(0xFF000000),
  });

  LittupColors get colors => LittupColors(
        bg: background,
        surface: Color.lerp(background, foreground, 0.06)!,
        surfaceHigh: Color.lerp(background, foreground, 0.11)!,
        border: Color.lerp(background, foreground, 0.15)!,
        text: foreground,
        textDim: Color.lerp(background, foreground, 0.58)!,
        accent: accent,
        onAccent: onAccent,
        ok: green,
        warn: yellow,
        info: cyan,
        danger: red,
      );

  TerminalTheme toTerminal() => TerminalTheme(
        cursor: foreground,
        selection: foreground.withValues(alpha: 0.3),
        foreground: foreground,
        background: background,
        black: background,
        red: red,
        green: green,
        yellow: yellow,
        blue: blue,
        magenta: magenta,
        cyan: cyan,
        white: foreground,
        brightBlack: foreground.withValues(alpha: 0.6),
        brightRed: red,
        brightGreen: green,
        brightYellow: yellow,
        brightBlue: blue,
        brightMagenta: magenta,
        brightCyan: cyan,
        brightWhite: foreground,
        searchHitBackground: yellow,
        searchHitBackgroundCurrent: yellow,
        searchHitForeground: background,
      );

  ThemeData toThemeData() {
    final c = colors;
    final inputBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: c.border, width: 1),
    );
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      extensions: [c],
      fontFamily: 'Instrument Sans',
      scaffoldBackgroundColor: c.bg,
      colorScheme: ColorScheme(
        brightness: brightness,
        primary: accent,
        onPrimary: onAccent,
        secondary: accent,
        onSecondary: onAccent,
        error: red,
        onError: onAccent,
        surface: c.bg,
        onSurface: c.text,
        surfaceContainerHighest: c.surfaceHigh,
      ),
      textTheme: const TextTheme(
        headlineMedium: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.66),
        titleLarge: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, letterSpacing: -0.02),
        titleMedium: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, letterSpacing: -0.02),
        bodyMedium: TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
        labelSmall: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w500),
      ).apply(
        bodyColor: c.text,
        displayColor: c.text,
        fontFamily: 'Instrument Sans',
      ),
      cardTheme: const CardThemeData(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.surface,
        border: inputBorder,
        enabledBorder: inputBorder,
        focusedBorder: inputBorder.copyWith(
          borderSide: BorderSide(color: accent, width: 1),
        ),
        labelStyle: TextStyle(fontSize: 12, color: c.textDim),
        floatingLabelStyle: TextStyle(fontSize: 10.5, color: c.accent),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: onAccent,
          minimumSize: const Size.fromHeight(44),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: c.bg,
        foregroundColor: c.text,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.66, color: c.text),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: c.bg,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
      ),
    );
  }
}


class LittupColors extends ThemeExtension<LittupColors> {
  final Color bg;
  final Color surface;
  final Color surfaceHigh;
  final Color border;
  final Color text;
  final Color textDim;
  final Color accent;
  final Color onAccent;
  final Color ok;
  final Color warn;
  final Color info;
  final Color danger;
  const LittupColors({
    required this.bg,
    required this.surface,
    required this.surfaceHigh,
    required this.border,
    required this.text,
    required this.textDim,
    required this.accent,
    required this.onAccent,
    required this.ok,
    required this.warn,
    required this.info,
    required this.danger,
  });
  @override
  LittupColors copyWith() => this;
  @override
  LittupColors lerp(LittupColors? other, double t) => this;
}

extension LittupContext on BuildContext {
  LittupColors get lc => Theme.of(this).extension<LittupColors>()!;
}

/// Curated catalog. Full catalog lives at getmoshi.app/themes; import
/// via deep link is future work — these match Moshi colors exactly.
const littupThemes = <LittupTheme>[
  LittupTheme(
    slug: 'matrix',
    name: 'Moshi Matrix',
    brightness: Brightness.dark,
    background: Color(0xFF0A0A0A),
    foreground: Color(0xFF00FF41),
    red: Color(0xFFFF4444),
    green: Color(0xFF00FF41),
    yellow: Color(0xFFFFD600),
    blue: Color(0xFF00B0FF),
    magenta: Color(0xFFFF00FF),
    cyan: Color(0xFF00E5FF),
    accent: Color(0xFF00FF41),
  ),
  LittupTheme(
    slug: '0x96f',
    name: '0x96f',
    brightness: Brightness.dark,
    background: Color(0xFF262427),
    foreground: Color(0xFFFCFCFA),
    red: Color(0xFFFF666D),
    green: Color(0xFFB3E03A),
    yellow: Color(0xFFFFC739),
    blue: Color(0xFF00CDE8),
    magenta: Color(0xFFA392E8),
    cyan: Color(0xFF9DEAF6),
    accent: Color(0xFFA392E8),
  ),
  LittupTheme(
    slug: 'atom-one-dark',
    name: 'Atom One Dark',
    brightness: Brightness.dark,
    background: Color(0xFF21252B),
    foreground: Color(0xFFABB2BF),
    red: Color(0xFFE06C75),
    green: Color(0xFF98C379),
    yellow: Color(0xFFE5C07B),
    blue: Color(0xFF61AFEF),
    magenta: Color(0xFFC678DD),
    cyan: Color(0xFF56B6C2),
    accent: Color(0xFF61AFEF),
  ),
  LittupTheme(
    slug: 'dracula',
    name: 'Dracula',
    brightness: Brightness.dark,
    background: Color(0xFF282A36),
    foreground: Color(0xFFF8F8F2),
    red: Color(0xFFFF5555),
    green: Color(0xFF50FA7B),
    yellow: Color(0xFFF1FA8C),
    blue: Color(0xFFBD93F9),
    magenta: Color(0xFFFF79C6),
    cyan: Color(0xFF8BE9FD),
    accent: Color(0xFFBD93F9),
  ),
  LittupTheme(
    slug: 'github-dark',
    name: 'GitHub Dark',
    brightness: Brightness.dark,
    background: Color(0xFF101216),
    foreground: Color(0xFF8B949E),
    red: Color(0xFFF78166),
    green: Color(0xFF56D364),
    yellow: Color(0xFFE3B341),
    blue: Color(0xFF6CA4F8),
    magenta: Color(0xFFDB61A2),
    cyan: Color(0xFF2B7489),
    accent: Color(0xFF6CA4F8),
  ),
  LittupTheme(
    slug: 'cool-night',
    name: 'Cool Night',
    brightness: Brightness.dark,
    background: Color(0xFF010C18),
    foreground: Color(0xFFECDEF4),
    red: Color(0xFFFF3A3A),
    green: Color(0xFF52FFD0),
    yellow: Color(0xFFFFF383),
    blue: Color(0xFF1376F9),
    magenta: Color(0xFFC792EA),
    cyan: Color(0xFFFF5ED4),
    accent: Color(0xFF52FFD0),
  ),
  LittupTheme(
    slug: 'ayu',
    name: 'Ayu',
    brightness: Brightness.dark,
    background: Color(0xFF0B0E14),
    foreground: Color(0xFFBFBDB6),
    red: Color(0xFFEA6C73),
    green: Color(0xFF7FD962),
    yellow: Color(0xFFF9AF4F),
    blue: Color(0xFF53BDFA),
    magenta: Color(0xFFCDA1FA),
    cyan: Color(0xFF90E1C6),
    accent: Color(0xFF53BDFA),
  ),
  LittupTheme(
    slug: 'nord',
    name: 'Nord',
    brightness: Brightness.dark,
    background: Color(0xFF2E3440),
    foreground: Color(0xFFD8DEE9),
    red: Color(0xFFBF616A),
    green: Color(0xFFA3BE8C),
    yellow: Color(0xFFEBCB8B),
    blue: Color(0xFF81A1C1),
    magenta: Color(0xFFB48EAD),
    cyan: Color(0xFF88C0D0),
    accent: Color(0xFF88C0D0),
  ),
  LittupTheme(
    slug: '3024-night',
    name: '3024 Night',
    brightness: Brightness.dark,
    background: Color(0xFF090300),
    foreground: Color(0xFFA5A2A2),
    red: Color(0xFFDB2D20),
    green: Color(0xFF01A252),
    yellow: Color(0xFFFDED02),
    blue: Color(0xFF01A0E4),
    magenta: Color(0xFFA16A94),
    cyan: Color(0xFFB5E4F4),
    accent: Color(0xFF01A0E4),
  ),
  LittupTheme(
    slug: 'adwaita-dark',
    name: 'Adwaita Dark',
    brightness: Brightness.dark,
    background: Color(0xFF1C1C1F),
    foreground: Color(0xFFFFFFFF),
    red: Color(0xFFC01C28),
    green: Color(0xFF2EC27E),
    yellow: Color(0xFFF5C211),
    blue: Color(0xFF1E78E4),
    magenta: Color(0xFF9841BB),
    cyan: Color(0xFF0AB9DC),
    accent: Color(0xFF2EC27E),
  ),
  LittupTheme(
    slug: 'molokai',
    name: 'Molokai',
    brightness: Brightness.dark,
    background: Color(0xFF121212),
    foreground: Color(0xFFBBBBBB),
    red: Color(0xFFFA2573),
    green: Color(0xFF98E123),
    yellow: Color(0xFFDFD460),
    blue: Color(0xFF1080D0),
    magenta: Color(0xFF8700FF),
    cyan: Color(0xFF43A8D0),
    accent: Color(0xFFFA2573),
  ),
  LittupTheme(
    slug: 'coffee-theme',
    name: 'Coffee Theme',
    brightness: Brightness.light,
    background: Color(0xFFF5DEB3),
    foreground: Color(0xFF000000),
    red: Color(0xFFC91B00),
    green: Color(0xFF00C200),
    yellow: Color(0xFFADAA00),
    blue: Color(0xFF0225C7),
    magenta: Color(0xFFCA30C7),
    cyan: Color(0xFF00B8BA),
    accent: Color(0xFF0225C7),
  ),
];

LittupTheme themeBySlug(String slug) =>
    littupThemes.firstWhere((t) => t.slug == slug, orElse: () => littupThemes.first);
