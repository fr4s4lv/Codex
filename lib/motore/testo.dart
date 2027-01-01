// Estrazione del testo con le posizioni (§9.4): ogni glifo mostrato sulla pagina
// diventa un GlifoTesto con il suo quadrilatero nello spazio della pagina.
// Serve a cercare, selezionare, copiare e (più avanti) modificare il testo.

import 'dart:math' as math;

import 'contenuto.dart';
import 'documento.dart';
import 'font/font.dart';
import 'oggetti.dart';
import 'pagine.dart';

class Punto {
  final double x, y;
  const Punto(this.x, this.y);
}

class GlifoTesto {
  final String testo;

  /// Vertici: origine sulla linea di base in basso a sinistra, poi in senso antiorario.
  final Punto p0, p1, p2, p3;

  /// Origine e fine sulla linea di base (per capire righe e spazi).
  final Punto base0, base1;
  final double dimensione;
  final PdfFont font;
  final String nomeRisorsaFont;

  /// Indice dell'operazione (Tj, TJ, ', ") nel contenuto della pagina; -1 se dentro un XObject.
  final int operazione;

  /// Indice del primo byte del glifo nella stringa dell'operazione e quanti byte occupa.
  final int indiceStringa;
  final int posizioneByte;
  final int numeroByte;

  /// Colore di riempimento attivo (componenti e spazio colore).
  final List<double> colore;
  final String spazioColore;
  final int modoResa;

  /// Avanzamento del glifo nello spazio del testo (con Tc e Tw) e parametri di testo attivi:
  /// servono a togliere il glifo dal contenuto senza spostare quelli che lo seguono.
  final double avanzamentoTesto;
  final double tfs, th;

  GlifoTesto({
    this.avanzamentoTesto = 0,
    this.tfs = 0,
    this.th = 1,
    required this.testo,
    required this.p0,
    required this.p1,
    required this.p2,
    required this.p3,
    required this.base0,
    required this.base1,
    required this.dimensione,
    required this.font,
    required this.nomeRisorsaFont,
    required this.operazione,
    required this.indiceStringa,
    required this.posizioneByte,
    required this.numeroByte,
    required this.colore,
    required this.spazioColore,
    required this.modoResa,
  });

  Rettangolo get riquadro {
    final xs = [p0.x, p1.x, p2.x, p3.x], ys = [p0.y, p1.y, p2.y, p3.y];
    return Rettangolo(xs.reduce(math.min), ys.reduce(math.min), xs.reduce(math.max), ys.reduce(math.max));
  }

  /// Direzione della linea di base (radianti).
  double get angolo => math.atan2(base1.y - base0.y, base1.x - base0.x);
  double get avanzamento => math.sqrt(math.pow(base1.x - base0.x, 2) + math.pow(base1.y - base0.y, 2));
  bool get invisibile => modoResa == 3 || modoResa == 7;
}

class RigaTesto {
  final List<int> glifi;
  RigaTesto(this.glifi);
}

class TestoPagina {
  final List<GlifoTesto> glifi;
  final List<RigaTesto> righe;

  /// Testo completo: righe separate da a capo, spazi inseriti tra le parole.
  final String testo;

  /// Per ogni carattere di [testo]: indice del glifo, oppure -1 per spazi e a capo aggiunti.
  final List<int> origine;
  TestoPagina(this.glifi, this.righe, this.testo, this.origine);

  /// Riquadri (uno per riga toccata) che coprono i caratteri da [inizio] a [fine] (escluso) di [testo].
  List<List<Punto>> quadrilateri(int inizio, int fine) {
    final out = <List<Punto>>[];
    List<Punto>? corrente;
    int? rigaCorrente;
    for (var i = inizio; i < fine && i < origine.length; i++) {
      final g = origine[i];
      if (g < 0) continue;
      final gl = glifi[g];
      final riga = _rigaDi(g);
      if (corrente == null || riga != rigaCorrente) {
        corrente = [gl.p0, gl.p1, gl.p2, gl.p3];
        out.add(corrente);
        rigaCorrente = riga;
      } else {
        corrente[1] = gl.p1;
        corrente[2] = gl.p2;
      }
    }
    return out;
  }

  late final Map<int, int> _riga = {
    for (var r = 0; r < righe.length; r++)
      for (final g in righe[r].glifi) g: r,
  };
  int _rigaDi(int glifo) => _riga[glifo] ?? -1;

  /// Carattere di [testo] più vicino al punto (spazio della pagina); -1 se la pagina non ha testo.
  int carattereVicino(double x, double y) {
    var migliore = -1;
    var distanza = double.infinity;
    for (var i = 0; i < origine.length; i++) {
      final g = origine[i];
      if (g < 0) continue;
      final r = glifi[g].riquadro;
      final dx = x < r.x0 ? r.x0 - x : (x > r.x1 ? x - r.x1 : 0.0);
      final dy = y < r.y0 ? r.y0 - y : (y > r.y1 ? y - r.y1 : 0.0);
      final d = dx * dx + dy * dy * 4;
      if (d < distanza) {
        distanza = d;
        migliore = (x > (r.x0 + r.x1) / 2) ? i + 1 : i;
      }
      if (d == 0) break;
    }
    return migliore;
  }

  /// Parola attorno al carattere [i]: (inizio, fine).
  (int, int) parola(int i) {
    bool lettera(int k) => k >= 0 && k < testo.length && RegExp(r"[\p{L}\p{N}_'’-]", unicode: true).hasMatch(testo[k]);
    var a = i, b = i;
    while (lettera(a - 1)) {
      a--;
    }
    while (lettera(b)) {
      b++;
    }
    return (a, b);
  }
}

class _StatoGrafico {
  Matrice ctm;
  double tc = 0, tw = 0, th = 1, tl = 0, trise = 0, tfs = 0;
  int tr = 0;
  PdfFont? font;
  String nomeFont = '';
  List<double> colore = const [0];
  String spazioColore = 'DeviceGray';
  _StatoGrafico(this.ctm);
  _StatoGrafico copia() => _StatoGrafico(ctm)
    ..tc = tc
    ..tw = tw
    ..th = th
    ..tl = tl
    ..trise = trise
    ..tfs = tfs
    ..tr = tr
    ..font = font
    ..nomeFont = nomeFont
    ..colore = colore
    ..spazioColore = spazioColore;
}

class EstrattoreTesto {
  final PdfDocumento doc;
  final Map<int, PdfFont> _fontPerRif = {};
  EstrattoreTesto(this.doc);

  PdfFont? _font(PdfDizionario risorse, String nome) {
    final fonts = doc.dizionario(risorse['Font']);
    final o = fonts?[nome];
    if (o == null) return null;
    if (o is PdfRif) {
      final f = _fontPerRif[o.numero];
      if (f != null) return f;
      final d = doc.dizionario(o);
      if (d == null) return null;
      final nf = PdfFont(doc, d, o);
      _fontPerRif[o.numero] = nf;
      return nf;
    }
    final d = doc.dizionario(o);
    return d == null ? null : PdfFont(doc, d);
  }

  TestoPagina estrai(PdfPagina pagina) {
    final glifi = <GlifoTesto>[];
    final ops = pagina.operazioni();
    _interpreta(ops, pagina.risorse, Matrice.identita, glifi, true, 0);
    return _componi(glifi);
  }

  void _interpreta(List<Operazione> ops, PdfDizionario risorse, Matrice base, List<GlifoTesto> out, bool principale, int profondita) {
    var s = _StatoGrafico(base);
    final pila = <_StatoGrafico>[];
    var tm = Matrice.identita, tlm = Matrice.identita;
    for (var indice = 0; indice < ops.length; indice++) {
      final op = ops[indice];
      switch (op.operatore) {
        case 'q':
          pila.add(s.copia());
        case 'Q':
          if (pila.isNotEmpty) s = pila.removeLast();
        case 'cm':
          if (op.operandi.length >= 6) s.ctm = Matrice.da(op.operandi).per(s.ctm);
        case 'BT':
          tm = Matrice.identita;
          tlm = Matrice.identita;
        case 'Tc':
          s.tc = op.d(0);
        case 'Tw':
          s.tw = op.d(0);
        case 'Tz':
          s.th = op.d(0) / 100;
        case 'TL':
          s.tl = op.d(0);
        case 'Ts':
          s.trise = op.d(0);
        case 'Tr':
          s.tr = op.n(0).toInt();
        case 'Tf':
          s.nomeFont = op.nome(0) ?? '';
          s.font = _font(risorse, s.nomeFont);
          s.tfs = op.d(1);
        case 'Td':
          tlm = Matrice.traslazione(op.d(0), op.d(1)).per(tlm);
          tm = tlm;
        case 'TD':
          s.tl = -op.d(1);
          tlm = Matrice.traslazione(op.d(0), op.d(1)).per(tlm);
          tm = tlm;
        case 'Tm':
          if (op.operandi.length >= 6) {
            tlm = Matrice.da(op.operandi);
            tm = tlm;
          }
        case 'T*':
          tlm = Matrice.traslazione(0, -s.tl).per(tlm);
          tm = tlm;
        case 'Tj':
        case "'":
        case '"':
          if (op.operatore == "'" || op.operatore == '"') {
            if (op.operatore == '"' && op.operandi.length >= 3) {
              s.tw = op.d(0);
              s.tc = op.d(1);
            }
            tlm = Matrice.traslazione(0, -s.tl).per(tlm);
            tm = tlm;
          }
          final str = op.operandi.isNotEmpty ? op.operandi.last : null;
          if (str is PdfStringa) tm = _mostra(str, s, tm, out, principale ? indice : -1, op.operandi.length - 1);
        case 'TJ':
          final a = op.operandi.isNotEmpty ? op.operandi[0] : null;
          if (a is PdfArray) {
            for (var k = 0; k < a.length; k++) {
              final e = a[k];
              if (e is PdfStringa) {
                tm = _mostra(e, s, tm, out, principale ? indice : -1, k);
              } else if (e is PdfNumero) {
                final f = s.font;
                if (f != null && f.verticale) {
                  tm = Matrice.traslazione(0, -e.comeReale / 1000 * s.tfs).per(tm);
                } else {
                  tm = Matrice.traslazione(-e.comeReale / 1000 * s.tfs * s.th, 0).per(tm);
                }
              }
            }
          }
        case 'g':
          s.colore = [op.d(0)];
          s.spazioColore = 'DeviceGray';
        case 'rg':
          s.colore = [op.d(0), op.d(1), op.d(2)];
          s.spazioColore = 'DeviceRGB';
        case 'k':
          s.colore = [op.d(0), op.d(1), op.d(2), op.d(3)];
          s.spazioColore = 'DeviceCMYK';
        case 'cs':
          s.spazioColore = op.nome(0) ?? 'DeviceGray';
        case 'sc':
        case 'scn':
          s.colore = [for (final o in op.operandi) if (o is PdfNumero) o.comeReale];
        case 'Do':
          if (profondita > 12) break;
          final nome = op.nome(0);
          final xo = doc.dizionario(risorse['XObject']);
          final x = doc.risolvi(xo?[nome ?? '']);
          if (x is PdfStream && x.dizionario.nome('Subtype') == 'Form') {
            final m = doc.array(x.dizionario['Matrix']);
            final mf = m != null ? Matrice.da(m.elementi.map(doc.risolvi).toList()) : Matrice.identita;
            final ris = doc.dizionario(x.dizionario['Resources']) ?? risorse;
            try {
              final sub = leggiContenuto(doc.datiStream(x));
              _interpreta(sub, ris, mf.per(s.ctm), out, false, profondita + 1);
            } catch (_) {}
          }
      }
    }
  }

  Matrice _mostra(PdfStringa str, _StatoGrafico s, Matrice tm, List<GlifoTesto> out, int operazione, int indiceStringa) {
    final f = s.font;
    if (f == null) return tm;
    var posByte = 0;
    final asc = f.ascendente / 1000, desc = f.discendente / 1000;
    for (final g in f.decodifica(str.byte)) {
      final w0 = g.larghezza / 1000;
      final spazio = g.spazioParola ? s.tw : 0.0;
      final trm = Matrice(s.tfs * s.th, 0, 0, s.tfs, 0, s.trise).per(tm).per(s.ctm);
      double tx, ty;
      Punto q0, q1, q2, q3, b0, b1;
      if (f.verticale) {
        ty = -(1.0 * s.tfs + s.tc + spazio);
        tx = 0;
        (double, double) pt(double x, double y) => trm.applica(x, y);
        final a = pt(-w0 / 2, -1), b = pt(w0 / 2, -1), c = pt(w0 / 2, 0), d = pt(-w0 / 2, 0);
        q0 = Punto(a.$1, a.$2);
        q1 = Punto(b.$1, b.$2);
        q2 = Punto(c.$1, c.$2);
        q3 = Punto(d.$1, d.$2);
        final o0 = pt(0, 0), o1 = pt(0, -1);
        b0 = Punto(o0.$1, o0.$2);
        b1 = Punto(o1.$1, o1.$2);
      } else {
        tx = (w0 * s.tfs + s.tc + spazio) * s.th;
        ty = 0;
        // larghezza del riquadro: quella del glifo, anche quando la spaziatura è negativa
        final wq = w0 > 0 ? w0 : (tx / (s.tfs * s.th == 0 ? 1 : s.tfs * s.th));
        final a = trm.applica(0, desc), b = trm.applica(wq, desc), c = trm.applica(wq, asc), d = trm.applica(0, asc);
        q0 = Punto(a.$1, a.$2);
        q1 = Punto(b.$1, b.$2);
        q2 = Punto(c.$1, c.$2);
        q3 = Punto(d.$1, d.$2);
        final o0 = trm.applica(0, 0);
        final av = s.tfs * s.th == 0 ? 0.0 : tx / (s.tfs * s.th);
        final o1 = trm.applica(av, 0);
        b0 = Punto(o0.$1, o0.$2);
        b1 = Punto(o1.$1, o1.$2);
      }
      out.add(GlifoTesto(
        testo: g.testo,
        p0: q0,
        p1: q1,
        p2: q2,
        p3: q3,
        base0: b0,
        base1: b1,
        dimensione: (s.tfs * tm.per(s.ctm).scalaMedia).abs(),
        font: f,
        nomeRisorsaFont: s.nomeFont,
        operazione: operazione,
        indiceStringa: indiceStringa,
        posizioneByte: posByte,
        numeroByte: g.byte,
        colore: s.colore,
        spazioColore: s.spazioColore,
        modoResa: s.tr,
        avanzamentoTesto: f.verticale ? -ty : tx,
        tfs: s.tfs,
        th: s.th,
      ));
      posByte += g.byte;
      tm = Matrice.traslazione(tx, ty).per(tm);
    }
    return tm;
  }

  /// Raggruppa i glifi in righe e produce il testo con spazi e a capo.
  TestoPagina _componi(List<GlifoTesto> glifi) {
    final righe = <RigaTesto>[];
    List<int>? riga;
    GlifoTesto? prec;
    for (var i = 0; i < glifi.length; i++) {
      final g = glifi[i];
      if (g.testo.isEmpty && g.avanzamento == 0) continue;
      var nuova = prec == null;
      if (prec != null) {
        final dim = math.max(1.0, math.max(g.dimensione, prec.dimensione));
        final ang = prec.angolo;
        final cosA = math.cos(ang), sinA = math.sin(ang);
        // distanza del nuovo glifo dalla linea di base del precedente, lungo e di traverso
        final dx = g.base0.x - prec.base1.x, dy = g.base0.y - prec.base1.y;
        final lungo = dx * cosA + dy * sinA;
        final traverso = -dx * sinA + dy * cosA;
        if (traverso.abs() > dim * 0.5 || lungo < -dim * 1.5 || lungo > dim * 20 || (g.angolo - ang).abs() > 0.2) {
          nuova = true;
        }
      }
      if (nuova) {
        riga = <int>[];
        righe.add(RigaTesto(riga));
      }
      riga!.add(i);
      prec = g;
    }
    // ordine di lettura: dall'alto verso il basso, poi da sinistra a destra (le righe orizzontali)
    righe.sort((a, b) {
      final ga = glifi[a.glifi.first], gb = glifi[b.glifi.first];
      final ya = (ga.base0.y), yb = (gb.base0.y);
      final dim = math.max(ga.dimensione, gb.dimensione) * 0.5;
      if ((ya - yb).abs() > dim) return yb.compareTo(ya);
      return ga.base0.x.compareTo(gb.base0.x);
    });
    // righe sulla stessa linea (frammenti separati) si uniscono
    final unite = <RigaTesto>[];
    for (final r in righe) {
      if (unite.isNotEmpty) {
        final u = unite.last;
        final a = glifi[u.glifi.last], b = glifi[r.glifi.first];
        final dim = math.max(a.dimensione, b.dimensione);
        if ((a.base0.y - b.base0.y).abs() < dim * 0.3 && b.base0.x >= a.base1.x - dim * 0.5 && (a.angolo - b.angolo).abs() < 0.05 && a.angolo.abs() < 0.05) {
          u.glifi.addAll(r.glifi);
          continue;
        }
      }
      unite.add(RigaTesto(List.of(r.glifi)));
    }
    final b = StringBuffer();
    final origine = <int>[];
    for (var ri = 0; ri < unite.length; ri++) {
      if (ri > 0) {
        b.write('\n');
        origine.add(-1);
      }
      GlifoTesto? p;
      for (final gi in unite[ri].glifi) {
        final g = glifi[gi];
        if (p != null && !p.testo.endsWith(' ') && !g.testo.startsWith(' ')) {
          final dx = g.base0.x - p.base1.x, dy = g.base0.y - p.base1.y;
          final ang = p.angolo;
          final lungo = dx * math.cos(ang) + dy * math.sin(ang);
          if (lungo > math.max(g.dimensione, p.dimensione) * 0.18) {
            b.write(' ');
            origine.add(-1);
          }
        }
        for (final _ in g.testo.runes) {
          origine.add(gi);
        }
        b.write(g.testo);
        // le coppie surrogate occupano due unità in Dart: l'origine deve avere la stessa lunghezza del testo
        final extra = g.testo.length - g.testo.runes.length;
        for (var k = 0; k < extra; k++) {
          origine.add(gi);
        }
        p = g;
      }
    }
    return TestoPagina(glifi, unite, b.toString(), origine);
  }
}

// ---------------------------------------------------------------------------
// Ricerca

const _senzaAccenti = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'ā': 'a', 'ă': 'a', 'ą': 'a',
  'ç': 'c', 'ć': 'c', 'č': 'c', 'ď': 'd', 'đ': 'd',
  'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ē': 'e', 'ę': 'e', 'ě': 'e', 'ė': 'e',
  'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i', 'ī': 'i', 'ı': 'i', 'į': 'i',
  'ñ': 'n', 'ń': 'n', 'ň': 'n', 'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ø': 'o', 'ō': 'o', 'ő': 'o',
  'ŕ': 'r', 'ř': 'r', 'ś': 's', 'š': 's', 'ş': 's', 'ș': 's', 'ť': 't', 'ţ': 't', 'ț': 't',
  'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ū': 'u', 'ů': 'u', 'ű': 'u', 'ý': 'y', 'ÿ': 'y', 'ź': 'z', 'ż': 'z', 'ž': 'z',
  'ł': 'l', 'ß': 'ss', 'æ': 'ae', 'œ': 'oe',
  'ﬀ': 'ff', 'ﬁ': 'fi', 'ﬂ': 'fl', 'ﬃ': 'ffi', 'ﬄ': 'ffl', 'ﬅ': 'st', 'ﬆ': 'st',
  '’': "'", '‘': "'", '“': '"', '”': '"', '–': '-', '—': '-', '\u00A0': ' ', '\u00AD': '',
};

class Corrispondenza {
  final int pagina;
  final int inizio, fine;
  final String contesto;
  const Corrispondenza(this.pagina, this.inizio, this.fine, this.contesto);
}

/// Testo normalizzato per la ricerca, con la posizione originale di ogni carattere.
(String, List<int>) normalizza(String t, {bool maiuscole = false, bool accenti = false}) {
  final b = StringBuffer();
  final pos = <int>[];
  for (var i = 0; i < t.length; i++) {
    var c = t[i];
    if (c == '\n') c = ' ';
    if (!maiuscole) c = c.toLowerCase();
    // le legature si espandono sempre; gli accenti solo se richiesto
    final lig = const {'ﬀ': 'ff', 'ﬁ': 'fi', 'ﬂ': 'fl', 'ﬃ': 'ffi', 'ﬄ': 'ffl', '\u00AD': '', '\u00A0': ' ', '’': "'", '‘': "'"}[c];
    if (lig != null) {
      c = lig;
    } else if (!accenti) {
      final base = _senzaAccenti[c.toLowerCase()];
      if (base != null) c = maiuscole && c != c.toLowerCase() ? base.toUpperCase() : base;
    }
    for (var k = 0; k < c.length; k++) {
      b.write(c[k]);
      pos.add(i);
    }
  }
  return (b.toString(), pos);
}

List<(int, int)> cercaNelTesto(String testo, String domanda,
    {bool maiuscole = false, bool accenti = false, bool paroleIntere = false, bool espressione = false}) {
  if (domanda.isEmpty) return const [];
  final (norm, pos) = normalizza(testo, maiuscole: maiuscole, accenti: accenti);
  final out = <(int, int)>[];
  RegExp re;
  if (espressione) {
    try {
      re = RegExp(domanda, caseSensitive: maiuscole, unicode: true);
    } catch (_) {
      return const [];
    }
  } else {
    final (q, _) = normalizza(domanda.replaceAll(RegExp(r'\s+'), ' '), maiuscole: maiuscole, accenti: accenti);
    var e = RegExp.escape(q).replaceAll(' ', r'\s*');
    if (paroleIntere) e = r'(?<![\p{L}\p{N}])' + e + r'(?![\p{L}\p{N}])';
    re = RegExp(e, caseSensitive: true, unicode: true);
  }
  for (final m in re.allMatches(norm)) {
    if (m.end == m.start) continue;
    final a = pos[m.start];
    final b = pos[m.end - 1] + 1;
    out.add((a, b));
  }
  return out;
}
