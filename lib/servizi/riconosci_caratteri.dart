import 'dart:math' show Rectangle;
import 'dart:io' show gzip;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';

/// Un carattere dell'archivio delle impronte.
class Impronta {
  final String famiglia;
  final int peso, categoria;
  final bool corsivo;

  /// Per ogni lettera campione: null se manca, altrimenti (rapporto, altezza relativa, griglia 12×12 a 16 toni).
  final List<(int, int, Uint8List)?> lettere;
  Impronta(this.famiglia, this.peso, this.corsivo, this.categoria, this.lettere);

  String get stile => [if (peso >= 600) 'Bold' else if (peso <= 300) 'Light' else 'Regular', if (corsivo) 'Italic'].join(' ');
  String get categoriaLeggibile => const ['senza grazie', 'con grazie', 'decorativo', 'calligrafico', 'a spaziatura fissa'][categoria.clamp(0, 4)];
}

class Somiglianza {
  final Impronta impronta;
  final double punteggio; // 0–100
  final int lettere; // quante lettere confrontate
  Somiglianza(this.impronta, this.punteggio, this.lettere);
}

/// Riconoscimento del carattere dalla forma delle lettere (scansioni, immagini): confronto con l'archivio
/// di impronte preparato dai caratteri di Google Fonts.
class RiconosciCaratteri {
  RiconosciCaratteri._();
  static final istanza = RiconosciCaratteri._();

  String campione = '';
  int lato = 12;
  List<Impronta>? _voci;
  bool _provato = false;

  bool get disponibile => _voci != null && _voci!.isNotEmpty;

  Future<bool> carica() async {
    if (_provato) return disponibile;
    _provato = true;
    try {
      final b = (await rootBundle.load('assets/impronte/caratteri.bin')).buffer.asUint8List();
      final d = Uint8List.fromList(gzip.decode(b));
      final bd = ByteData.sublistView(d);
      if (String.fromCharCodes(d.sublist(0, 4)) != 'CXFP') return false;
      var o = 4;
      o += 2; // versione
      final nc = bd.getUint16(o);
      o += 2;
      lato = d[o++];
      campione = String.fromCharCodes(d.sublist(o, o + nc));
      o += nc;
      final n = bd.getUint32(o);
      o += 4;
      final griglia = lato * lato ~/ 2;
      final voci = <Impronta>[];
      for (var i = 0; i < n; i++) {
        final l = d[o++];
        final nome = String.fromCharCodes(d.sublist(o, o + l));
        o += l;
        final peso = bd.getUint16(o);
        final corsivo = d[o + 2] == 1, cat = d[o + 3];
        o += 4;
        final lettere = <(int, int, Uint8List)?>[];
        for (var k = 0; k < nc; k++) {
          final c = d[o], r = d[o + 1], h = d[o + 2];
          o += 3;
          final g = Uint8List.sublistView(d, o, o + griglia);
          o += griglia;
          lettere.add(c == 1 ? (r, h, g) : null);
        }
        voci.add(Impronta(nome, peso, corsivo, cat, lettere));
      }
      _voci = voci;
    } catch (_) {}
    return disponibile;
  }

  /// Soglia di Otsu sui toni di grigio.
  static int _otsu(List<int> istogramma, int totale) {
    var somma = 0.0;
    for (var t = 0; t < 256; t++) {
      somma += t * istogramma[t];
    }
    var sB = 0.0, wB = 0, migliore = 0.0, soglia = 128;
    for (var t = 0; t < 256; t++) {
      wB += istogramma[t];
      if (wB == 0) continue;
      final wF = totale - wB;
      if (wF == 0) break;
      sB += t * istogramma[t];
      final mB = sB / wB, mF = (somma - sB) / wF;
      final v = wB * wF * (mB - mF) * (mB - mF);
      if (v > migliore) {
        migliore = v;
        soglia = t;
      }
    }
    return soglia;
  }

  /// Confronta le lettere di un'immagine (RGBA) con l'archivio. [parole]: testo riconosciuto con il riquadro
  /// in frazioni dell'immagine. Restituisce i caratteri più simili.
  List<Somiglianza> riconosci(int w, int h, Uint8List rgba, List<(String, double, double, double, double)> parole, {int quanti = 12}) {
    final voci = _voci;
    if (voci == null) return const [];
    // luminanza e soglia su tutta l'immagine
    final lum = Uint8List(w * h);
    final ist = List<int>.filled(256, 0);
    for (var i = 0; i < w * h; i++) {
      final l = (0.299 * rgba[i * 4] + 0.587 * rgba[i * 4 + 1] + 0.114 * rgba[i * 4 + 2]).round();
      lum[i] = l;
      ist[l]++;
    }
    final soglia = _otsu(ist, w * h);
    bool inchiostro(int x, int y) => lum[y * w + x] <= soglia;
    // lettere: componenti connesse di ogni parola, abbinate alle lettere riconosciute
    final campioni = <int, List<(Rectangle<int>, int)>>{}; // indice lettera campione → riquadri
    final altezzeMaiuscole = <int>[];
    for (final (testo, fx0, fy0, fx1, fy1) in parole) {
      final t = testo.replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');
      if (t.isEmpty) continue;
      final x0 = (fx0 * w).floor().clamp(0, w - 1), x1 = (fx1 * w).ceil().clamp(0, w), y0 = (fy0 * h).floor().clamp(0, h - 1), y1 = (fy1 * h).ceil().clamp(0, h);
      if (x1 - x0 < 4 || y1 - y0 < 4) continue;
      final comp = _componenti(x0, y0, x1, y1, inchiostro, w);
      if (comp.length != t.length) continue;
      for (var i = 0; i < t.length; i++) {
        final c = t[i];
        if (RegExp(r'[A-Z0-9]').hasMatch(c)) altezzeMaiuscole.add(comp[i].height);
        final k = campione.indexOf(c);
        if (k >= 0) campioni.putIfAbsent(k, () => []).add((comp[i], 0));
      }
    }
    if (campioni.isEmpty) return const [];
    altezzeMaiuscole.sort();
    final hRif = altezzeMaiuscole.isEmpty ? null : altezzeMaiuscole[altezzeMaiuscole.length ~/ 2];
    // impronte delle lettere dell'immagine (al massimo tre esempi per lettera)
    final misurate = <int, List<(int, int?, Uint8List)>>{};
    for (final e in campioni.entries) {
      for (final (r, _) in e.value.take(3)) {
        misurate.putIfAbsent(e.key, () => []).add(_impronta(r, inchiostro, hRif));
      }
    }
    final risultati = <Somiglianza>[];
    for (final v in voci) {
      var somma = 0.0;
      var n = 0;
      for (final e in misurate.entries) {
        final rif = v.lettere[e.key];
        if (rif == null) continue;
        for (final (rapporto, rel, g) in e.value) {
          var d = 0;
          for (var i = 0; i < g.length; i++) {
            d += ((g[i] >> 4) - (rif.$3[i] >> 4)).abs() + ((g[i] & 15) - (rif.$3[i] & 15)).abs();
          }
          var dist = d / (lato * lato) + (rapporto - rif.$1).abs() / 64 * 3;
          if (rel != null) dist += (rel - rif.$2).abs() / 100 * 2;
          somma += dist;
          n++;
        }
      }
      if (n == 0) continue;
      final media = somma / n;
      risultati.add(Somiglianza(v, (100 * math.exp(-media / 2.2)).clamp(0, 100).toDouble(), n));
    }
    risultati.sort((a, b) => b.punteggio.compareTo(a.punteggio));
    // una sola voce per famiglia (la variante più simile)
    final viste = <String>{};
    return [for (final r in risultati) if (viste.add(r.impronta.famiglia)) r].take(quanti).toList();
  }

  (int, int?, Uint8List) _impronta(Rectangle<int> r, bool Function(int, int) inchiostro, int? hRif) {
    final lq = math.max(r.width, r.height);
    final ox = r.left - (lq - r.width) ~/ 2, oy = r.top - (lq - r.height) ~/ 2;
    final valori = List<int>.filled(lato * lato, 0);
    for (var gy = 0; gy < lato; gy++) {
      for (var gx = 0; gx < lato; gx++) {
        final ax = ox + gx * lq ~/ lato, bx = ox + (gx + 1) * lq ~/ lato;
        final ay = oy + gy * lq ~/ lato, by = oy + (gy + 1) * lq ~/ lato;
        var pieni = 0, tot = 0;
        for (var y = ay; y < math.max(ay + 1, by); y++) {
          for (var x = ax; x < math.max(ax + 1, bx); x++) {
            tot++;
            if (x >= r.left && x < r.right && y >= r.top && y < r.bottom && inchiostro(x, y)) pieni++;
          }
        }
        valori[gy * lato + gx] = tot == 0 ? 0 : (pieni * 15 / tot).round();
      }
    }
    final g = Uint8List(lato * lato ~/ 2);
    for (var i = 0; i < g.length; i++) {
      g[i] = (valori[2 * i] << 4) | valori[2 * i + 1];
    }
    final rapporto = (r.width / r.height * 64).round().clamp(0, 255);
    final rel = hRif == null || hRif == 0 ? null : (r.height / hRif * 100).round().clamp(0, 255);
    return (rapporto, rel, g);
  }

  /// Componenti connesse dell'inchiostro nel riquadro, unite in verticale (i puntini di «i», «j»), ordinate in orizzontale.
  List<Rectangle<int>> _componenti(int x0, int y0, int x1, int y1, bool Function(int, int) inchiostro, int w) {
    final lw = x1 - x0, lh = y1 - y0;
    final visto = Uint8List(lw * lh);
    final out = <Rectangle<int>>[];
    final pila = <int>[];
    for (var y = 0; y < lh; y++) {
      for (var x = 0; x < lw; x++) {
        if (visto[y * lw + x] == 1 || !inchiostro(x0 + x, y0 + y)) continue;
        var ax = x, bx = x, ay = y, by = y, area = 0;
        pila.add(y * lw + x);
        visto[y * lw + x] = 1;
        while (pila.isNotEmpty) {
          final q = pila.removeLast();
          final qx = q % lw, qy = q ~/ lw;
          area++;
          if (qx < ax) ax = qx;
          if (qx > bx) bx = qx;
          if (qy < ay) ay = qy;
          if (qy > by) by = qy;
          for (final (dx, dy) in const [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
            final nx = qx + dx, ny = qy + dy;
            if (nx < 0 || ny < 0 || nx >= lw || ny >= lh) continue;
            final k = ny * lw + nx;
            if (visto[k] == 1 || !inchiostro(x0 + nx, y0 + ny)) continue;
            visto[k] = 1;
            pila.add(k);
          }
        }
        if (area < 3) continue; // macchioline
        out.add(Rectangle<int>(x0 + ax, y0 + ay, bx - ax + 1, by - ay + 1));
      }
    }
    out.sort((a, b) => a.left.compareTo(b.left));
    // unione dei pezzi sovrapposti in orizzontale (puntini, accenti)
    final uniti = <Rectangle<int>>[];
    for (final r in out) {
      if (uniti.isNotEmpty) {
        final u = uniti.last;
        final sovrapposto = math.min(u.right, r.right) - math.max(u.left, r.left);
        if (sovrapposto > math.min(u.width, r.width) * 0.5) {
          uniti[uniti.length - 1] = u.boundingBox(r);
          continue;
        }
      }
      uniti.add(r);
    }
    return uniti;
  }
}
