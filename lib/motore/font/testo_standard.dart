// Testo scritto con i 14 font standard (Helvetica, Times, Courier e varianti) in codifica WinAnsi:
// non serve incorporare il font e ogni lettore PDF li ha. Serve per commenti, timbri, moduli
// e documenti creati da Codex quando i caratteri rientrano nell'alfabeto latino occidentale.

import 'dart:typed_data';

import 'codifiche.dart';
import 'standard14.dart';

final Map<int, int> _unicodeWinAnsi = () {
  final m = <int, int>{};
  for (var c = 0; c < 256; c++) {
    final n = codificaWinAnsi[c];
    if (n == null) continue;
    final u = nomiGlifi[n];
    if (u != null) m.putIfAbsent(u, () => c);
  }
  m[0xA0] = 0xA0;
  return m;
}();

/// true se tutti i caratteri del testo esistono in WinAnsi.
bool scrivibileInWinAnsi(String s) => s.runes.every((r) => r == 10 || r == 13 || r == 9 || _unicodeWinAnsi.containsKey(r));

/// Byte WinAnsi del testo (i caratteri mancanti diventano '?').
Uint8List codificaInWinAnsi(String s) =>
    Uint8List.fromList([for (final r in s.runes) if (r != 10 && r != 13) _unicodeWinAnsi[r == 9 ? 32 : r] ?? 0x3F]);

/// Nomi PostScript dei 14 font standard secondo famiglia e stile.
String nomeStandard(String famiglia, {bool grassetto = false, bool corsivo = false}) {
  switch (famiglia) {
    case 'Times':
      if (grassetto && corsivo) return 'Times-BoldItalic';
      if (grassetto) return 'Times-Bold';
      if (corsivo) return 'Times-Italic';
      return 'Times-Roman';
    case 'Courier':
      if (grassetto && corsivo) return 'Courier-BoldOblique';
      if (grassetto) return 'Courier-Bold';
      if (corsivo) return 'Courier-Oblique';
      return 'Courier';
    default:
      if (grassetto && corsivo) return 'Helvetica-BoldOblique';
      if (grassetto) return 'Helvetica-Bold';
      if (corsivo) return 'Helvetica-Oblique';
      return 'Helvetica';
  }
}

/// Larghezza del testo in punti.
double larghezzaStandard(String font, String testo, double dimensione) {
  var w = 0.0;
  for (final c in codificaInWinAnsi(testo)) {
    final nome = codificaWinAnsi[c] ?? 'space';
    w += standard14Larghezza(font, nome) ?? 500;
  }
  return w * dimensione / 1000;
}

/// Divide il testo in righe che stanno nella larghezza data (a capo tra le parole; le parole troppo lunghe si spezzano).
List<String> righeStandard(String testo, String font, double dimensione, double larghezza) {
  final out = <String>[];
  for (final paragrafo in testo.replaceAll('\r\n', '\n').split('\n')) {
    if (paragrafo.isEmpty) {
      out.add('');
      continue;
    }
    final parole = paragrafo.split(' ');
    var riga = '';
    for (final p in parole) {
      final prova = riga.isEmpty ? p : '$riga $p';
      if (larghezzaStandard(font, prova, dimensione) <= larghezza || riga.isEmpty && larghezzaStandard(font, p, dimensione) <= larghezza) {
        riga = prova;
        continue;
      }
      if (riga.isNotEmpty) out.add(riga);
      // parola più lunga della riga: si spezza
      var resto = p;
      while (larghezzaStandard(font, resto, dimensione) > larghezza && resto.length > 1) {
        var k = resto.length - 1;
        while (k > 1 && larghezzaStandard(font, resto.substring(0, k), dimensione) > larghezza) {
          k--;
        }
        out.add(resto.substring(0, k));
        resto = resto.substring(k);
      }
      riga = resto;
    }
    out.add(riga);
  }
  return out;
}

/// Stringa PDF letterale (con le parentesi e le barre protette) dei byte WinAnsi del testo.
String stringaPdf(String testo) {
  final b = StringBuffer('(');
  for (final c in codificaInWinAnsi(testo)) {
    if (c == 0x28 || c == 0x29 || c == 0x5C) {
      b.write('\\');
      b.writeCharCode(c);
    } else if (c < 0x20 || c > 0x7E) {
      b.write('\\${c.toRadixString(8).padLeft(3, '0')}');
    } else {
      b.writeCharCode(c);
    }
  }
  b.write(')');
  return b.toString();
}
