// Font TrueType: lettura (cmap, larghezze, metriche) e incorporazione nel PDF come sottoinsieme
// (CIDFontType2 con codifica Identity-H), per scrivere qualunque carattere, non solo l'alfabeto latino.

import 'dart:math' as math;
import 'dart:typed_data';

import '../documento.dart';
import '../oggetti.dart';

class FontTrueType {
  final Uint8List dati;
  final Map<String, (int, int)> tabelle = {};
  late final int unitaPerEm;
  late final int numeroGlifi;
  late final List<int> avanzamenti;
  late final bool locaLunga;
  late final int ascendente, discendente, altezzaMaiuscole;
  late final List<int> riquadro; // xMin yMin xMax yMax
  late final double angoloCorsivo;
  final Map<int, int> _cmap = {};
  String nome = 'Font';

  /// Nome della famiglia e dello stile («Garamond», «Bold Italic») e nome completo.
  String famiglia = '', stile = '', nomeCompleto = '';

  /// Peso (100–900), larghezza (1–9, 5 = normale), corsivo e classificazione (OS/2).
  int peso = 400, larghezzaClasse = 5, classeFamiglia = 0;
  bool corsivo = false;
  List<int> panose = const [];

  /// true se i contorni sono TrueType (tabella glyf): solo questi si possono incorporare come sottoinsieme.
  bool get incorporabile => tabelle.containsKey('glyf') && tabelle.containsKey('loca');

  /// Numero dei font in una raccolta .ttc (1 per un file normale).
  static int quantiIn(Uint8List d) => d.length > 12 && String.fromCharCodes(d.sublist(0, 4)) == 'ttcf' ? ((d[8] << 24) | (d[9] << 16) | (d[10] << 8) | d[11]) : 1;

  /// [indice]: il font della raccolta .ttc da leggere.
  FontTrueType(this.dati, {int indice = 0}) {
    var inizio = 0;
    if (dati.length > 12 && String.fromCharCodes(dati.sublist(0, 4)) == 'ttcf') inizio = _u32(12 + 4 * indice);
    final n = _u16(inizio + 4);
    for (var i = 0; i < n; i++) {
      final p = inizio + 12 + 16 * i;
      final tag = String.fromCharCodes(dati.sublist(p, p + 4));
      tabelle[tag] = (_u32(p + 8), _u32(p + 12));
    }
    final head = tabelle['head']!.$1;
    unitaPerEm = _u16(head + 18);
    riquadro = [_i16(head + 36), _i16(head + 38), _i16(head + 40), _i16(head + 42)];
    locaLunga = _i16(head + 50) == 1;
    numeroGlifi = _u16(tabelle['maxp']!.$1 + 4);
    final hhea = tabelle['hhea']!.$1;
    final metriche = _u16(hhea + 34);
    final hmtx = tabelle['hmtx']!.$1;
    avanzamenti = List<int>.generate(numeroGlifi, (g) => _u16(hmtx + 4 * math.min(g, metriche - 1)));
    final os2 = tabelle['OS/2'];
    if (os2 != null) {
      larghezzaClasse = _u16(os2.$1 + 6);
      peso = _u16(os2.$1 + 4);
      classeFamiglia = _i16(os2.$1 + 30) >> 8;
      panose = [for (var k = 0; k < 10; k++) dati[os2.$1 + 32 + k]];
      corsivo = (_u16(os2.$1 + 62) & 1) != 0;
      ascendente = _i16(os2.$1 + 68);
      discendente = _i16(os2.$1 + 70);
      altezzaMaiuscole = os2.$2 > 88 ? _i16(os2.$1 + 88) : ascendente;
    } else {
      ascendente = _i16(hhea + 4);
      discendente = _i16(hhea + 6);
      altezzaMaiuscole = ascendente;
    }
    final post = tabelle['post'];
    angoloCorsivo = post == null ? 0 : _i32(post.$1 + 4) / 65536;
    _leggiCmap();
    _leggiNome();
  }

  int _u16(int p) => (dati[p] << 8) | dati[p + 1];
  int _i16(int p) => _u16(p).toSigned(16);
  int _u32(int p) => (dati[p] << 24) | (dati[p + 1] << 16) | (dati[p + 2] << 8) | dati[p + 3];
  int _i32(int p) => _u32(p).toSigned(32);

  void _leggiCmap() {
    final t = tabelle['cmap'];
    if (t == null) return;
    final base = t.$1;
    final n = _u16(base + 2);
    int? migliore;
    var punteggio = -1;
    for (var i = 0; i < n; i++) {
      final piattaforma = _u16(base + 4 + 8 * i), codifica = _u16(base + 6 + 8 * i);
      final off = base + _u32(base + 8 + 8 * i);
      final formato = _u16(off);
      var s = -1;
      if (piattaforma == 3 && codifica == 10 && formato == 12) s = 4;
      if (piattaforma == 0 && formato == 12) s = 3;
      if (piattaforma == 3 && codifica == 1 && formato == 4) s = 2;
      if (piattaforma == 0 && formato == 4) s = 1;
      if (s > punteggio) {
        punteggio = s;
        migliore = off;
      }
    }
    if (migliore == null) return;
    final f = _u16(migliore);
    if (f == 4) {
      final segmenti = _u16(migliore + 6) ~/ 2;
      final fine = migliore + 14, inizio = fine + 2 * segmenti + 2, delta = inizio + 2 * segmenti, rango = delta + 2 * segmenti;
      for (var s = 0; s < segmenti; s++) {
        final a = _u16(inizio + 2 * s), b = _u16(fine + 2 * s), d = _i16(delta + 2 * s), r = _u16(rango + 2 * s);
        if (a == 0xFFFF) continue;
        for (var c = a; c <= b; c++) {
          int g;
          if (r == 0) {
            g = (c + d) & 0xFFFF;
          } else {
            final p = rango + 2 * s + r + 2 * (c - a);
            g = p + 1 < dati.length ? _u16(p) : 0;
            if (g != 0) g = (g + d) & 0xFFFF;
          }
          if (g != 0) _cmap[c] = g;
        }
      }
    } else if (f == 12) {
      final gruppi = _u32(migliore + 12);
      for (var k = 0; k < gruppi; k++) {
        final p = migliore + 16 + 12 * k;
        final a = _u32(p), b = _u32(p + 4), g = _u32(p + 8);
        for (var c = a; c <= b && c - a < 65536; c++) {
          _cmap[c] = g + c - a;
        }
      }
    }
  }

  void _leggiNome() {
    final t = tabelle['name'];
    if (t == null) return;
    final base = t.$1;
    final n = _u16(base + 2), archivio = base + _u16(base + 4);
    final trovati = <int, (int, String)>{}; // id → (punteggio, testo)
    for (var i = 0; i < n; i++) {
      final r = base + 6 + 12 * i;
      final piattaforma = _u16(r), lingua = _u16(r + 4), id = _u16(r + 6), l = _u16(r + 8), o = _u16(r + 10);
      if (![1, 2, 4, 6, 16, 17].contains(id)) continue;
      if (archivio + o + l > dati.length) continue;
      final b = dati.sublist(archivio + o, archivio + o + l);
      String testo;
      if (piattaforma == 3 || piattaforma == 0) {
        testo = String.fromCharCodes([for (var k = 0; k + 1 < b.length; k += 2) (b[k] << 8) | b[k + 1]]);
      } else {
        testo = String.fromCharCodes(b);
      }
      // si preferiscono i nomi Windows in inglese
      final punti = (piattaforma == 3 ? 2 : 0) + (lingua == 0x409 || lingua == 0 ? 1 : 0);
      final gia = trovati[id];
      if (gia == null || punti > gia.$1) trovati[id] = (punti, testo);
    }
    final ps = trovati[6]?.$2;
    if (ps != null) nome = ps.replaceAll(RegExp(r'[^A-Za-z0-9\-]'), '');
    famiglia = trovati[16]?.$2 ?? trovati[1]?.$2 ?? nome;
    stile = trovati[17]?.$2 ?? trovati[2]?.$2 ?? '';
    nomeCompleto = trovati[4]?.$2 ?? '$famiglia $stile'.trim();
  }

  /// Senza grazie, con grazie, a spaziatura fissa, calligrafico o decorativo (da OS/2 e panose).
  String get genere {
    if (panose.isNotEmpty && panose[3] == 9) return 'mono';
    if (panose.isNotEmpty && panose[0] == 3) return 'calligrafico';
    if (panose.isNotEmpty && panose[0] == 4) return 'decorativo';
    if (classeFamiglia == 8) return 'senzaGrazie';
    if (classeFamiglia >= 1 && classeFamiglia <= 7) return 'grazie';
    if (classeFamiglia == 10) return 'calligrafico';
    if (panose.length > 1 && panose[0] == 2 && panose[1] > 1) return panose[1] >= 11 && panose[1] <= 13 ? 'senzaGrazie' : 'grazie';
    final f = famiglia.toLowerCase();
    if (f.contains('mono') || f.contains('courier') || f.contains('consol')) return 'mono';
    if (f.contains('sans') || f.contains('helvet') || f.contains('arial') || f.contains('grotesk')) return 'senzaGrazie';
    // dalla forma della «I» maiuscola: senza grazie è un rettangolo (4 punti), con le grazie ne ha molti di più
    final p = _puntiGlifo(glifo(0x49));
    if (p != null) return p <= 6 ? 'senzaGrazie' : 'grazie';
    return 'senzaGrazie';
  }

  int? _puntiGlifo(int g) {
    if (g == 0 || !tabelle.containsKey('glyf') || !tabelle.containsKey('loca') || g >= numeroGlifi) return null;
    final (a, b) = _intervalloGlifo(g);
    if (b <= a) return null;
    final p0 = tabelle['glyf']!.$1 + a;
    final contorni = _i16(p0);
    if (contorni <= 0) return null;
    return _u16(p0 + 10 + 2 * (contorni - 1)) + 1;
  }

  /// true se il font ha tutti i caratteri del testo (spazi e a capo esclusi).
  bool haTutti(String testo) {
    for (final r in testo.runes) {
      if (r == 32 || r == 10 || r == 9 || r == 13) continue;
      if (!_cmap.containsKey(r)) return false;
    }
    return true;
  }

  int glifo(int carattere) => _cmap[carattere] ?? 0;
  bool haCarattere(int c) => _cmap.containsKey(c);

  /// Larghezza in unità /1000.
  double larghezzaGlifo(int g) => (g < avanzamenti.length ? avanzamenti[g] : 0) * 1000 / unitaPerEm;
  double larghezzaTesto(String s, double dimensione) {
    var w = 0.0;
    for (final r in s.runes) {
      w += larghezzaGlifo(glifo(r));
    }
    return w * dimensione / 1000;
  }

  (int, int) _intervalloGlifo(int g) {
    final loca = tabelle['loca']!.$1;
    if (locaLunga) return (_u32(loca + 4 * g), _u32(loca + 4 * g + 4));
    return (_u16(loca + 2 * g) * 2, _u16(loca + 2 * g + 2) * 2);
  }

  /// Glifi composti: anche i componenti vanno nel sottoinsieme.
  Set<int> _conComponenti(Set<int> glifi) {
    final glyf = tabelle['glyf']!.$1;
    final out = {...glifi, 0};
    final pila = List.of(out);
    while (pila.isNotEmpty) {
      final g = pila.removeLast();
      if (g >= numeroGlifi) continue;
      final (a, b) = _intervalloGlifo(g);
      if (b <= a) continue;
      final p0 = glyf + a;
      if (_i16(p0) >= 0) continue; // semplice
      var p = p0 + 10;
      while (true) {
        final flag = _u16(p), comp = _u16(p + 2);
        if (out.add(comp)) pila.add(comp);
        p += 4;
        p += (flag & 1) != 0 ? 4 : 2;
        if ((flag & 8) != 0) {
          p += 2;
        } else if ((flag & 0x40) != 0) {
          p += 4;
        } else if ((flag & 0x80) != 0) {
          p += 8;
        }
        if ((flag & 0x20) == 0) break;
      }
    }
    return out;
  }

  /// File TrueType ridotto: restano solo le forme dei glifi usati (gli altri sono vuoti, i numeri non cambiano).
  Uint8List sottoinsieme(Set<int> usati) {
    final tenuti = _conComponenti(usati);
    final glyf = tabelle['glyf']!.$1;
    final nuovoGlyf = BytesBuilder(copy: false);
    final offsets = <int>[];
    for (var g = 0; g < numeroGlifi; g++) {
      offsets.add(nuovoGlyf.length);
      if (!tenuti.contains(g)) continue;
      final (a, b) = _intervalloGlifo(g);
      if (b > a) {
        nuovoGlyf.add(Uint8List.sublistView(dati, glyf + a, glyf + b));
        while (nuovoGlyf.length % 4 != 0) {
          nuovoGlyf.addByte(0);
        }
      }
    }
    offsets.add(nuovoGlyf.length);
    final loca = ByteData(4 * offsets.length);
    for (var i = 0; i < offsets.length; i++) {
      loca.setUint32(4 * i, offsets[i]);
    }
    final nuove = <String, Uint8List>{};
    for (final tag in const ['head', 'hhea', 'hmtx', 'maxp', 'cvt ', 'fpgm', 'prep', 'OS/2', 'name', 'post']) {
      final t = tabelle[tag];
      if (t == null) continue;
      nuove[tag] = Uint8List.fromList(dati.sublist(t.$1, t.$1 + t.$2));
    }
    // head: loca lunga, checksum da ricalcolare
    final head = nuove['head']!;
    head[50] = 0;
    head[51] = 1;
    head.setRange(8, 12, const [0, 0, 0, 0]);
    // post versione 3 (senza nomi dei glifi)
    final post = nuove['post'];
    if (post != null && post.length >= 32) {
      nuove['post'] = Uint8List.fromList([0, 3, 0, 0, ...post.sublist(4, 32)]);
    }
    nuove['glyf'] = nuovoGlyf.toBytes();
    nuove['loca'] = loca.buffer.asUint8List();
    final tag = nuove.keys.toList()..sort();
    final n = tag.length;
    var es = 0;
    while ((1 << (es + 1)) <= n) {
      es++;
    }
    final out = BytesBuilder(copy: false);
    final intestazione = ByteData(12 + 16 * n);
    intestazione.setUint32(0, 0x00010000);
    intestazione.setUint16(4, n);
    intestazione.setUint16(6, 16 * (1 << es));
    intestazione.setUint16(8, es);
    intestazione.setUint16(10, n * 16 - 16 * (1 << es));
    var pos = 12 + 16 * n;
    final corpi = <Uint8List>[];
    var posHead = 0;
    for (var i = 0; i < n; i++) {
      final d = nuove[tag[i]]!;
      final riempito = Uint8List(((d.length + 3) ~/ 4) * 4)..setRange(0, d.length, d);
      for (var k = 0; k < 4; k++) {
        intestazione.setUint8(12 + 16 * i + k, tag[i].codeUnitAt(k));
      }
      intestazione.setUint32(12 + 16 * i + 4, _somma(riempito));
      intestazione.setUint32(12 + 16 * i + 8, pos);
      intestazione.setUint32(12 + 16 * i + 12, d.length);
      if (tag[i] == 'head') posHead = pos;
      corpi.add(riempito);
      pos += riempito.length;
    }
    out.add(intestazione.buffer.asUint8List());
    for (final c in corpi) {
      out.add(c);
    }
    final file = out.toBytes();
    final totale = _somma(file);
    final aggiustamento = (0xB1B0AFBA - totale) & 0xFFFFFFFF;
    ByteData.sublistView(file).setUint32(posHead + 8, aggiustamento);
    return file;
  }

  static int _somma(Uint8List d) {
    var s = 0;
    for (var i = 0; i + 3 < d.length; i += 4) {
      s = (s + ((d[i] << 24) | (d[i + 1] << 16) | (d[i + 2] << 8) | d[i + 3])) & 0xFFFFFFFF;
    }
    return s;
  }
}

/// Incorpora nel documento il sottoinsieme del font con i caratteri del testo e restituisce il riferimento al font Type0.
PdfRif incorporaFont(PdfDocumento doc, FontTrueType f, String testo, {String? nomeBase}) {
  final glifi = <int, int>{}; // glifo → carattere
  for (final r in testo.runes) {
    final g = f.glifo(r);
    if (g != 0) glifi.putIfAbsent(g, () => r);
  }
  final file = f.sottoinsieme(glifi.keys.toSet());
  final etichetta = String.fromCharCodes(List.generate(6, (i) => 0x41 + math.Random().nextInt(26)));
  final nome = '$etichetta+${nomeBase ?? f.nome}';
  final s = 1000 / f.unitaPerEm;
  final programma = doc.aggiungi(doc.nuovoStream(file, diz: PdfDizionario({'Length1': PdfNumero(file.length)})));
  final descrittore = doc.aggiungi(PdfDizionario({
    'Type': const PdfNome('FontDescriptor'),
    'FontName': PdfNome(nome),
    'Flags': PdfNumero(f.angoloCorsivo != 0 ? 4 | 64 : 4),
    'FontBBox': PdfArray.numeri([for (final v in f.riquadro) (v * s).round()]),
    'ItalicAngle': PdfNumero.reale(f.angoloCorsivo),
    'Ascent': PdfNumero((f.ascendente * s).round()),
    'Descent': PdfNumero((f.discendente * s).round()),
    'CapHeight': PdfNumero((f.altezzaMaiuscole * s).round()),
    'StemV': const PdfNumero(80),
    'FontFile2': programma,
  }));
  final ordinati = glifi.keys.toList()..sort();
  final w = PdfArray();
  for (final g in ordinati) {
    w.add(PdfNumero(g));
    w.add(PdfArray.numeri([f.larghezzaGlifo(g).round()]));
  }
  final cid = doc.aggiungi(PdfDizionario({
    'Type': const PdfNome('Font'),
    'Subtype': const PdfNome('CIDFontType2'),
    'BaseFont': PdfNome(nome),
    'CIDSystemInfo': PdfDizionario({'Registry': PdfStringa.ascii('Adobe'), 'Ordering': PdfStringa.ascii('Identity'), 'Supplement': const PdfNumero(0)}),
    'FontDescriptor': descrittore,
    'W': w,
    'DW': const PdfNumero(1000),
    'CIDToGIDMap': const PdfNome('Identity'),
  }));
  // ToUnicode: per copiare e cercare il testo scritto
  final tu = StringBuffer('/CIDInit /ProcSet findresource begin 12 dict begin begincmap\n'
      '/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n/CMapName /Adobe-Identity-UCS def /CMapType 2 def\n'
      '1 begincodespacerange <0000> <FFFF> endcodespacerange\n');
  for (var i = 0; i < ordinati.length; i += 100) {
    final pezzo = ordinati.sublist(i, math.min(i + 100, ordinati.length));
    tu.write('${pezzo.length} beginbfchar\n');
    for (final g in pezzo) {
      final c = glifi[g]!;
      final u = String.fromCharCode(c).codeUnits.map((x) => x.toRadixString(16).padLeft(4, '0')).join();
      tu.write('<${g.toRadixString(16).padLeft(4, '0')}> <$u>\n');
    }
    tu.write('endbfchar\n');
  }
  tu.write('endcmap CMapName currentdict /CMap defineresource pop end end');
  final toUnicode = doc.aggiungi(doc.nuovoStream(Uint8List.fromList(tu.toString().codeUnits)));
  return doc.aggiungi(PdfDizionario({
    'Type': const PdfNome('Font'),
    'Subtype': const PdfNome('Type0'),
    'BaseFont': PdfNome(nome),
    'Encoding': const PdfNome('Identity-H'),
    'DescendantFonts': PdfArray([cid]),
    'ToUnicode': toUnicode,
  }));
}

/// Testo codificato per un font incorporato con [incorporaFont] (due byte per glifo).
Uint8List codificaIdentita(FontTrueType f, String testo) {
  final b = <int>[];
  for (final r in testo.runes) {
    final g = f.glifo(r);
    b.addAll([g >> 8, g & 0xFF]);
  }
  return Uint8List.fromList(b);
}
