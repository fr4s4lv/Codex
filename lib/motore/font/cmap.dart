// CMap (§9.7.5 e §9.10.3): ToUnicode e codifiche dei font composti.

import 'dart:typed_data';

import '../lessico.dart';
import '../oggetti.dart';

class IntervalloCodici {
  final int byte;
  final int basso, alto;
  const IntervalloCodici(this.byte, this.basso, this.alto);
}

class CMap {
  /// Intervalli dello spazio dei codici: dicono quanti byte leggere per ogni codice.
  final List<IntervalloCodici> spazio = [];

  /// codice → CID (solo CMap di codifica)
  final Map<int, int> cid = {};
  final List<(int, int, int)> intervalliCid = []; // basso, alto, primo CID

  /// codice → testo (solo ToUnicode)
  final Map<int, String> unicode = {};
  final List<(int, int, int)> intervalliUnicode = []; // basso, alto, primo carattere
  bool identita = false;
  bool verticale = false;

  CMap();

  factory CMap.identita({bool verticale = false}) {
    final c = CMap();
    c.identita = true;
    c.verticale = verticale;
    c.spazio.add(const IntervalloCodici(2, 0, 0xFFFF));
    return c;
  }

  /// Legge i byte della stringa in codici (con la loro lunghezza in byte).
  List<(int, int)> codici(Uint8List b) {
    final out = <(int, int)>[];
    var i = 0;
    if (spazio.isEmpty) {
      for (; i < b.length; i++) {
        out.add((b[i], 1));
      }
      return out;
    }
    while (i < b.length) {
      var trovato = false;
      var v = 0;
      for (var n = 1; n <= 4 && i + n <= b.length; n++) {
        v = (v << 8) | b[i + n - 1];
        for (final s in spazio) {
          if (s.byte == n && v >= s.basso && v <= s.alto) {
            out.add((v, n));
            i += n;
            trovato = true;
            break;
          }
        }
        if (trovato) break;
      }
      if (!trovato) {
        // codice fuori dagli spazi: si usa la lunghezza più corta prevista
        final n = spazio.map((s) => s.byte).reduce((a, b) => a < b ? a : b);
        var w = 0;
        for (var k = 0; k < n && i + k < b.length; k++) {
          w = (w << 8) | b[i + k];
        }
        out.add((w, n));
        i += n;
      }
    }
    return out;
  }

  int? cidDi(int codice) {
    if (identita) return codice;
    final c = cid[codice];
    if (c != null) return c;
    for (final r in intervalliCid) {
      if (codice >= r.$1 && codice <= r.$2) return r.$3 + codice - r.$1;
    }
    return null;
  }

  String? unicodeDi(int codice) {
    final u = unicode[codice];
    if (u != null) return u;
    for (final r in intervalliUnicode) {
      if (codice >= r.$1 && codice <= r.$2) return String.fromCharCode(r.$3 + codice - r.$1);
    }
    return null;
  }

  bool get vuota => unicode.isEmpty && intervalliUnicode.isEmpty && cid.isEmpty && intervalliCid.isEmpty && !identita;

  /// Analizza il testo di una CMap (PostScript semplificato).
  static CMap leggi(Uint8List dati, {CMap? Function(String nome)? usa}) {
    final c = CMap();
    final an = Analizzatore(Lessico(dati), contenuto: true);
    final pila = <PdfOggetto>[];
    int intDa(PdfOggetto o) {
      if (o is PdfStringa) {
        var v = 0;
        for (final b in o.byte) {
          v = (v << 8) | b;
        }
        return v;
      }
      return o.intero ?? 0;
    }

    String testoDa(PdfOggetto o) {
      if (o is PdfStringa) {
        final b = o.byte;
        final unita = <int>[];
        for (var i = 0; i + 1 < b.length; i += 2) {
          unita.add((b[i] << 8) | b[i + 1]);
        }
        if (b.length.isOdd) unita.add(b.last);
        return String.fromCharCodes(unita);
      }
      if (o is PdfNome) return o.nome;
      if (o is PdfNumero) return String.fromCharCode(o.comeIntero);
      return '';
    }

    while (true) {
      final o = an.oggetto();
      if (o == null) break;
      if (o is! PdfOperatore) {
        pila.add(o);
        continue;
      }
      switch (o.nome) {
        case 'begincodespacerange':
        case 'beginbfchar':
        case 'beginbfrange':
        case 'begincidchar':
        case 'begincidrange':
        case 'beginnotdefrange':
        case 'beginnotdefchar':
          pila.clear();
        case 'endcodespacerange':
          for (var i = 0; i + 1 < pila.length; i += 2) {
            final a = pila[i], b = pila[i + 1];
            final n = a is PdfStringa ? a.byte.length : 1;
            c.spazio.add(IntervalloCodici(n, intDa(a), intDa(b)));
          }
          pila.clear();
        case 'endbfchar':
          for (var i = 0; i + 1 < pila.length; i += 2) {
            c.unicode[intDa(pila[i])] = testoDa(pila[i + 1]);
          }
          pila.clear();
        case 'endbfrange':
          for (var i = 0; i + 2 < pila.length; i += 3) {
            final basso = intDa(pila[i]), alto = intDa(pila[i + 1]);
            final dest = pila[i + 2];
            if (dest is PdfArray) {
              for (var k = 0; k < dest.length && basso + k <= alto; k++) {
                c.unicode[basso + k] = testoDa(dest[k]);
              }
            } else if (dest is PdfStringa) {
              final t = testoDa(dest);
              if (t.length == 1 || (t.length == 2 && t.codeUnitAt(0) >= 0xD800 && t.codeUnitAt(0) < 0xDC00)) {
                if (t.length == 1) {
                  c.intervalliUnicode.add((basso, alto, t.codeUnitAt(0)));
                } else {
                  final primo = t.runes.first;
                  for (var k = 0; basso + k <= alto && k < 65536; k++) {
                    c.unicode[basso + k] = String.fromCharCode(primo + k);
                  }
                }
              } else if (t.isNotEmpty) {
                // più caratteri: cambia solo l'ultimo
                final prefisso = t.substring(0, t.length - 1);
                final ultimo = t.codeUnitAt(t.length - 1);
                for (var k = 0; basso + k <= alto && k < 65536; k++) {
                  c.unicode[basso + k] = prefisso + String.fromCharCode(ultimo + k);
                }
              }
            }
          }
          pila.clear();
        case 'endcidchar':
          for (var i = 0; i + 1 < pila.length; i += 2) {
            c.cid[intDa(pila[i])] = pila[i + 1].intero ?? 0;
          }
          pila.clear();
        case 'endcidrange':
          for (var i = 0; i + 2 < pila.length; i += 3) {
            c.intervalliCid.add((intDa(pila[i]), intDa(pila[i + 1]), pila[i + 2].intero ?? 0));
          }
          pila.clear();
        case 'usecmap':
          if (pila.isNotEmpty && pila.last is PdfNome && usa != null) {
            final base = usa((pila.last as PdfNome).nome);
            if (base != null) {
              if (c.spazio.isEmpty) c.spazio.addAll(base.spazio);
              base.cid.forEach((k, v) => c.cid.putIfAbsent(k, () => v));
              c.intervalliCid.addAll(base.intervalliCid);
              base.unicode.forEach((k, v) => c.unicode.putIfAbsent(k, () => v));
              c.intervalliUnicode.addAll(base.intervalliUnicode);
              c.identita = c.identita || base.identita;
            }
          }
          pila.clear();
        case 'def':
          if (pila.length >= 2 && pila[pila.length - 2] is PdfNome && (pila[pila.length - 2] as PdfNome).nome == 'WMode') {
            c.verticale = (pila.last.intero ?? 0) == 1;
          }
          pila.clear();
        default:
          pila.clear();
      }
    }
    return c;
  }
}

/// CMap predefinite di uso comune. Le altre (cinesi, giapponesi, coreane) si trattano come Identità
/// per la lunghezza dei codici; il testo si ricava dalla ToUnicode del font, quando c'è.
CMap? cmapPredefinita(String nome) {
  switch (nome) {
    case 'Identity-H':
      return CMap.identita();
    case 'Identity-V':
      return CMap.identita(verticale: true);
  }
  if (nome.endsWith('-UCS2-H') || nome.endsWith('-UCS2-V') || nome.endsWith('-UTF16-H') || nome.endsWith('-UTF16-V')) {
    // codici Unicode a 2 byte: i CID non sono noti senza le tabelle, ma il testo sì
    final c = CMap.identita(verticale: nome.endsWith('V'));
    c.identita = true;
    return c;
  }
  if (nome.endsWith('-H') || nome.endsWith('-V')) {
    final c = CMap();
    c.verticale = nome.endsWith('-V');
    // spazio dei codici misto 1/2 byte tipico delle codifiche EUC/Shift-JIS/GBK
    c.spazio.addAll(const [IntervalloCodici(1, 0x00, 0x80), IntervalloCodici(2, 0x8140, 0xFEFE)]);
    c.identita = true;
    return c;
  }
  return null;
}
