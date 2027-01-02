import 'package:flutter/services.dart';

import '../motore/font/truetype.dart';
import '../motore/modifica_testo.dart';
import 'caratteri.dart';

/// Font TrueType dell'app, incorporati nei PDF quando il testo ha caratteri che i font standard non hanno.
class FontApp {
  static FontTrueType? senzaGrazie, conGrazie;

  static Future<void> carica() async {
    if (senzaGrazie != null) return;
    try {
      senzaGrazie = FontTrueType((await rootBundle.load('assets/fonts/Inter.ttf')).buffer.asUint8List());
      conGrazie = FontTrueType((await rootBundle.load('assets/fonts/CormorantGaramond.ttf')).buffer.asUint8List());
    } catch (_) {}
  }

  static FontTrueType? perGrazie(bool grazie) => grazie ? (conGrazie ?? senzaGrazie) : senzaGrazie;

  /// Carattere da incorporare quando il font originale non ha le lettere necessarie: il più simile fra quelli
  /// installati, scaricati o inclusi in Codex (vedi [RaccoltaCaratteri]).
  static FontTrueType? per(StileCarattere stile, String testo) => RaccoltaCaratteri.istanza.piuSimile(stile, testo) ?? perGrazie(stile.famiglia == 'Times');
}
