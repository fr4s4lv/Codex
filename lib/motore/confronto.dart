// Confronto di due documenti: differenze nel testo, parola per parola (algoritmo di Myers su sequenze di parole).

import 'pagine.dart';
import 'testo.dart';

enum TipoDifferenza { aggiunto, tolto, cambiato }

/// Una parola di un documento, con pagina e posizione nel testo della pagina.
class ParolaDoc {
  final String testo;
  final int pagina, inizio, fine;
  const ParolaDoc(this.testo, this.pagina, this.inizio, this.fine);
}

class Differenza {
  final TipoDifferenza tipo;

  /// Parole coinvolte nel primo (vecchio) e nel secondo (nuovo) documento.
  final List<ParolaDoc> vecchie, nuove;
  const Differenza(this.tipo, this.vecchie, this.nuove);

  String get testoVecchio => vecchie.map((p) => p.testo).join(' ');
  String get testoNuovo => nuove.map((p) => p.testo).join(' ');
  int get paginaVecchia => vecchie.isEmpty ? -1 : vecchie.first.pagina;
  int get paginaNuova => nuove.isEmpty ? -1 : nuove.first.pagina;
}

final _parola = RegExp(r'\S+');

List<ParolaDoc> paroleDi(List<TestoPagina> pagine) => [
      for (var p = 0; p < pagine.length; p++)
        for (final m in _parola.allMatches(pagine[p].testo)) ParolaDoc(m.group(0)!, p, m.start, m.end),
    ];

/// Differenze tra i testi di due documenti. [ignoraMaiuscole] e [ignoraPunteggiatura] rendono il confronto più tollerante.
List<Differenza> confronta(List<TestoPagina> a, List<TestoPagina> b, {bool ignoraMaiuscole = false, bool ignoraPunteggiatura = false}) {
  final pa = paroleDi(a), pb = paroleDi(b);
  String chiave(String s) {
    var k = s;
    if (ignoraMaiuscole) k = k.toLowerCase();
    if (ignoraPunteggiatura) k = k.replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');
    return k;
  }

  final ka = [for (final p in pa) chiave(p.testo)], kb = [for (final p in pb) chiave(p.testo)];
  // parti uguali all'inizio e alla fine: si tolgono prima (il caso comune è una piccola modifica)
  var s = 0;
  while (s < ka.length && s < kb.length && ka[s] == kb[s]) {
    s++;
  }
  var ea = ka.length, eb = kb.length;
  while (ea > s && eb > s && ka[ea - 1] == kb[eb - 1]) {
    ea--;
    eb--;
  }
  final mosse = _myers(ka.sublist(s, ea), kb.sublist(s, eb));
  // si raggruppano le mosse consecutive in differenze
  final out = <Differenza>[];
  var i = s, j = s;
  var vecchie = <ParolaDoc>[], nuove = <ParolaDoc>[];
  void chiudi() {
    if (vecchie.isEmpty && nuove.isEmpty) return;
    final t = vecchie.isEmpty ? TipoDifferenza.aggiunto : (nuove.isEmpty ? TipoDifferenza.tolto : TipoDifferenza.cambiato);
    out.add(Differenza(t, vecchie, nuove));
    vecchie = [];
    nuove = [];
  }

  for (final m in mosse) {
    switch (m) {
      case 0:
        chiudi();
        i++;
        j++;
      case -1:
        vecchie.add(pa[i++]);
      case 1:
        nuove.add(pb[j++]);
    }
  }
  chiudi();
  return out;
}

/// Sequenza di mosse: 0 = uguale, -1 = tolto da a, 1 = aggiunto da b.
List<int> _myers(List<String> a, List<String> b) {
  final n = a.length, m = b.length;
  if (n == 0) return List.filled(m, 1);
  if (m == 0) return List.filled(n, -1);
  final max = n + m;
  final v = List<int>.filled(2 * max + 2, 0);
  final storia = <List<int>>[];
  var trovato = false;
  for (var d = 0; d <= max && !trovato; d++) {
    storia.add(List<int>.of(v));
    for (var k = -d; k <= d; k += 2) {
      int x;
      if (k == -d || (k != d && v[k - 1 + max] < v[k + 1 + max])) {
        x = v[k + 1 + max];
      } else {
        x = v[k - 1 + max] + 1;
      }
      var y = x - k;
      while (x < n && y < m && a[x] == b[y]) {
        x++;
        y++;
      }
      v[k + max] = x;
      if (x >= n && y >= m) {
        trovato = true;
        break;
      }
    }
    // limite di sicurezza per documenti lunghissimi e del tutto diversi
    if (storia.length * (2 * max + 2) > 30000000) return [...List.filled(n, -1), ...List.filled(m, 1)];
  }
  storia.add(List<int>.of(v));
  // ricostruzione all'indietro
  final mosse = <int>[];
  var x = n, y = m;
  for (var d = storia.length - 2; d >= 0 && (x > 0 || y > 0); d--) {
    final vv = storia[d];
    final k = x - y;
    int kPrec;
    if (k == -d || (k != d && vv[k - 1 + max] < vv[k + 1 + max])) {
      kPrec = k + 1;
    } else {
      kPrec = k - 1;
    }
    final xPrec = d == 0 ? 0 : vv[kPrec + max];
    final yPrec = xPrec - kPrec;
    while (x > xPrec && y > yPrec) {
      mosse.add(0);
      x--;
      y--;
    }
    if (d > 0) {
      if (x == xPrec) {
        mosse.add(1);
        y--;
      } else {
        mosse.add(-1);
        x--;
      }
    }
  }
  while (x > 0 && y > 0) {
    mosse.add(0);
    x--;
    y--;
  }
  while (x > 0) {
    mosse.add(-1);
    x--;
  }
  while (y > 0) {
    mosse.add(1);
    y--;
  }
  return mosse.reversed.toList();
}

/// Riquadri da evidenziare sulla pagina per le parole date (uno per parola).
List<Rettangolo> riquadriParole(TestoPagina t, Iterable<ParolaDoc> parole) {
  final out = <Rettangolo>[];
  for (final p in parole) {
    for (final q in t.quadrilateri(p.inizio, p.fine)) {
      var r = Rettangolo(q[0].x, q[0].y, q[0].x, q[0].y);
      for (final pt in q) {
        r = r.unione(Rettangolo(pt.x, pt.y, pt.x, pt.y));
      }
      out.add(r);
    }
  }
  return out;
}
