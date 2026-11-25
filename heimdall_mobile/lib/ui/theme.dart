import 'package:material_ui/material_ui.dart';

const background = Color(0xFF101711);
const surface = Color(0xFF202C21);
const gold = Color(0xFFD7C59B);
const mutedGold = Color(0xFFBBA77C);
const primaryText = Color(0xFFE5DFD0);
const secondaryText = Color(0xFF9B9F8E);
const onlineGreen = Color(0xFF8BC58B);
const border = Color(0xFF494735);

ThemeData heimdallTheme() {
  final scheme = ColorScheme.dark(
    primary: gold,
    secondary: mutedGold,
    surface: surface,
    onSurface: primaryText,
    onPrimary: background,
    outline: border,
    error: const Color(0xFFE1AAA0),
  );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: background,
  );
  return base.copyWith(
    textTheme: base.textTheme
        .apply(bodyColor: primaryText, displayColor: primaryText)
        .copyWith(
          headlineLarge: const TextStyle(
            fontFamily: 'serif',
            fontSize: 38,
            color: gold,
            letterSpacing: 2,
          ),
          headlineMedium: const TextStyle(
            fontFamily: 'serif',
            fontSize: 29,
            color: primaryText,
          ),
          titleLarge: const TextStyle(
            fontFamily: 'serif',
            fontSize: 23,
            color: gold,
          ),
          bodySmall: const TextStyle(
            fontSize: 12,
            color: secondaryText,
            height: 1.5,
          ),
        ),
    appBarTheme: const AppBarTheme(
      backgroundColor: background,
      foregroundColor: gold,
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: border),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: background,
      indicatorColor: surface,
      labelTextStyle: WidgetStateProperty.all(
        const TextStyle(fontSize: 12, color: gold),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: background,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: border),
      ),
    ),
    dividerTheme: const DividerThemeData(
      color: border,
      thickness: 1,
      space: 32,
    ),
  );
}
