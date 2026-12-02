import 'package:flutter/material.dart';

import 'glass_brand.dart';

export 'glass_brand.dart'
    show
        glassEdition,
        glassPreview,
        GlassBackdrop,
        GlassBrandMark,
        GlassHeroArtwork,
        GlassSurface,
        glassLavender,
        glassMidnight;

const electricBlue = Color(0xFF2358EE);
const navy = Color(0xFF0B1222);
const lightBlue = Color(0xFF8EA7FF);

ThemeData routineTheme([Brightness brightness = Brightness.dark]) {
  if (glassEdition) return _glassTheme(brightness);
  final dark = brightness == Brightness.dark;
  final canvas = dark ? navy : const Color(0xFFF3F6FD);
  final panel = dark ? const Color(0xFF141F34) : Colors.white;
  final scheme = ColorScheme.fromSeed(
    seedColor: electricBlue,
    brightness: brightness,
    surface: panel,
    primary: dark ? lightBlue : electricBlue,
    onPrimary: dark ? const Color(0xFF071C58) : Colors.white,
    primaryContainer: dark ? const Color(0xFF213875) : const Color(0xFFDFE8FF),
    onPrimaryContainer: dark
        ? const Color(0xFFDDE7FF)
        : const Color(0xFF112C80),
    onSurface: dark ? const Color(0xFFF0F4FF) : const Color(0xFF121C32),
    onSurfaceVariant: dark ? const Color(0xFFB0BCD4) : const Color(0xFF4B5872),
    outlineVariant: dark ? const Color(0xFF2C3A57) : const Color(0xFFD7DFEF),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: canvas,
    appBarTheme: AppBarTheme(
      backgroundColor: canvas,
      centerTitle: false,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(
        color: scheme.onSurface,
        fontSize: 21,
        fontWeight: FontWeight.w800,
        letterSpacing: -.6,
      ),
    ),
    cardTheme: CardThemeData(
      color: panel,
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 7),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
        textStyle: const TextStyle(fontWeight: FontWeight.w800),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
        side: BorderSide(color: scheme.outlineVariant),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: canvas,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: panel,
      indicatorColor: scheme.primaryContainer,
      elevation: 0,
      height: 68,
      labelTextStyle: const WidgetStatePropertyAll(
        TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
      ),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: scheme.primary,
      unselectedLabelColor: scheme.onSurfaceVariant,
      dividerColor: scheme.outlineVariant,
      indicatorColor: scheme.primary,
      labelStyle: const TextStyle(fontWeight: FontWeight.w800),
    ),
  );
}

ThemeData _glassTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final canvas = dark ? glassMidnight : const Color(0xFFF7F4FB);
  final panel = dark ? const Color(0xFF16171E) : const Color(0xFFFEFCFF);
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF8E6EBE),
    brightness: brightness,
    surface: panel,
    surfaceContainerLowest: canvas,
    surfaceContainerLow: dark
        ? const Color(0xFF1B1A24)
        : const Color(0xFFF4EFF9),
    surfaceContainer: dark ? const Color(0xFF20202A) : const Color(0xFFF0EAF5),
    surfaceContainerHigh: dark
        ? const Color(0xFF282731)
        : const Color(0xFFEBE4F3),
    surfaceContainerHighest: dark
        ? const Color(0xFF30303C)
        : const Color(0xFFE6DEF0),
    primary: dark ? glassLavender : const Color(0xFF604593),
    onPrimary: dark ? const Color(0xFF221631) : Colors.white,
    primaryContainer: dark ? const Color(0xFF34304A) : const Color(0xFFEBDDFA),
    onPrimaryContainer: dark
        ? const Color(0xFFF2E9FF)
        : const Color(0xFF352156),
    onSurface: dark ? const Color(0xFFF2F0F6) : const Color(0xFF23202B),
    onSurfaceVariant: dark ? const Color(0xFFC0BDCE) : const Color(0xFF565063),
    outline: dark ? const Color(0xFF817B93) : const Color(0xFF756982),
    outlineVariant: dark ? const Color(0xFF383645) : const Color(0xFFDAD0E5),
  );
  const pill = StadiumBorder();
  final cardShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(22),
    side: BorderSide(color: scheme.outlineVariant),
  );
  OutlineInputBorder inputBorder(Color color) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(16),
    borderSide: BorderSide(color: color),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: canvas,
    appBarTheme: AppBarTheme(
      backgroundColor: canvas.withValues(alpha: .96),
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(
        color: scheme.onSurface,
        fontSize: 21,
        fontWeight: FontWeight.w800,
        letterSpacing: -.5,
      ),
    ),
    cardTheme: CardThemeData(
      color: panel,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 7),
      shape: cardShape,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      shape: cardShape,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 48),
        shape: pill,
        textStyle: const TextStyle(fontWeight: FontWeight.w800),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 48),
        shape: pill,
        side: BorderSide(color: scheme.outline),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: const WidgetStatePropertyAll(pill),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.primaryContainer
              : scheme.surfaceContainerLow,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.onPrimaryContainer
              : scheme.onSurfaceVariant,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerLow,
      border: inputBorder(scheme.outlineVariant),
      enabledBorder: inputBorder(scheme.outlineVariant),
      focusedBorder: inputBorder(scheme.primary),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: panel.withValues(alpha: .95),
      surfaceTintColor: Colors.transparent,
      indicatorColor: scheme.primaryContainer,
      elevation: 0,
      height: 68,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 11,
          color: states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.onSurfaceVariant,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: scheme.onPrimaryContainer,
      unselectedLabelColor: scheme.onSurfaceVariant,
      dividerColor: Colors.transparent,
      indicator: ShapeDecoration(color: scheme.primaryContainer, shape: pill),
      labelStyle: const TextStyle(fontWeight: FontWeight.w800),
    ),
  );
}

extension RoutineColors on BuildContext {
  ColorScheme get colors => Theme.of(this).colorScheme;
  bool get isDark => colors.brightness == Brightness.dark;
  Color get subtle => colors.onSurfaceVariant;
  Color get trainingAccent => colors.primary;
  Color get insightAccent => glassEdition
      ? (isDark ? const Color(0xFFA4E3DC) : const Color(0xFF216C66))
      : (isDark ? const Color(0xFF70DEEB) : const Color(0xFF006478));
  Color get cautionAccent =>
      isDark ? const Color(0xFFFFBD81) : const Color(0xFF944A14);
}

ThemeMode routineThemeMode(Object? saved) => switch (saved) {
  'light' => ThemeMode.light,
  'system' => ThemeMode.system,
  _ => ThemeMode.dark,
};

class AppearanceOptions extends StatelessWidget {
  const AppearanceOptions({
    super.key,
    required this.mode,
    required this.onChanged,
  });

  final ThemeMode mode;
  final ValueChanged<ThemeMode> onChanged;

  @override
  Widget build(BuildContext context) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Appearance', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 12),
        SegmentedButton<ThemeMode>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: ThemeMode.system, label: Text('System')),
            ButtonSegment(value: ThemeMode.light, label: Text('Light')),
            ButtonSegment(value: ThemeMode.dark, label: Text('Dark')),
          ],
          selected: {mode},
          onSelectionChanged: (values) => onChanged(values.single),
        ),
      ],
    ),
  );
}

class Panel extends StatelessWidget {
  final Widget child;
  const Panel({super.key, required this.child});
  @override
  Widget build(BuildContext context) => glassEdition
      ? Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: GlassSurface(child: child),
        )
      : Card(
          child: Padding(padding: const EdgeInsets.all(18), child: child),
        );
}

class PageHeading extends StatelessWidget {
  final String title, subtitle;
  const PageHeading(this.title, this.subtitle, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 22),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 38,
            height: 1.05,
            fontWeight: FontWeight.w900,
            letterSpacing: -1.4,
          ),
        ),
        const SizedBox(height: 8),
        Text(subtitle, style: TextStyle(color: context.subtle)),
      ],
    ),
  );
}

class Section extends StatelessWidget {
  final String title;
  final Widget? action;
  const Section(this.title, {super.key, this.action});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 8),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w800,
              letterSpacing: -.5,
            ),
          ),
        ),
        ?action,
      ],
    ),
  );
}

void message(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
Future<bool> confirm(
  BuildContext context,
  String title,
  String detail, {
  String action = 'Continue',
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(detail),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;
