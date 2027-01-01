// Font dei PDF (§9.5–9.10): codici → testo Unicode e larghezze.

import 'dart:typed_data';

import '../documento.dart';
import '../oggetti.dart';
import 'cmap.dart';
import 'codifiche.dart';
import 'standard14.dart';

class GlifoCodice {
  final int codice;
  final int byte;
  final String testo;

  /// Larghezza in unità di testo (1/1000 della dimensione del carattere).
  final double larghezza;
  const GlifoCodice(this.codice, this.byte, this.testo, this.larghezza);

  /// Lo spazio di parola (Tw) si applica solo al codice 32 a un byte (§9.3.3).
  bool get spazioParola => codice == 32 && byte == 1;
}

String? unicodeDaNomeGlifo(String nome) {
  final n = nomiGlifi[nome];
  if (n != null) return String.fromCharCode(n);
  // varianti: "a.sc", "f_i", "uni0041", "u1F600", "g123"
  final punto = nome.indexOf('.');
  if (punto > 0) return unicodeDaNomeGlifo(nome.substring(0, punto));
  if (nome.contains('_')) {
    final parti = nome.split('_').map(unicodeDaNomeGlifo).toList();
    if (parti.every((p) => p != null)) return parti.join();
  }
  if (nome.startsWith('uni') && nome.length >= 7) {
    final b = StringBuffer();
    for (var i = 3; i + 4 <= nome.length; i += 4) {
      final v = int.tryParse(nome.substring(i, i + 4), radix: 16);
      if (v == null) return null;
      b.writeCharCode(v);
    }
    return b.toString();
  }
  if (nome.startsWith('u') && nome.length >= 5 && nome.length <= 7) {
    final v = int.tryParse(nome.substring(1), radix: 16);
    if (v != null) return String.fromCharCode(v);
  }
  return null;
}

class PdfFont {
  final PdfDocumento doc;
  final PdfDizionario diz;
  final PdfRif? rif;
  late final String sottotipo;
  late final String nomeBase;
  late final bool composto;
  CMap? codifica;
  CMap? toUnicode;
  final List<String?> nomiCodici = List.filled(256, null);
  final Map<int, double> larghezze = {};
  double larghezzaMancante = 0;
  PdfDizionario? descrittore;
  PdfDizionario? cidFont;

  /// Per i font Type3: conversione dallo spazio dei glifi allo spazio di testo.
  List<double> matriceFont = const [0.001, 0, 0, 0.001, 0, 0];
  int flag = 0;

  PdfFont(this.doc, this.diz, [this.rif]) {
    sottotipo = diz.nome('Subtype') ?? 'Type1';
    nomeBase = _senzaPrefisso(diz.nome('BaseFont') ?? '');
    composto = sottotipo == 'Type0';
    if (composto) {
      _preparaComposto();
    } else {
      _preparaSemplice();
    }
    final tu = doc.risolvi(diz['ToUnicode']);
    if (tu is PdfStream) {
      try {
        toUnicode = CMap.leggi(doc.datiStream(tu), usa: cmapPredefinita);
      } catch (_) {}
    }
  }

  static String _senzaPrefisso(String n) {
    // sottoinsiemi: "ABCDEF+Helvetica"
    if (n.length > 7 && n[6] == '+' && RegExp(r'^[A-Z]{6}$').hasMatch(n.substring(0, 6))) return n.substring(7);
    return n;
  }

  /// Nome del font senza prefisso di sottoinsieme.
  String get nome => nomeBase;
  bool get grassetto {
    final n = nomeBase.toLowerCase();
    final peso = doc.risolvi(descrittore?['FontWeight']).intero ?? 0;
    return peso >= 600 || n.contains('bold') || n.contains('black') || n.contains('heavy') || n.contains('semibold') || n.contains('demi') || (flag & 0x40000) != 0;
  }

  bool get corsivo {
    final n = nomeBase.toLowerCase();
    final ang = doc.risolvi(descrittore?['ItalicAngle']).reale ?? 0;
    return ang != 0 || n.contains('italic') || n.contains('oblique') || (flag & 0x40) != 0;
  }

  bool get monospaziato => (flag & 1) != 0 || nomeBase.toLowerCase().contains('courier') || nomeBase.toLowerCase().contains('mono');
  bool get conGrazie => (flag & 2) != 0 || nomeBase.toLowerCase().contains('times') || nomeBase.toLowerCase().contains('serif') && !nomeBase.toLowerCase().contains('sans');
  bool get simbolico => (flag & 4) != 0 && (flag & 32) == 0;

  /// Altezza delle maiuscole e discendente (unità /1000), per i riquadri del testo.
  double get ascendente {
    final a = doc.risolvi(descrittore?['Ascent']).reale;
    if (a != null && a > 0) return a;
    return standard14Ascendente(nomeBase) ?? 750;
  }

  double get discendente {
    final d = doc.risolvi(descrittore?['Descent']).reale;
    if (d != null && d < 0) return d;
    return standard14Discendente(nomeBase) ?? -250;
  }

  /// Programma del font incorporato, se c'è (FontFile, FontFile2, FontFile3).
  (String, PdfStream)? get programma {
    final d = descrittore;
    if (d == null) return null;
    for (final k in ['FontFile2', 'FontFile3', 'FontFile']) {
      final s = doc.risolvi(d[k]);
      if (s is PdfStream) return (k, s);
    }
    return null;
  }

  bool get incorporato => programma != null;

  void _preparaSemplice() {
    descrittore = doc.dizionario(diz['FontDescriptor']);
    flag = doc.risolvi(descrittore?['Flags']).intero ?? 0;
    // codifica di base
    List<String?> base;
    final std = standard14Codifica(nomeBase);
    final enc = doc.risolvi(diz['Encoding']);
    final nomeEnc = enc is PdfNome ? enc.nome : (enc is PdfDizionario ? enc.nome('BaseEncoding') : null);
    switch (nomeEnc) {
      case 'WinAnsiEncoding':
        base = codificaWinAnsi;
      case 'MacRomanEncoding':
        base = codificaMacRoman;
      case 'StandardEncoding':
        base = codificaStandard;
      default:
        if (std != null) {
          base = std;
        } else if (sottotipo == 'TrueType' && (flag & 4) == 0) {
          base = codificaWinAnsi;
        } else {
          base = codificaStandard;
        }
    }
    for (var i = 0; i < 256; i++) {
      nomiCodici[i] = base[i];
    }
    if (enc is PdfDizionario) {
      final diff = doc.array(enc['Differences']);
      if (diff != null) {
        var codice = 0;
        for (final e in diff.elementi) {
          final v = doc.risolvi(e);
          if (v is PdfNumero) {
            codice = v.comeIntero;
          } else if (v is PdfNome) {
            if (codice >= 0 && codice < 256) nomiCodici[codice] = v.nome;
            codice++;
          }
        }
      }
    }
    // larghezze
    final primo = doc.risolvi(diz['FirstChar']).intero ?? 0;
    final w = doc.array(diz['Widths']);
    if (sottotipo == 'Type3') {
      final m = doc.array(diz['FontMatrix']);
      if (m != null && m.length >= 6) matriceFont = [for (var i = 0; i < 6; i++) doc.risolvi(m[i]).reale ?? 0];
    }
    final scala = sottotipo == 'Type3' ? matriceFont[0] * 1000 : 1.0;
    if (w != null) {
      for (var i = 0; i < w.length; i++) {
        larghezze[primo + i] = (doc.risolvi(w[i]).reale ?? 0) * scala;
      }
    }
    larghezzaMancante = (doc.risolvi(descrittore?['MissingWidth']).reale ?? 0) * scala;
    if (w == null) {
      // font standard senza larghezze: quelle della metrica Adobe
      for (var i = 0; i < 256; i++) {
        final n = nomiCodici[i];
        if (n != null) {
          final l = standard14Larghezza(nomeBase, n);
          if (l != null) larghezze[i] = l;
        }
      }
      if (larghezzaMancante == 0) larghezzaMancante = standard14Larghezza(nomeBase, 'space') ?? 500;
    }
  }

  void _preparaComposto() {
    final enc = doc.risolvi(diz['Encoding']);
    if (enc is PdfNome) {
      codifica = cmapPredefinita(enc.nome) ?? CMap.identita();
    } else if (enc is PdfStream) {
      try {
        codifica = CMap.leggi(doc.datiStream(enc), usa: cmapPredefinita);
        if (codifica!.spazio.isEmpty) codifica!.spazio.add(const IntervalloCodici(2, 0, 0xFFFF));
      } catch (_) {
        codifica = CMap.identita();
      }
    } else {
      codifica = CMap.identita();
    }
    final discendenti = doc.array(diz['DescendantFonts']);
    if (discendenti != null && discendenti.length > 0) cidFont = doc.dizionario(discendenti[0]);
    descrittore = doc.dizionario(cidFont?['FontDescriptor']);
    flag = doc.risolvi(descrittore?['Flags']).intero ?? 0;
    larghezzaMancante = doc.risolvi(cidFont?['DW']).reale ?? 1000;
    final w = doc.array(cidFont?['W']);
    if (w != null) {
      var i = 0;
      final e = [for (final x in w.elementi) doc.risolvi(x)];
      while (i < e.length) {
        final primo = e[i].intero;
        if (primo == null) break;
        if (i + 1 < e.length && e[i + 1] is PdfArray) {
          final a = e[i + 1] as PdfArray;
          for (var k = 0; k < a.length; k++) {
            larghezze[primo + k] = doc.risolvi(a[k]).reale ?? larghezzaMancante;
          }
          i += 2;
        } else if (i + 2 < e.length) {
          final ultimo = e[i + 1].intero ?? primo;
          final l = e[i + 2].reale ?? larghezzaMancante;
          for (var c = primo; c <= ultimo && c - primo < 65536; c++) {
            larghezze[c] = l;
          }
          i += 3;
        } else {
          break;
        }
      }
    }
  }

  bool get verticale => composto && (codifica?.verticale ?? false);

  /// Decodifica i byte di una stringa mostrata con questo font.
  List<GlifoCodice> decodifica(Uint8List s) {
    final out = <GlifoCodice>[];
    if (composto) {
      for (final (codice, n) in codifica!.codici(s)) {
        final cid = codifica!.cidDi(codice) ?? 0;
        var t = toUnicode?.unicodeDi(codice);
        t ??= (codifica!.identita && codice >= 0x20 && !incorporato) ? String.fromCharCode(codice) : null;
        out.add(GlifoCodice(codice, n, t ?? '', larghezze[cid] ?? larghezzaMancante));
      }
      return out;
    }
    for (final c in s) {
      var t = toUnicode?.unicodeDi(c);
      if (t == null) {
        final nome = nomiCodici[c];
        if (nome != null) t = unicodeDaNomeGlifo(nome);
        t ??= c >= 0x20 ? String.fromCharCode(c) : '';
      }
      out.add(GlifoCodice(c, 1, t, larghezze[c] ?? larghezzaMancante));
    }
    return out;
  }

  /// Larghezza di un codice (unità /1000).
  double larghezzaCodice(int codice) {
    if (composto) {
      final cid = codifica!.cidDi(codice) ?? 0;
      return larghezze[cid] ?? larghezzaMancante;
    }
    return larghezze[codice] ?? larghezzaMancante;
  }

  /// Codifica inversa (testo → byte) quando il font la permette: serve a correggere testo
  /// usando il font originale. Null se anche un solo carattere non è disponibile.
  Uint8List? codificaTesto(String testo) {
    final out = <int>[];
    if (composto) {
      final inverso = <String, int>{};
      final tu = toUnicode;
      if (tu == null) return null;
      tu.unicode.forEach((k, v) => inverso.putIfAbsent(v, () => k));
      for (final r in tu.intervalliUnicode) {
        for (var c = r.$1; c <= r.$2 && c - r.$1 < 65536; c++) {
          inverso.putIfAbsent(String.fromCharCode(r.$3 + c - r.$1), () => c);
        }
      }
      for (final r in testo.runes) {
        final k = inverso[String.fromCharCode(r)];
        if (k == null) return null;
        final n = codifica!.spazio.isNotEmpty ? codifica!.spazio.first.byte : 2;
        for (var i = n - 1; i >= 0; i--) {
          out.add((k >> (8 * i)) & 0xFF);
        }
      }
      return Uint8List.fromList(out);
    }
    final inverso = <String, int>{};
    for (var c = 0; c < 256; c++) {
      final t = toUnicode?.unicodeDi(c) ?? (nomiCodici[c] != null ? unicodeDaNomeGlifo(nomiCodici[c]!) : null);
      if (t != null) inverso.putIfAbsent(t, () => c);
    }
    for (final r in testo.runes) {
      final k = inverso[String.fromCharCode(r)];
      if (k == null) return null;
      // un sottoinsieme incorporato ha solo i glifi usati: se il codice non ha larghezza il glifo non c'è
      if (incorporato && (larghezze[k] ?? 0) == 0 && doc.array(diz['Widths']) != null) return null;
      out.add(k);
    }
    return Uint8List.fromList(out);
  }
}
