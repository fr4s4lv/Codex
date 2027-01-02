import 'package:flutter/material.dart';

/// Palette di Codex: pergamena, inchiostro blu e rosso delle rubriche dei codici miniati.
class Colori {
  static const pergamena = Color(0xFFF1EBDD);
  static const pergamenaScura = Color(0xFFE5DCC8);
  static const carta = Color(0xFFFBF8F1);
  static const inchiostro = Color(0xFF1C2433);
  static const tenue = Color(0xFF6B7180);
  static const rubrica = Color(0xFFB8342A);
  static const rubricaChiara = Color(0xFFE0675A);
  static const blu = Color(0xFF2E4A7D);
  static const bluChiaro = Color(0xFF8FA8D8);

  static const notte = Color(0xFF10151F);
  static const notteChiara = Color(0xFF171E2B);
  static const notteCarta = Color(0xFF1F2737);
  static const notteBordo = Color(0xFF2C3548);
  static const testoNotte = Color(0xFFE6E8EE);
  static const tenueNotte = Color(0xFF9AA3B5);

  /// Sfondo attorno alle pagine nel lettore.
  static const tavoloChiaro = Color(0xFFD9D4C9);
  static const tavoloScuro = Color(0xFF0B0F16);
}

const fontTitoli = 'Cormorant';
const fontTesto = 'Inter';

ThemeData temaCodex(Brightness luminosita) {
  final scuro = luminosita == Brightness.dark;
  final schema = ColorScheme(
    brightness: luminosita,
    primary: scuro ? Colori.rubricaChiara : Colori.rubrica,
    onPrimary: Colors.white,
    secondary: scuro ? Colori.bluChiaro : Colori.blu,
    onSecondary: Colors.white,
    tertiary: scuro ? Colori.bluChiaro : Colori.blu,
    error: const Color(0xFFC62828),
    onError: Colors.white,
    surface: scuro ? Colori.notteChiara : Colori.carta,
    onSurface: scuro ? Colori.testoNotte : Colori.inchiostro,
    surfaceContainerLowest: scuro ? Colori.notte : Colors.white,
    surfaceContainerLow: scuro ? Colori.notteChiara : Colori.carta,
    surfaceContainer: scuro ? Colori.notteCarta : Colori.pergamena,
    surfaceContainerHigh: scuro ? Colori.notteCarta : Colori.pergamenaScura,
    surfaceContainerHighest: scuro ? Colori.notteBordo : Colori.pergamenaScura,
    onSurfaceVariant: scuro ? Colori.tenueNotte : Colori.tenue,
    outline: scuro ? const Color(0x40E6E8EE) : const Color(0x261C2433),
    outlineVariant: scuro ? const Color(0x26E6E8EE) : const Color(0x181C2433),
  );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: schema,
    brightness: luminosita,
    fontFamily: fontTesto,
    scaffoldBackgroundColor: scuro ? Colori.notte : Colori.pergamena,
    visualDensity: VisualDensity.standard,
  );
  final t = base.textTheme;
  final c = schema.onSurface;
  return base.copyWith(
    textTheme: t.copyWith(
      displayMedium: TextStyle(fontFamily: fontTitoli, fontSize: 52, fontWeight: FontWeight.w600, color: c, height: 1.0),
      headlineMedium: TextStyle(fontFamily: fontTitoli, fontSize: 32, fontWeight: FontWeight.w600, color: c),
      titleLarge: TextStyle(fontFamily: fontTitoli, fontSize: 24, fontWeight: FontWeight.w600, color: c, height: 1.15),
      titleMedium: TextStyle(fontFamily: fontTesto, fontSize: 16, fontWeight: FontWeight.w600, color: c),
      titleSmall: TextStyle(fontFamily: fontTesto, fontSize: 14.5, fontWeight: FontWeight.w600, color: c),
      bodyMedium: TextStyle(fontFamily: fontTesto, fontSize: 15, color: c, height: 1.4),
      bodySmall: TextStyle(fontFamily: fontTesto, fontSize: 13.5, fontWeight: FontWeight.w500, fontVariations: const [FontVariation('wght', 500)], color: Color.lerp(schema.onSurfaceVariant, c, 0.35)),
      labelSmall: TextStyle(fontFamily: fontTesto, fontSize: 12, letterSpacing: 1.2, fontWeight: FontWeight.w600, color: schema.onSurfaceVariant),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: scuro ? Colori.notteChiara : Colori.carta,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      foregroundColor: c,
      titleTextStyle: TextStyle(fontFamily: fontTitoli, fontSize: 24, fontWeight: FontWeight.w600, color: c),
    ),
    dividerTheme: DividerThemeData(color: schema.outlineVariant, space: 1, thickness: 1),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 500),
      decoration: BoxDecoration(color: scuro ? Colori.notteBordo : Colori.inchiostro, borderRadius: BorderRadius.circular(6)),
      textStyle: const TextStyle(fontFamily: fontTesto, fontSize: 12, color: Colors.white),
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: scuro ? Colori.notte : Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: schema.outline)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: schema.outline)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: schema.primary, width: 1.5)),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: schema.primary,
      foregroundColor: Colors.white,
      shape: const StadiumBorder(),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: scuro ? Colori.notteBordo : Colori.inchiostro,
      contentTextStyle: const TextStyle(fontFamily: fontTesto, color: Colors.white),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scuro ? Colori.notteChiara : Colori.carta,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      titleTextStyle: TextStyle(fontFamily: fontTitoli, fontSize: 24, fontWeight: FontWeight.w600, color: c),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: scuro ? Colori.notteCarta : Colori.carta,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
  );
}

/// Sfondo delle schermate principali, con un alone chiaro in alto.
class SfondoCodex extends StatelessWidget {
  const SfondoCodex({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scuro = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: const Alignment(0, -1.3),
          radius: 1.4,
          colors: scuro ? const [Color(0xFF1C2638), Colori.notte] : const [Color(0xFFFAF6EC), Colori.pergamena],
        ),
      ),
      child: child,
    );
  }
}
