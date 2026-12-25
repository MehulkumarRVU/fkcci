import 'package:material_ui/material_ui.dart';

/// Palette from the app's inspiration sheets: near-black ink, deep teal, steel blue, ice.
abstract final class PC {
  // Exact swatches from the two palette sheets in "app ui inspo".
  // Helvetica Neue sheet: #101820 #354B60 #7394AC #B8D0DE #F0F5F7.
  // Poppins sheet: #1A435A #4987A4 #D3EBF9 #FFFFFF.
  static const ink = Color(0xFF101820);
  static const slate = Color(0xFF354B60);
  static const teal = Color(0xFF1A435A);
  static const steel = Color(0xFF4987A4);
  static const mist = Color(0xFF7394AC); // secondary text: 5.4:1 on ink
  static const haze = Color(0xFFB8D0DE);
  static const ice = Color(0xFFD3EBF9);
  static const frost = Color(0xFFF0F5F7);

  /// Solid surface for dialogs and sheets (ink lifted toward slate).
  static const night = Color(0xFF17222D);

  /// Glass: slate at a quarter, over the ambient gradient.
  static const panel = Color(0x40354B60);
  static const raised = slate;
  static const hairline = Color(0x29F0F5F7);

  /// Named overlay tints (ink and frost at fixed strengths), so panels don't drift.
  static const scrim = Color(0xB8101820); // ink 72%: panels over live camera/video
  static const scrimStrong = Color(0xC7101820); // ink 78%: the live cue
  static const scrimSoft = Color(0x40101820); // ink 25%: over a photo thumbnail
  static const glassFill = Color(0x73101820); // ink 45%: frosted pills
  static const glassStroke = Color(0x29F0F5F7); // frost 16%: panel hairline over media
  static const glassStrokeStrong = Color(0x38F0F5F7); // frost 22%: pill hairline
  static const ring = Color(0x59F0F5F7); // frost 35%: icon rings
  static const bar = Color(0xEB101820); // ink 92%: app bar once content scrolls under it

  /// Drop shadow under floating chrome.
  static const shadow = Color(0x73000000);

  static const good = Color(0xFF5ED3A8);
  static const warn = Color(0xFFF2C063);
  static const bad = Color(0xFFF07A66);
}

/// The sheets' light: a pale blue-white glow at the top left, falling through
/// mist and slate into ink, with a teal pool at the bottom right.
class AmbientBackdrop extends StatelessWidget {
  final Widget child;
  const AmbientBackdrop({super.key, required this.child});
  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: const BoxDecoration(color: PC.ink),
        child: Stack(fit: StackFit.expand, children: [
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(-1.15, -1.05),
                radius: 1.25,
                stops: [0, 0.22, 0.55, 1],
                colors: [Color(0xCCB8D0DE), Color(0x997394AC), Color(0x66354B60), Color(0x00101820)],
              ),
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(1.2, 1.1),
                radius: 1.1,
                colors: [Color(0x804987A4), Color(0x401A435A), Color(0x00101820)],
                stops: [0, 0.45, 1],
              ),
            ),
          ),
          child,
        ]),
      );
}

/// The type scale: every screen takes its sizes from here (and the text theme is built from it).
abstract final class TS {
  static const double label = 12; // labelSmall: captions over stats, nav labels
  static const double caption = 13; // bodySmall: secondary lines
  static const double body = 14; // bodyMedium
  static const double bodyLarge = 15; // bodyLarge / titleSmall
  static const double title = 16; // titleMedium
  static const double titleLarge = 18; // titleLarge: section and app bar titles
  static const double headline = 20; // headlineSmall (UI)
  static const double banner = 26; // live banners, read from 2–3 m
  static const double cue = 30; // live coaching cue (shrinks to fit 4 lines)
  static const double cueCompact = 24; // live cue in landscape / short screens
  static const double cueMin = 14; // smallest the cue may shrink to

  // Display voice (Barlow Condensed italic, uppercase over photos).
  static const double displayL = 56; // Home sport name
  static const double displayM = 44; // screen headings, Summary skill
  static const double displayS = 24; // sport-card names
  static const double displayXS = 20; // sport-card names in the compact rail

  // Numerals (Poppins SemiBold, tabular).
  static const double statXL = 84; // Summary overall score
  static const double statL = 72; // live rep count; Home last score
  static const double statM = 56; // live score
  static const double statS = 40; // compact live stats; Summary counters
  static const double statXS = 28; // live clock; History and Summary metric scores
  static const double statXXS = 24; // issue counts; landscape clock
}

/// Condensed italic display voice (headlines over photos).
TextStyle display(double size, {Color color = PC.frost}) => TextStyle(
      fontFamily: 'BarlowCondensed',
      fontStyle: FontStyle.italic,
      fontWeight: FontWeight.w700,
      fontSize: size,
      height: 0.95,
      letterSpacing: -0.2,
      color: color,
    );

/// Numerals for scores, timers and counts: Poppins SemiBold with tabular figures, so digits do not jump.
TextStyle numerals(double size, {Color color = PC.frost}) => TextStyle(
      fontFamily: 'Poppins',
      fontWeight: FontWeight.w600,
      fontSize: size,
      height: 1,
      letterSpacing: -size * 0.02,
      color: color,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

ThemeData pocketCoachTheme() {
  const scheme = ColorScheme(
    brightness: Brightness.dark,
    primary: PC.ice,
    onPrimary: PC.ink,
    primaryContainer: PC.teal,
    onPrimaryContainer: PC.ice,
    secondary: PC.steel,
    onSecondary: PC.ink,
    secondaryContainer: PC.teal,
    onSecondaryContainer: PC.ice,
    surface: PC.ink,
    onSurface: PC.frost,
    onSurfaceVariant: PC.mist,
    surfaceContainerLowest: PC.ink,
    surfaceContainerLow: PC.night,
    surfaceContainer: PC.night,
    surfaceContainerHigh: PC.raised,
    surfaceContainerHighest: PC.raised,
    outline: PC.hairline,
    outlineVariant: PC.hairline,
    error: PC.bad,
    onError: PC.ink,
    // Inverse roles (snackbars, tooltips): set explicitly so no M3 component falls back to
    // ink-on-slate. The snackbar Undo action is ice on raised slate.
    inverseSurface: PC.raised,
    onInverseSurface: PC.frost,
    inversePrimary: PC.ice,
  );
  const pill = StadiumBorder();
  final base = Typography.whiteMountainView.apply(fontFamily: 'Poppins', bodyColor: PC.frost, displayColor: PC.frost);
  return ThemeData(
    colorScheme: scheme,
    fontFamily: 'Poppins',
    scaffoldBackgroundColor: Colors.transparent,
    textTheme: base.copyWith(
      headlineMedium: display(TS.displayM),
      headlineSmall: display(TS.displayS),
      titleLarge: const TextStyle(fontFamily: 'Poppins', fontSize: TS.titleLarge, fontWeight: FontWeight.w600, color: PC.frost),
      titleMedium: const TextStyle(fontFamily: 'Poppins', fontSize: TS.title, fontWeight: FontWeight.w600, color: PC.frost),
      titleSmall: const TextStyle(fontFamily: 'Poppins', fontSize: TS.bodyLarge, fontWeight: FontWeight.w600, color: PC.frost),
      bodyLarge: const TextStyle(fontFamily: 'Poppins', fontSize: TS.bodyLarge, height: 1.45, color: PC.frost),
      bodyMedium: const TextStyle(fontFamily: 'Poppins', fontSize: TS.body, height: 1.45, color: PC.frost),
      bodySmall: const TextStyle(fontFamily: 'Poppins', fontSize: TS.caption, height: 1.4, color: PC.haze),
      labelSmall: const TextStyle(fontFamily: 'Poppins', fontSize: TS.label, color: PC.haze),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      foregroundColor: PC.frost,
      elevation: 0,
      titleTextStyle: TextStyle(fontFamily: 'Poppins', fontSize: TS.titleLarge, fontWeight: FontWeight.w600, color: PC.frost),
    ),
    cardTheme: CardThemeData(
      color: PC.panel,
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22), side: const BorderSide(color: PC.hairline)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: PC.frost,
        foregroundColor: PC.ink,
        disabledBackgroundColor: PC.raised,
        minimumSize: const Size(64, 56),
        padding: const EdgeInsets.symmetric(horizontal: 26),
        textStyle: const TextStyle(fontFamily: 'Poppins', fontSize: TS.title, fontWeight: FontWeight.w600),
        shape: pill,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: PC.frost,
        backgroundColor: const Color(0x334987A4), // the sheet's blue glass button
        minimumSize: const Size(64, 52),
        side: const BorderSide(color: Color(0x8C4987A4)),
        textStyle: const TextStyle(fontFamily: 'Poppins', fontSize: TS.bodyLarge, fontWeight: FontWeight.w600),
        shape: pill,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: PC.haze,
        minimumSize: const Size(64, 48),
        textStyle: const TextStyle(fontFamily: 'Poppins', fontSize: TS.bodyLarge, fontWeight: FontWeight.w500),
        shape: pill,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(foregroundColor: PC.frost, minimumSize: const Size(48, 48))),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: PC.panel,
      labelStyle: const TextStyle(color: PC.mist),
      helperStyle: const TextStyle(color: PC.mist),
      hintStyle: const TextStyle(color: PC.mist),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: PC.hairline)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: PC.hairline)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: PC.ice, width: 1.5)),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? PC.ink : PC.mist),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? PC.ice : PC.raised),
      trackOutlineColor: const WidgetStatePropertyAll(PC.hairline),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: PC.ice, linearTrackColor: PC.raised),
    dividerTheme: const DividerThemeData(color: PC.hairline),
    dialogTheme: DialogThemeData(backgroundColor: PC.night, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28))),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: PC.night,
      showDragHandle: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    ),
    popupMenuTheme: PopupMenuThemeData(color: PC.night, elevation: 12, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
    menuTheme: const MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(PC.night),
        elevation: WidgetStatePropertyAll(12),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(20)))),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: PC.raised,
      actionTextColor: PC.ice,
      contentTextStyle: TextStyle(fontFamily: 'Poppins', color: PC.frost),
    ),
  );
}

Color cueColor(String cue) => cue.startsWith('❌') ? PC.bad : (cue.startsWith('⚠️') ? PC.warn : PC.good);

IconData cueIcon(String cue) => cue.startsWith('❌')
    ? Icons.close_rounded
    : (cue.startsWith('⚠️') ? Icons.priority_high_rounded : Icons.check_rounded);

/// The engine prefixes cues with an emoji status mark; the UI shows a drawn icon instead.
String cueText(String cue) => cue.replaceFirst(RegExp(r'^(❌|⚠️|⚠|✅)\s*'), '');
