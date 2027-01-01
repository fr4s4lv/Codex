// Esportazione dei PDF in altri formati: Word (.docx), Excel (.xlsx), RTF, HTML, Markdown, testo.
// Il testo si ricostruisce in paragrafi, titoli ed elenchi a partire dalla disposizione dei caratteri.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'annotazioni.dart' show Colore;
import 'documento.dart';
import 'elementi.dart';
import 'filtri.dart';
import 'impaginatore.dart';
import 'modifica_testo.dart';
import 'oggetti.dart';
import 'pagine.dart';
import 'struttura.dart';
import 'testo.dart';

// -----------------------------------------------------------------------------
// PNG

final _crcTab = List<int>.generate(256, (n) {
  var c = n;
  for (var k = 0; k < 8; k++) {
    c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
  }
  return c;
});

int _crc(List<int> d) {
  var c = 0xFFFFFFFF;
  for (final b in d) {
    c = _crcTab[(c ^ b) & 0xFF] ^ (c >> 8);
  }
  return c ^ 0xFFFFFFFF;
}

/// PNG da pixel grigi (1), RGB (3) o RGBA (4 canali).
Uint8List codificaPng(int w, int h, Uint8List px, int canali) {
  final righe = BytesBuilder(copy: false);
  final riga = w * canali;
  for (var y = 0; y < h; y++) {
    righe.addByte(0);
    righe.add(Uint8List.sublistView(px, y * riga, y * riga + riga));
  }
  final out = BytesBuilder(copy: false);
  out.add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  void blocco(String tipo, List<int> dati) {
    final l = dati.length;
    out.add([(l >> 24) & 0xFF, (l >> 16) & 0xFF, (l >> 8) & 0xFF, l & 0xFF]);
    final t = [...ascii.encode(tipo), ...dati];
    out.add(t);
    final c = _crc(t);
    out.add([(c >> 24) & 0xFF, (c >> 16) & 0xFF, (c >> 8) & 0xFF, c & 0xFF]);
  }

  final tipoColore = switch (canali) { 1 => 0, 3 => 2, _ => 6 };
  blocco('IHDR', [(w >> 24) & 0xFF, (w >> 16) & 0xFF, (w >> 8) & 0xFF, w & 0xFF, (h >> 24) & 0xFF, (h >> 16) & 0xFF, (h >> 8) & 0xFF, h & 0xFF, 8, tipoColore, 0, 0, 0]);
  blocco('IDAT', deflate(righe.toBytes(), livello: 6));
  blocco('IEND', const []);
  return out.toBytes();
}

/// Immagine di un XObject come file (JPEG così com'è, oppure PNG): (byte, estensione, larghezza, altezza).
(Uint8List, String, int, int)? immagineComeFile(PdfDocumento d, PdfStream s) {
  final diz = s.dizionario;
  final w = d.risolvi(diz['Width']).intero ?? 0, h = d.risolvi(diz['Height']).intero ?? 0;
  if (w <= 0 || h <= 0) return null;
  final dec = d.datiStreamImmagine(s);
  final cs = d.risolvi(diz['ColorSpace']);
  String? nomeCs = cs is PdfNome ? cs.nome : (cs is PdfArray && cs.length > 0 ? d.risolvi(cs[0]).nomeStr : null);
  if (nomeCs == 'ICCBased' && cs is PdfArray && cs.length > 1) {
    final icc = d.risolvi(cs[1]);
    final n = icc is PdfStream ? d.risolvi(icc.dizionario['N']).intero : null;
    nomeCs = switch (n) { 1 => 'DeviceGray', 4 => 'DeviceCMYK', _ => 'DeviceRGB' };
  }
  if (dec.filtroRimasto == 'DCTDecode') {
    if (nomeCs == 'DeviceCMYK') return null; // i JPEG CMYK non si aprono ovunque
    return (dec.dati, 'jpg', w, h);
  }
  if (dec.filtroRimasto != null) return null;
  final bpc = d.risolvi(diz['BitsPerComponent']).intero ?? 8;
  final px = dec.dati;
  if (nomeCs == 'Indexed' && cs is PdfArray && cs.length >= 4 && bpc <= 8) {
    final base = d.risolvi(cs[1]);
    final nb = base is PdfNome && base.nome == 'DeviceGray' ? 1 : (base is PdfNome && base.nome == 'DeviceCMYK' ? 4 : 3);
    final tab = d.risolvi(cs[3]);
    final pal = tab is PdfStringa ? tab.byte : (tab is PdfStream ? d.datiStream(tab) : Uint8List(0));
    final out = Uint8List(w * h * 3);
    final perRiga = (w * bpc + 7) ~/ 8;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final bit = x * bpc;
        final byte = y * perRiga + (bit >> 3);
        if (byte >= px.length) break;
        final i = (px[byte] >> (8 - bpc - (bit & 7))) & ((1 << bpc) - 1);
        final o = (y * w + x) * 3;
        final p = i * nb;
        if (p + nb > pal.length) continue;
        if (nb == 1) {
          out[o] = out[o + 1] = out[o + 2] = pal[p];
        } else if (nb == 3) {
          out[o] = pal[p];
          out[o + 1] = pal[p + 1];
          out[o + 2] = pal[p + 2];
        } else {
          final k = pal[p + 3];
          out[o] = 255 - math.min(255, pal[p] + k);
          out[o + 1] = 255 - math.min(255, pal[p + 1] + k);
          out[o + 2] = 255 - math.min(255, pal[p + 2] + k);
        }
      }
    }
    return (codificaPng(w, h, out, 3), 'png', w, h);
  }
  if (bpc == 1 && (nomeCs == null || nomeCs == 'DeviceGray')) {
    final perRiga = (w + 7) ~/ 8;
    final inverti = d.risolvi(diz['ImageMask']).booleano == true;
    final out = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final b = y * perRiga + (x >> 3);
        if (b >= px.length) break;
        final on = (px[b] >> (7 - (x & 7))) & 1;
        out[y * w + x] = (on == 1) != inverti ? 255 : 0;
      }
    }
    return (codificaPng(w, h, out, 1), 'png', w, h);
  }
  if (bpc != 8) return null;
  final comp = switch (nomeCs) { 'DeviceGray' || 'CalGray' => 1, 'DeviceCMYK' => 4, _ => 3 };
  if (px.length < w * h * comp) return null;
  if (comp == 4) {
    final out = Uint8List(w * h * 3);
    for (var k = 0; k < w * h; k++) {
      final kk = px[k * 4 + 3];
      out[k * 3] = 255 - math.min(255, px[k * 4] + kk);
      out[k * 3 + 1] = 255 - math.min(255, px[k * 4 + 1] + kk);
      out[k * 3 + 2] = 255 - math.min(255, px[k * 4 + 2] + kk);
    }
    return (codificaPng(w, h, out, 3), 'png', w, h);
  }
  return (codificaPng(w, h, Uint8List.sublistView(px, 0, w * h * comp), comp), 'png', w, h);
}

// -----------------------------------------------------------------------------
// Ricostruzione della struttura

class ImmagineEsportata {
  final Uint8List dati;
  final String estensione;
  final int larghezzaPx, altezzaPx;
  final double larghezza, altezza; // punti sulla pagina
  ImmagineEsportata(this.dati, this.estensione, this.larghezzaPx, this.altezzaPx, this.larghezza, this.altezza);
}

/// Blocco "immagine" per l'esportazione (con le misure sulla pagina).
class BloccoImmagineEsportata extends Blocco {
  final ImmagineEsportata immagine;
  BloccoImmagineEsportata(this.immagine);
}

class DocumentoStrutturato {
  final List<Blocco> blocchi;
  final double larghezzaPagina, altezzaPagina;
  final String titolo;
  DocumentoStrutturato(this.blocchi, this.larghezzaPagina, this.altezzaPagina, this.titolo);
}

final _soloSegno = RegExp(r'^([•·▪◦‣○●■□➢➤►–—\-*]|\(?\d{1,3}[.)]|\(?[a-zA-Z][.)])$');
final _segnoElenco = RegExp(r'^([•·▪◦‣○●■□➢➤►–—\-*]|\(?\d{1,3}[.)]|\(?[a-zA-Z][.)])\s+');

DocumentoStrutturato strutturaDocumento(PdfDocumento d, List<TestoPagina> testi, {bool immagini = true, bool interruzioni = true, int? pagina}) {
  final pg = d.pagine();
  // corpo del testo: la dimensione più frequente
  final conteggio = <int, int>{};
  for (final t in testi) {
    for (final g in t.glifi) {
      if (g.invisibile && testi.length > 1) continue;
      final k = (g.dimensione * 2).round();
      conteggio[k] = (conteggio[k] ?? 0) + 1;
    }
  }
  final corpo = conteggio.isEmpty ? 11.0 : conteggio.entries.reduce((a, b) => a.value >= b.value ? a : b).key / 2;
  final blocchi = <Blocco>[];
  final da = pagina ?? 0, a = pagina == null ? math.min(pg.length, testi.length) : pagina + 1;
  for (var p = da; p < a; p++) {
    final pagina0 = pg[p];
    final larg = pagina0.larghezza;
    final voci = <(double, double, double, Blocco)>[]; // (alto, sinistra, larghezza, blocco)
    final bt = blocchiTesto(testi[p], p);
    final usati = <int>{};
    for (var i = 0; i < bt.length; i++) {
      if (usati.contains(i)) continue;
      final b = bt[i];
      // segno d'elenco separato dal suo testo (spazio grande dopo il punto elenco)
      final solo = b.testo.trim();
      if (_soloSegno.hasMatch(solo)) {
        int? k;
        for (var j = 0; j < bt.length; j++) {
          if (j == i || usati.contains(j)) continue;
          final o = bt[j].riquadro;
          final dy = (o.y1 - b.riquadro.y1).abs();
          if (dy < b.riquadro.altezza && o.x0 >= b.riquadro.x1 - 1 && o.x0 - b.riquadro.x1 < 48) {
            if (k == null || o.x0 < bt[k].riquadro.x0) k = j;
          }
        }
        if (k != null) {
          usati.add(k);
          final par = _paragrafo(bt[k], corpo);
          if (par != null) {
            final segno = RegExp(r'^\d').hasMatch(solo) || RegExp(r'^\(?[a-zA-Z][.)]$').hasMatch(solo) ? solo : '•';
            voci.add((b.riquadro.y1, b.riquadro.x0, bt[k].riquadro.x1 - b.riquadro.x0,
                Paragrafo(par.segmenti, allineamento: Allineamento.sinistra, segno: segno)));
          }
          continue;
        }
      }
      final pars = _paragrafi(b, corpo);
      for (var k = 0; k < pars.length; k++) {
        // stessa posizione con un piccolo scarto, così l'ordine resta quello del blocco
        voci.add((b.riquadro.y1 - k * 0.01, b.riquadro.x0, b.riquadro.larghezza, pars[k]));
      }
    }
    if (immagini) {
      try {
        final xo = d.dizionario(pagina0.risorse['XObject']);
        for (final e in d.elementi(p).where((e) => e.tipo == TipoElemento.immagine)) {
          final s = d.risolvi(xo?[e.nomeRisorsa ?? '']);
          if (s is! PdfStream) continue;
          final r = e.riquadro;
          if (r.larghezza < 12 || r.altezza < 12) continue;
          final f = immagineComeFile(d, s);
          if (f == null) continue;
          voci.add((r.y1, r.x0, r.larghezza, BloccoImmagineEsportata(ImmagineEsportata(f.$1, f.$2, f.$3, f.$4, r.larghezza, r.altezza))));
        }
      } catch (_) {}
    }
    // ordine di lettura: blocchi a tutta larghezza separano le zone; nelle zone prima la colonna sinistra
    voci.sort((x, y) => y.$1.compareTo(x.$1));
    final sinistra = <(double, double, double, Blocco)>[], destra = <(double, double, double, Blocco)>[];
    void svuota() {
      blocchi.addAll(sinistra.map((v) => v.$4));
      blocchi.addAll(destra.map((v) => v.$4));
      sinistra.clear();
      destra.clear();
    }

    final meta = pagina0.cropBox.x0 + larg / 2;
    for (final v in voci) {
      final stretto = v.$3 < larg * 0.48;
      if (!stretto) {
        svuota();
        blocchi.add(v.$4);
      } else if (v.$2 + v.$3 / 2 < meta) {
        sinistra.add(v);
      } else {
        destra.add(v);
      }
    }
    svuota();
    if (interruzioni && p < a - 1) blocchi.add(InterruzionePagina());
  }
  final primo = pg.isEmpty ? null : pg[da];
  return DocumentoStrutturato(blocchi, primo?.larghezza ?? 595, primo?.altezza ?? 842, d.proprieta()['Title'] ?? '');
}

/// Un blocco con più voci d'elenco di seguito (righe che iniziano con un punto elenco) diventa più paragrafi.
List<Paragrafo> _paragrafi(BloccoTesto b, double corpo) {
  final tagli = [0, for (final m in RegExp(r'\s(?=[•·▪◦‣○●■□➢➤►]\s)').allMatches(b.testo)) m.end, b.testo.length];
  final out = <Paragrafo>[];
  for (var i = 0; i + 1 < tagli.length; i++) {
    final p = _paragrafo(b, corpo, tagli[i], tagli[i + 1]);
    if (p != null) out.add(p);
  }
  return out;
}

Paragrafo? _paragrafo(BloccoTesto b, double corpo, [int da = 0, int? a]) {
  final fine = a ?? b.testo.length;
  var testo = b.testo.substring(da, fine);
  if (testo.trim().isEmpty) return null;
  var stili = b.stili.length >= fine ? b.stili.sublist(da, fine) : (b.stili.length > da ? b.stili.sublist(da) : <StileCarattere>[]);
  final spazi = testo.length - testo.trimLeft().length;
  if (spazi > 0) {
    testo = testo.substring(spazi);
    stili = stili.length >= spazi ? stili.sublist(spazi) : stili;
  }
  testo = testo.trimRight();
  String? segno;
  final m = _segnoElenco.firstMatch(testo);
  if (m != null && testo.length > m.end) {
    segno = m.group(1)!;
    if (RegExp(r'^[•·▪◦‣○●■□➢➤►–—\-*]$').hasMatch(segno)) segno = '•';
    testo = testo.substring(m.end);
    stili = stili.length >= m.end ? stili.sublist(m.end) : stili;
  }
  final segmenti = <Segmento>[];
  var inizio = 0;
  StileCarattere? corrente;
  void chiudi(int fine) {
    if (fine <= inizio) return;
    final s = corrente ?? const StileCarattere();
    segmenti.add(Segmento(testo.substring(inizio, fine),
        grassetto: s.grassetto, corsivo: s.corsivo, dimensione: (s.dimensione * 2).round() / 2, colore: s.colore.argb == Colore.nero.argb ? null : s.colore, famiglia: s.famiglia));
    inizio = fine;
  }

  for (var i = 0; i < testo.length; i++) {
    final s = i < stili.length ? stili[i] : corrente;
    if (corrente != null && s != null && !(s.grassetto == corrente.grassetto && s.corsivo == corrente.corsivo && (s.dimensione - corrente.dimensione).abs() < 0.3 && s.colore.argb == corrente.colore.argb)) {
      chiudi(i);
    }
    corrente = s ?? corrente;
  }
  chiudi(testo.length);
  // titoli: testo più grande del corpo, oppure breve e tutto in grassetto
  final dim = stili.isEmpty ? corpo : stili.map((s) => s.dimensione).reduce(math.max);
  final tuttoGrassetto = segmenti.every((s) => s.grassetto);
  var titolo = 0;
  final breve = testo.length < 140 && b.righe.length <= 3;
  if (breve && segno == null) {
    final r = dim / corpo;
    if (r >= 1.7) {
      titolo = 1;
    } else if (r >= 1.35) {
      titolo = 2;
    } else if (r >= 1.15) {
      titolo = 3;
    } else if (tuttoGrassetto && testo.length < 90 && !testo.trimRight().endsWith('.')) {
      titolo = 4;
    }
  }
  return Paragrafo(segmenti, allineamento: b.allineamento, titolo: titolo, segno: segno, livello: 0);
}

// -----------------------------------------------------------------------------
// Testo, Markdown, HTML, RTF

String comeTesto(DocumentoStrutturato s) {
  final b = StringBuffer();
  for (final x in s.blocchi) {
    if (x is Paragrafo) {
      final t = x.segmenti.map((e) => e.testo).join();
      b.writeln(x.segno == null ? t : '${x.segno} $t');
      b.writeln();
    } else if (x is InterruzionePagina) {
      b.writeln('\f');
    }
  }
  return b.toString();
}

String _md(String t) => t.replaceAllMapped(RegExp(r'([\\`*_\[\]#<>|])'), (m) => '\\${m.group(1)}');

String comeMarkdown(DocumentoStrutturato s) {
  final b = StringBuffer();
  var n = 0;
  for (final x in s.blocchi) {
    if (x is Paragrafo) {
      final t = StringBuffer();
      for (final seg in x.segmenti) {
        var v = _md(seg.testo);
        if (x.titolo == 0 && v.trim().isNotEmpty) {
          final spazioPrima = v.startsWith(' ') ? ' ' : '', spazioDopo = v.endsWith(' ') ? ' ' : '';
          v = v.trim();
          if (seg.grassetto && seg.corsivo) {
            v = '***$v***';
          } else if (seg.grassetto) {
            v = '**$v**';
          } else if (seg.corsivo) {
            v = '*$v*';
          }
          v = '$spazioPrima$v$spazioDopo';
        }
        t.write(v);
      }
      if (x.titolo > 0) {
        b.writeln('${'#' * x.titolo} ${t.toString().trim()}');
      } else if (x.segno != null) {
        b.writeln(x.segno == '•' ? '- ${t.toString().trim()}' : '${x.segno!.replaceAll(RegExp(r'[()]'), '').replaceAll(')', '.')} ${t.toString().trim()}');
      } else {
        b.writeln(t.toString().trim());
      }
      b.writeln();
    } else if (x is BloccoImmagineEsportata) {
      n++;
      final mime = x.immagine.estensione == 'jpg' ? 'image/jpeg' : 'image/png';
      b.writeln('![Immagine $n](data:$mime;base64,${base64Encode(x.immagine.dati)})');
      b.writeln();
    } else if (x is InterruzionePagina) {
      b.writeln('---');
      b.writeln();
    }
  }
  return b.toString();
}

String _html(String t) => const HtmlEscape(HtmlEscapeMode.element).convert(t);

String _coloreCss(Colore c) => '#${(c.argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

String comeHtml(DocumentoStrutturato s) {
  final b = StringBuffer('<!DOCTYPE html>\n<html lang="it">\n<head>\n<meta charset="utf-8">\n<title>${_html(s.titolo)}</title>\n'
      '<style>body{font-family:Georgia,serif;max-width:46em;margin:2em auto;padding:0 1em;line-height:1.5}'
      'img{max-width:100%;height:auto}.pagina{border:0;border-top:1px dashed #bbb;margin:2em 0}</style>\n</head>\n<body>\n');
  var elenco = false;
  for (final x in s.blocchi) {
    final inElenco = x is Paragrafo && x.segno != null;
    if (elenco && !inElenco) {
      b.writeln('</ul>');
      elenco = false;
    }
    if (x is Paragrafo) {
      final t = StringBuffer();
      for (final seg in x.segmenti) {
        var v = _html(seg.testo);
        if (seg.colore != null) v = '<span style="color:${_coloreCss(seg.colore!)}">$v</span>';
        if (seg.corsivo) v = '<em>$v</em>';
        if (seg.grassetto && x.titolo == 0) v = '<strong>$v</strong>';
        t.write(v);
      }
      final al = switch (x.allineamento) { Allineamento.centro => ' style="text-align:center"', Allineamento.destra => ' style="text-align:right"', Allineamento.giustificato => ' style="text-align:justify"', _ => '' };
      if (x.titolo > 0) {
        b.writeln('<h${x.titolo}$al>$t</h${x.titolo}>');
      } else if (inElenco) {
        if (!elenco) {
          b.writeln('<ul>');
          elenco = true;
        }
        b.writeln(x.segno == '•' ? '<li>$t</li>' : '<li style="list-style:none">${_html(x.segno!)} $t</li>');
      } else {
        b.writeln('<p$al>$t</p>');
      }
    } else if (x is BloccoImmagineEsportata) {
      final mime = x.immagine.estensione == 'jpg' ? 'image/jpeg' : 'image/png';
      b.writeln('<p style="text-align:center"><img alt="" width="${(x.immagine.larghezza * 4 / 3).round()}" src="data:$mime;base64,${base64Encode(x.immagine.dati)}"></p>');
    } else if (x is InterruzionePagina) {
      b.writeln('<hr class="pagina">');
    }
  }
  if (elenco) b.writeln('</ul>');
  b.write('</body>\n</html>\n');
  return b.toString();
}

String _rtf(String t) {
  final b = StringBuffer();
  for (final r in t.runes) {
    if (r == 0x5C || r == 0x7B || r == 0x7D) {
      b.write('\\${String.fromCharCode(r)}');
    } else if (r < 0x80) {
      b.writeCharCode(r);
    } else if (r <= 0xFFFF) {
      b.write('\\u${r.toSigned(16)}?');
    } else {
      final v = r - 0x10000;
      b.write('\\u${(0xD800 + (v >> 10)).toSigned(16)}?\\u${(0xDC00 + (v & 0x3FF)).toSigned(16)}?');
    }
  }
  return b.toString();
}

String comeRtf(DocumentoStrutturato s) {
  final colori = <int>[0xFF000000];
  for (final x in s.blocchi.whereType<Paragrafo>()) {
    for (final seg in x.segmenti) {
      if (seg.colore != null && !colori.contains(seg.colore!.argb)) colori.add(seg.colore!.argb);
    }
  }
  final b = StringBuffer('{\\rtf1\\ansi\\ansicpg1252\\deff0{\\fonttbl{\\f0\\froman Times New Roman;}{\\f1\\fswiss Arial;}{\\f2\\fmodern Courier New;}}\n{\\colortbl;');
  for (final c in colori) {
    b.write('\\red${(c >> 16) & 0xFF}\\green${(c >> 8) & 0xFF}\\blue${c & 0xFF};');
  }
  b.write('}\n\\paperw${(s.larghezzaPagina * 20).round()}\\paperh${(s.altezzaPagina * 20).round()}\\margl1134\\margr1134\\margt1134\\margb1134\n');
  for (final x in s.blocchi) {
    if (x is Paragrafo) {
      final al = switch (x.allineamento) { Allineamento.centro => '\\qc', Allineamento.destra => '\\qr', Allineamento.giustificato => '\\qj', _ => '\\ql' };
      b.write('\\pard$al\\sa120');
      if (x.segno != null) b.write('\\fi-284\\li567 ${_rtf(x.segno!)}\\tab ');
      for (final seg in x.segmenti) {
        final f = seg.famiglia == 'Courier' ? 2 : (seg.famiglia == 'Helvetica' ? 1 : 0);
        final dim = ((seg.dimensione ?? 11) * 2).round();
        final col = seg.colore == null ? 1 : colori.indexOf(seg.colore!.argb) + 1;
        b.write('{\\f$f\\fs$dim\\cf$col${seg.grassetto || x.titolo > 0 ? '\\b' : ''}${seg.corsivo ? '\\i' : ''} ${_rtf(seg.testo)}}');
      }
      b.write('\\par\n');
    } else if (x is BloccoImmagineEsportata) {
      final i = x.immagine;
      final tipo = i.estensione == 'jpg' ? '\\jpegblip' : '\\pngblip';
      b.write('\\pard\\qc{\\pict$tipo\\picw${i.larghezzaPx}\\pich${i.altezzaPx}\\picwgoal${(i.larghezza * 20).round()}\\pichgoal${(i.altezza * 20).round()}\n');
      final hex = StringBuffer();
      for (var k = 0; k < i.dati.length; k++) {
        hex.write(i.dati[k].toRadixString(16).padLeft(2, '0'));
        if (k % 64 == 63) hex.write('\n');
      }
      b.write(hex);
      b.write('}\\par\n');
    } else if (x is InterruzionePagina) {
      b.write('\\page\n');
    }
  }
  b.write('}');
  return b.toString();
}

// -----------------------------------------------------------------------------
// Word (.docx)

String _x(String t) => t.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;').replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');

Uint8List comeDocx(DocumentoStrutturato s) {
  final z = Archive();
  void file(String nome, String testo) {
    final b = utf8.encode(testo);
    z.addFile(ArchiveFile(nome, b.length, b));
  }

  final media = <(String, Uint8List)>[];
  final corpo = StringBuffer();
  var idDisegno = 1;
  for (final x in s.blocchi) {
    if (x is Paragrafo) {
      final stile = x.titolo > 0 ? '<w:pStyle w:val="Titolo${x.titolo}"/>' : (x.segno != null ? '<w:pStyle w:val="Elenco"/>' : '');
      final jc = switch (x.allineamento) { Allineamento.centro => 'center', Allineamento.destra => 'right', Allineamento.giustificato => 'both', _ => '' };
      corpo.write('<w:p><w:pPr>$stile${jc.isEmpty ? '' : '<w:jc w:val="$jc"/>'}</w:pPr>');
      if (x.segno != null) corpo.write('<w:r><w:t xml:space="preserve">${_x(x.segno!)}</w:t></w:r><w:r><w:tab/></w:r>');
      for (final seg in x.segmenti) {
        final rpr = StringBuffer();
        if (seg.famiglia == 'Courier') rpr.write('<w:rFonts w:ascii="Courier New" w:hAnsi="Courier New" w:cs="Courier New"/>');
        if (seg.famiglia == 'Helvetica') rpr.write('<w:rFonts w:ascii="Arial" w:hAnsi="Arial" w:cs="Arial"/>');
        if (seg.grassetto && x.titolo == 0) rpr.write('<w:b/>');
        if (seg.corsivo) rpr.write('<w:i/>');
        if (seg.colore != null) rpr.write('<w:color w:val="${(seg.colore!.argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}"/>');
        if (x.titolo == 0 && seg.dimensione != null) rpr.write('<w:sz w:val="${(seg.dimensione! * 2).round()}"/>');
        corpo.write('<w:r>${rpr.isEmpty ? '' : '<w:rPr>$rpr</w:rPr>'}<w:t xml:space="preserve">${_x(seg.testo)}</w:t></w:r>');
      }
      corpo.write('</w:p>');
    } else if (x is BloccoImmagineEsportata) {
      final i = x.immagine;
      final nome = 'immagine${media.length + 1}.${i.estensione}';
      media.add((nome, i.dati));
      final rid = 'rImg${media.length}';
      final massima = s.larghezzaPagina - 113;
      var w = i.larghezza, h = i.altezza;
      if (w > massima) {
        h = h * massima / w;
        w = massima;
      }
      final cx = (w * 12700).round(), cy = (h * 12700).round();
      final id = idDisegno++;
      corpo.write('<w:p><w:pPr><w:jc w:val="center"/></w:pPr><w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0">'
          '<wp:extent cx="$cx" cy="$cy"/><wp:docPr id="$id" name="Immagine $id"/>'
          '<wp:cNvGraphicFramePr><a:graphicFrameLocks xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" noChangeAspect="1"/></wp:cNvGraphicFramePr>'
          '<a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">'
          '<pic:pic xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:nvPicPr><pic:cNvPr id="$id" name="$nome"/><pic:cNvPicPr/></pic:nvPicPr>'
          '<pic:blipFill><a:blip r:embed="$rid"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>'
          '<pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="$cx" cy="$cy"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic>'
          '</a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>');
    } else if (x is Tabella) {
      corpo.write('<w:tbl><w:tblPr><w:tblStyle w:val="Tabella"/><w:tblW w:w="5000" w:type="pct"/></w:tblPr>');
      for (final riga in x.righe) {
        corpo.write('<w:tr>');
        for (final cella in riga) {
          corpo.write('<w:tc><w:tcPr><w:tcW w:w="0" w:type="auto"/></w:tcPr>');
          if (cella.isEmpty) corpo.write('<w:p/>');
          for (final p in cella) {
            corpo.write('<w:p>${p.segmenti.map((e) => '<w:r>${e.grassetto ? '<w:rPr><w:b/></w:rPr>' : ''}<w:t xml:space="preserve">${_x(e.testo)}</w:t></w:r>').join()}</w:p>');
          }
          corpo.write('</w:tc>');
        }
        corpo.write('</w:tr>');
      }
      corpo.write('</w:tbl>');
    } else if (x is InterruzionePagina) {
      corpo.write('<w:p><w:r><w:br w:type="page"/></w:r></w:p>');
    }
  }
  final wTw = (s.larghezzaPagina * 20).round(), hTw = (s.altezzaPagina * 20).round();
  final orient = wTw > hTw ? ' w:orient="landscape"' : '';
  file('word/document.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
      'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing"><w:body>$corpo'
      '<w:sectPr><w:pgSz w:w="$wTw" w:h="$hTw"$orient/><w:pgMar w:top="1134" w:right="1134" w:bottom="1134" w:left="1134" w:header="567" w:footer="567" w:gutter="0"/></w:sectPr></w:body></w:document>');
  String titolo(int n, int dim) => '<w:style w:type="paragraph" w:styleId="Titolo$n"><w:name w:val="heading $n"/><w:basedOn w:val="Normale"/><w:next w:val="Normale"/><w:qFormat/>'
      '<w:pPr><w:keepNext/><w:spacing w:before="${n <= 2 ? 360 : 240}" w:after="120"/><w:outlineLvl w:val="${n - 1}"/></w:pPr><w:rPr><w:b/><w:sz w:val="$dim"/></w:rPr></w:style>';
  file('word/styles.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Times New Roman" w:hAnsi="Times New Roman" w:cs="Times New Roman"/><w:sz w:val="22"/><w:lang w:val="it-IT"/></w:rPr></w:rPrDefault>'
      '<w:pPrDefault><w:pPr><w:spacing w:after="120" w:line="264" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>'
      '<w:style w:type="paragraph" w:default="1" w:styleId="Normale"><w:name w:val="Normal"/><w:qFormat/></w:style>'
      '${titolo(1, 40)}${titolo(2, 32)}${titolo(3, 28)}${titolo(4, 24)}${titolo(5, 22)}${titolo(6, 22)}'
      '<w:style w:type="paragraph" w:styleId="Elenco"><w:name w:val="List Paragraph"/><w:basedOn w:val="Normale"/><w:pPr><w:tabs><w:tab w:val="left" w:pos="567"/></w:tabs><w:ind w:left="567" w:hanging="283"/><w:spacing w:after="60"/></w:pPr></w:style>'
      '<w:style w:type="table" w:styleId="Tabella"><w:name w:val="Table Grid"/><w:tblPr><w:tblBorders><w:top w:val="single" w:sz="4" w:space="0" w:color="auto"/><w:left w:val="single" w:sz="4" w:space="0" w:color="auto"/>'
      '<w:bottom w:val="single" w:sz="4" w:space="0" w:color="auto"/><w:right w:val="single" w:sz="4" w:space="0" w:color="auto"/><w:insideH w:val="single" w:sz="4" w:space="0" w:color="auto"/><w:insideV w:val="single" w:sz="4" w:space="0" w:color="auto"/></w:tblBorders></w:tblPr></w:style>'
      '</w:styles>');
  final rel = StringBuffer('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rStili" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>');
  for (var i = 0; i < media.length; i++) {
    rel.write('<Relationship Id="rImg${i + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/${media[i].$1}"/>');
    z.addFile(ArchiveFile('word/media/${media[i].$1}', media[i].$2.length, media[i].$2));
  }
  rel.write('</Relationships>');
  file('word/_rels/document.xml.rels', rel.toString());
  file('_rels/.rels',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/></Relationships>');
  file('docProps/core.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/">'
      '<dc:title>${_x(s.titolo)}</dc:title><dc:creator>Codex</dc:creator></cp:coreProperties>');
  file('[Content_Types].xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/>'
      '<Default Extension="png" ContentType="image/png"/><Default Extension="jpg" ContentType="image/jpeg"/>'
      '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
      '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
      '<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/></Types>');
  return Uint8List.fromList(ZipEncoder().encode(z)!);
}

// -----------------------------------------------------------------------------
// Tabelle per Excel (.xlsx)

/// Righe e colonne ricavate dalla disposizione del testo della pagina.
List<List<String>> tabellaDaPagina(TestoPagina t) {
  final righe = <List<(double, double, String)>>[]; // celle: (x0, x1, testo)
  for (final r in t.righe) {
    if (r.glifi.isEmpty) continue;
    final celle = <(double, double, String)>[];
    var b = StringBuffer();
    double? x0, x1;
    double? fineScorsa;
    for (final gi in r.glifi) {
      final g = t.glifi[gi];
      final q = g.riquadro;
      final spazio = fineScorsa == null ? 0.0 : q.x0 - fineScorsa;
      if (fineScorsa != null && spazio > g.dimensione * 1.2) {
        celle.add((x0!, x1!, b.toString().trim()));
        b = StringBuffer();
        x0 = null;
      } else if (fineScorsa != null && spazio > g.dimensione * 0.15 && !b.toString().endsWith(' ')) {
        b.write(' ');
      }
      x0 ??= q.x0;
      x1 = q.x1;
      b.write(g.testo);
      fineScorsa = q.x1;
    }
    if (x0 != null) celle.add((x0, x1!, b.toString().trim()));
    righe.add(celle);
  }
  // colonne: inizi delle celle raggruppati
  final inizi = <double>[for (final r in righe) for (final c in r) c.$1]..sort();
  final colonne = <double>[];
  for (final x in inizi) {
    if (colonne.isEmpty || x - colonne.last > 14) colonne.add(x);
  }
  int colonnaDi(double x) {
    var migliore = 0;
    for (var i = 0; i < colonne.length; i++) {
      if (colonne[i] <= x + 7) migliore = i;
    }
    return migliore;
  }

  return [
    for (final r in righe)
      () {
        final out = List<String>.filled(math.max(1, colonne.length), '');
        for (final c in r) {
          final k = colonnaDi(c.$1);
          out[k] = out[k].isEmpty ? c.$3 : '${out[k]} ${c.$3}';
        }
        while (out.length > 1 && out.last.isEmpty) {
          out.removeLast();
        }
        return out;
      }(),
  ];
}

/// Numero scritto all'italiana (1.234,56) o all'inglese (1,234.56); null se non è un numero.
double? numeroDaTesto(String s) {
  var t = s.trim().replaceAll(RegExp(r'^[€$£]\s*|\s*[€$£]$'), '').replaceAll(' ', '').replaceAll('\u00A0', '');
  if (!RegExp(r'^[-+]?[\d.,]+$').hasMatch(t) || !RegExp(r'\d').hasMatch(t)) return null;
  final virgola = t.lastIndexOf(','), punto = t.lastIndexOf('.');
  if (virgola > punto) {
    t = t.replaceAll('.', '').replaceAll(',', '.');
  } else if (punto > virgola && virgola >= 0) {
    t = t.replaceAll(',', '');
  } else if (punto >= 0 && RegExp(r'^\d{1,3}(\.\d{3})+$').hasMatch(t.replaceAll(RegExp(r'^[-+]'), ''))) {
    t = t.replaceAll('.', ''); // 1.234 = milleduecento…
  }
  return double.tryParse(t);
}

String _colonna(int i) {
  var n = i + 1;
  final b = StringBuffer();
  while (n > 0) {
    final r = (n - 1) % 26;
    b.write(String.fromCharCode(65 + r));
    n = (n - 1) ~/ 26;
  }
  return b.toString().split('').reversed.join();
}

/// Cartella di lavoro: un foglio per ogni tabella (es. una per pagina).
Uint8List comeXlsx(List<(String, List<List<String>>)> fogli) {
  final z = Archive();
  void file(String nome, String testo) {
    final b = utf8.encode(testo);
    z.addFile(ArchiveFile(nome, b.length, b));
  }

  final wb = StringBuffer('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>');
  final rels = StringBuffer('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">');
  final tipi = StringBuffer();
  final usati = <String>{};
  for (var i = 0; i < fogli.length; i++) {
    var nome = fogli[i].$1.replaceAll(RegExp(r'[\[\]:*?/\\]'), ' ');
    if (nome.length > 31) nome = nome.substring(0, 31);
    while (usati.contains(nome)) {
      nome = '${nome.substring(0, math.min(nome.length, 28))} ${i + 1}';
    }
    usati.add(nome);
    wb.write('<sheet name="${_x(nome)}" sheetId="${i + 1}" r:id="rF${i + 1}"/>');
    rels.write('<Relationship Id="rF${i + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/foglio${i + 1}.xml"/>');
    tipi.write('<Override PartName="/xl/worksheets/foglio${i + 1}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>');
    final righe = fogli[i].$2;
    final larghezze = <int, int>{};
    for (final r in righe) {
      for (var c = 0; c < r.length; c++) {
        larghezze[c] = math.max(larghezze[c] ?? 6, math.min(60, r[c].length + 2));
      }
    }
    final f = StringBuffer('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">');
    if (larghezze.isNotEmpty) {
      f.write('<cols>');
      for (final e in larghezze.entries) {
        f.write('<col min="${e.key + 1}" max="${e.key + 1}" width="${e.value}" customWidth="1"/>');
      }
      f.write('</cols>');
    }
    f.write('<sheetData>');
    for (var r = 0; r < righe.length; r++) {
      f.write('<row r="${r + 1}">');
      for (var c = 0; c < righe[r].length; c++) {
        final v = righe[r][c];
        if (v.isEmpty) continue;
        final rif = '${_colonna(c)}${r + 1}';
        final n = numeroDaTesto(v);
        if (n != null) {
          f.write('<c r="$rif"><v>$n</v></c>');
        } else {
          f.write('<c r="$rif" t="inlineStr"><is><t xml:space="preserve">${_x(v)}</t></is></c>');
        }
      }
      f.write('</row>');
    }
    f.write('</sheetData></worksheet>');
    file('xl/worksheets/foglio${i + 1}.xml', f.toString());
  }
  wb.write('</sheets></workbook>');
  rels.write('<Relationship Id="rStili" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>');
  file('xl/workbook.xml', wb.toString());
  file('xl/_rels/workbook.xml.rels', rels.toString());
  file('xl/styles.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><fonts count="1"><font><sz val="11"/><name val="Calibri"/></font></fonts>'
      '<fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills><borders count="1"><border/></borders>'
      '<cellStyleXfs count="1"><xf/></cellStyleXfs><cellXfs count="1"><xf/></cellXfs></styleSheet>');
  file('_rels/.rels',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>');
  file('[Content_Types].xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
      '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>$tipi</Types>');
  return Uint8List.fromList(ZipEncoder().encode(z)!);
}
