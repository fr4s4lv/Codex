// Modifica del testo già presente nelle pagine (come «Modifica PDF» di Acrobat).
//
// 1. Il testo della pagina si raggruppa in blocchi (paragrafi): righe vicine, con la stessa
//    direzione, dimensione simile e che si sovrappongono in orizzontale.
// 2. Per modificare un blocco si tolgono i suoi glifi dal contenuto della pagina (gli altri
//    restano esattamente dove sono: al posto dei glifi tolti si mette uno spostamento equivalente)
//    e il nuovo testo si scrive nello stesso punto, ridistribuito nella larghezza del blocco,
//    con lo stesso font se contiene i caratteri necessari, altrimenti con un font equivalente.

import 'dart:math' as math;
import 'dart:typed_data';

import 'annotazioni.dart' show Colore;
import 'contenuto.dart';
import 'documento.dart';
import 'font/font.dart';
import 'font/testo_standard.dart';
import 'font/truetype.dart';
import 'impaginatore.dart' show Allineamento;
import 'oggetti.dart';
import 'pagine.dart';
import 'scrittore.dart';
import 'testo.dart';

/// Stile di un carattere nel blocco in modifica.
class StileCarattere {
  /// Font originale (se il carattere viene dal documento) e nome della sua risorsa nella pagina.
  final PdfFont? font;
  final String? risorsa;
  final String famiglia; // Helvetica, Times, Courier
  final bool grassetto, corsivo;
  final double dimensione;
  final Colore colore;

  /// Carattere scelto per nome (dalla raccolta dei caratteri installati o scaricati), se diverso dall'originale.
  final String? nomeDesiderato;
  const StileCarattere({this.font, this.risorsa, this.famiglia = 'Helvetica', this.grassetto = false, this.corsivo = false, this.dimensione = 12, this.colore = Colore.nero, this.nomeDesiderato});

  StileCarattere con({String? famiglia, bool? grassetto, bool? corsivo, double? dimensione, Colore? colore, bool tieniFont = false, String? nomeDesiderato}) {
    final cambiaFont = famiglia != null || grassetto != null || corsivo != null || nomeDesiderato != null;
    return StileCarattere(
      nomeDesiderato: nomeDesiderato ?? (famiglia != null ? null : this.nomeDesiderato),
      font: cambiaFont && !tieniFont ? null : font,
      risorsa: cambiaFont && !tieniFont ? null : risorsa,
      famiglia: famiglia ?? this.famiglia,
      grassetto: grassetto ?? this.grassetto,
      corsivo: corsivo ?? this.corsivo,
      dimensione: dimensione ?? this.dimensione,
      colore: colore ?? this.colore,
    );
  }

  bool stessoAspetto(StileCarattere o) =>
      identical(font, o.font) && risorsa == o.risorsa && nomeDesiderato == o.nomeDesiderato && famiglia == o.famiglia && grassetto == o.grassetto && corsivo == o.corsivo && (dimensione - o.dimensione).abs() < 0.01 && colore.argb == o.colore.argb;
}

/// Impostazioni del paragrafo nella scrittura del testo.
class OpzioniParagrafo {
  /// Spaziatura aggiunta fra i caratteri (punti, come Tc) e scala orizzontale (100 = normale, come Tz).
  final double spaziatura, scala;

  /// Rientri (punti): a sinistra, a destra e della prima riga di ogni paragrafo.
  final double rientroSinistro, rientroDestro, rientroPrimaRiga;

  /// Spazio aggiunto dopo ogni paragrafo (punti).
  final double spazioDopo;

  /// Elenco: null (nessuno), '•' (puntato) o '1.' (numerato).
  final String? elenco;
  const OpzioniParagrafo({this.spaziatura = 0, this.scala = 100, this.rientroSinistro = 0, this.rientroDestro = 0, this.rientroPrimaRiga = 0, this.spazioDopo = 0, this.elenco});

  OpzioniParagrafo con({double? spaziatura, double? scala, double? rientroSinistro, double? rientroDestro, double? rientroPrimaRiga, double? spazioDopo, String? elenco, bool togliElenco = false}) =>
      OpzioniParagrafo(
        spaziatura: spaziatura ?? this.spaziatura,
        scala: scala ?? this.scala,
        rientroSinistro: rientroSinistro ?? this.rientroSinistro,
        rientroDestro: rientroDestro ?? this.rientroDestro,
        rientroPrimaRiga: rientroPrimaRiga ?? this.rientroPrimaRiga,
        spazioDopo: spazioDopo ?? this.spazioDopo,
        elenco: togliElenco ? null : (elenco ?? this.elenco),
      );
}

class BloccoTesto {
  final int pagina;

  /// Indici dei glifi (in TestoPagina.glifi), riga per riga.
  final List<List<int>> righe;
  final Rettangolo riquadro;

  /// Direzione della linea di base (unitaria) e origine della prima riga.
  final double ux, uy;
  final double ox, oy;
  final double larghezza;
  final double interlinea;
  final Allineamento allineamento;
  final String testo;
  final List<StileCarattere> stili;

  /// true se tutti i glifi sono nel contenuto principale della pagina (e quindi modificabili).
  final bool modificabile;

  /// Spaziatura fra i caratteri e scala orizzontale del testo originale.
  double spaziatura = 0, scala = 100;

  /// Testo riconosciuto con l'OCR (invisibile sopra l'immagine di una scansione).
  bool riconosciuto = false;
  BloccoTesto(this.pagina, this.righe, this.riquadro, this.ux, this.uy, this.ox, this.oy, this.larghezza, this.interlinea, this.allineamento, this.testo, this.stili,
      this.modificabile);

  double get angolo => math.atan2(uy, ux);
  Iterable<int> get glifi => righe.expand((r) => r);
}

String _famigliaDi(PdfFont f) => f.monospaziato ? 'Courier' : (f.conGrazie ? 'Times' : 'Helvetica');

Colore _coloreDi(GlifoTesto g) {
  final c = g.colore;
  switch (c.length) {
    case 1:
      return Colore(c[0], c[0], c[0]);
    case 3:
      return Colore(c[0], c[1], c[2]);
    case 4:
      return Colore((1 - c[0]) * (1 - c[3]), (1 - c[1]) * (1 - c[3]), (1 - c[2]) * (1 - c[3]));
  }
  return Colore.nero;
}

StileCarattere stileDi(GlifoTesto g) => StileCarattere(
      font: g.font,
      risorsa: g.nomeRisorsaFont,
      famiglia: _famigliaDi(g.font),
      grassetto: g.font.grassetto,
      corsivo: g.font.corsivo,
      dimensione: g.dimensione,
      colore: _coloreDi(g),
    );

/// Raggruppa il testo della pagina in blocchi modificabili.
List<BloccoTesto> blocchiTesto(TestoPagina t, int pagina) {
  final glifi = t.glifi;
  // righe spezzate dove c'è uno spazio molto grande (colonne, tabelle)
  final segmenti = <List<int>>[];
  for (final r in t.righe) {
    var cur = <int>[];
    GlifoTesto? prec;
    for (final i in r.glifi) {
      final g = glifi[i];
      if (g.invisibile) continue;
      if (prec != null) {
        final dx = g.base0.x - prec.base1.x, dy = g.base0.y - prec.base1.y;
        final lungo = dx * math.cos(prec.angolo) + dy * math.sin(prec.angolo);
        if (lungo > math.max(g.dimensione, prec.dimensione) * 2.2 || lungo < -math.max(g.dimensione, prec.dimensione)) {
          if (cur.isNotEmpty) segmenti.add(cur);
          cur = <int>[];
        }
      }
      cur.add(i);
      prec = g;
    }
    if (cur.isNotEmpty) segmenti.add(cur);
  }
  // segmenti → blocchi
  final usati = List.filled(segmenti.length, false);
  final blocchi = <BloccoTesto>[];
  (double, double, double, double) estensione(List<int> seg, double ux, double uy) {
    var a = double.infinity, b = -double.infinity, yMin = double.infinity, yMax = -double.infinity;
    for (final i in seg) {
      final g = glifi[i];
      final p0 = g.base0.x * ux + g.base0.y * uy, p1 = g.base1.x * ux + g.base1.y * uy;
      final q = -g.base0.x * uy + g.base0.y * ux;
      a = math.min(a, math.min(p0, p1));
      b = math.max(b, math.max(p0, p1));
      yMin = math.min(yMin, q);
      yMax = math.max(yMax, q);
    }
    return (a, b, yMin, yMax);
  }

  double dimensioneDi(List<int> seg) {
    final d = [for (final i in seg) glifi[i].dimensione]..sort();
    return d[d.length ~/ 2];
  }

  for (var s = 0; s < segmenti.length; s++) {
    if (usati[s]) continue;
    usati[s] = true;
    final primo = glifi[segmenti[s].first];
    final ang = primo.angolo;
    final ux = math.cos(ang), uy = math.sin(ang);
    final righe = [segmenti[s]];
    var dim = dimensioneDi(segmenti[s]);
    var (a0, b0, _, y0) = estensione(segmenti[s], ux, uy);
    var ultimaY = y0;
    final interlinee = <double>[];
    // si aggiungono le righe successive che continuano il paragrafo
    for (var k = s + 1; k < segmenti.length; k++) {
      if (usati[k]) continue;
      final seg = segmenti[k];
      final g = glifi[seg.first];
      if ((g.angolo - ang).abs() > 0.05) continue;
      final d = dimensioneDi(seg);
      if ((d - dim).abs() > dim * 0.2) continue;
      final (a, b, _, y) = estensione(seg, ux, uy);
      final salto = ultimaY - y;
      if (salto <= dim * 0.5 || salto > dim * 1.9) continue;
      if (interlinee.isNotEmpty && (salto - interlinee.first).abs() > dim * 0.35) continue;
      // sovrapposizione orizzontale e inizio riga vicino
      if (b < a0 || a > b0) continue;
      if ((a - a0).abs() > dim * 6 && (b - b0).abs() > dim * 6) continue;
      righe.add(seg);
      usati[k] = true;
      interlinee.add(salto);
      ultimaY = y;
      a0 = math.min(a0, a);
      b0 = math.max(b0, b);
    }
    // allineamento dalle righe
    final inizi = <double>[], fini = <double>[];
    for (final r in righe) {
      final (a, b, _, _) = estensione(r, ux, uy);
      inizi.add(a);
      fini.add(b);
    }
    var al = Allineamento.sinistra;
    if (righe.length > 1) {
      final tolleranza = dim * 0.6;
      final sinistraUguale = inizi.every((x) => (x - inizi.first).abs() < tolleranza);
      final destraUguale = fini.sublist(0, fini.length - 1).every((x) => (x - fini.first).abs() < tolleranza);
      final centri = [for (var i = 0; i < inizi.length; i++) (inizi[i] + fini[i]) / 2];
      final centroUguale = centri.every((x) => (x - centri.first).abs() < tolleranza);
      if (sinistraUguale && destraUguale && righe.length > 2) {
        al = Allineamento.giustificato;
      } else if (!sinistraUguale && centroUguale) {
        al = Allineamento.centro;
      } else if (!sinistraUguale && destraUguale && (fini.last - fini.first).abs() < tolleranza) {
        al = Allineamento.destra;
      }
    }
    // testo e stili: righe unite con uno spazio (il paragrafo si ridistribuisce), tranne dopo un trattino
    final b = StringBuffer();
    final stili = <StileCarattere>[];
    for (var r = 0; r < righe.length; r++) {
      GlifoTesto? prec;
      for (final i in righe[r]) {
        final g = glifi[i];
        if (prec != null && !prec.testo.endsWith(' ') && !g.testo.startsWith(' ')) {
          final dx = g.base0.x - prec.base1.x, dy = g.base0.y - prec.base1.y;
          if (dx * ux + dy * uy > math.max(g.dimensione, prec.dimensione) * 0.18) {
            b.write(' ');
            stili.add(stileDi(prec));
          }
        }
        b.write(g.testo);
        final st = stileDi(g);
        for (var k = 0; k < g.testo.length; k++) {
          stili.add(st);
        }
        prec = g;
      }
      if (r < righe.length - 1) {
        final s = b.toString();
        if (s.endsWith('-') && s.length > 1 && RegExp(r'\p{L}', unicode: true).hasMatch(s[s.length - 2])) {
          // parola spezzata a fine riga: si ricuce
          final t = s.substring(0, s.length - 1);
          b
            ..clear()
            ..write(t);
          stili.removeLast();
        } else if (!s.endsWith(' ')) {
          b.write(' ');
          stili.add(stili.isEmpty ? const StileCarattere() : stili.last);
        }
      }
    }
    var rett = glifi[righe.first.first].riquadro;
    for (final i in righe.expand((r) => r)) {
      rett = rett.unione(glifi[i].riquadro);
    }
    final modificabile = righe.expand((r) => r).every((i) => glifi[i].operazione >= 0);
    final g0 = glifi[righe.first.first];
    // origine: inizio della prima riga sulla sua linea di base
    final q0 = -g0.base0.x * uy + g0.base0.y * ux;
    final ox = inizi.first * ux - q0 * uy, oy = inizi.first * uy + q0 * ux;
    blocchi.add(BloccoTesto(
      pagina,
      righe,
      rett,
      ux,
      uy,
      ox,
      oy,
      math.max(b0 - a0, dim * 2),
      interlinee.isEmpty ? dim * 1.2 : interlinee.reduce((a, b) => a + b) / interlinee.length,
      al,
      b.toString(),
      stili,
      modificabile,
    ));
  }
  for (final b in blocchi) {
    final gs = [for (final i in b.glifi) glifi[i]];
    if (gs.isNotEmpty) {
      b.scala = (gs.first.th * 100).clamp(10, 1000).toDouble();
      b.riconosciuto = gs.every((g) => g.invisibile);
    }
  }
  return blocchi;
}

BloccoTesto? bloccoIn(List<BloccoTesto> blocchi, double x, double y) {
  for (final b in blocchi) {
    if (b.riquadro.allarga(2).contiene(x, y)) return b;
  }
  return null;
}

// ---------------------------------------------------------------------------
// Togliere glifi dal contenuto

/// Riscrive le operazioni togliendo i glifi indicati: al loro posto uno spostamento TJ equivalente.
List<Operazione> togliGlifi(List<Operazione> ops, List<GlifoTesto> tutti, Set<int> daTogliere) {
  // glifi per (operazione, stringa)
  final perOp = <int, Map<int, List<(GlifoTesto, bool)>>>{};
  for (var i = 0; i < tutti.length; i++) {
    final g = tutti[i];
    if (g.operazione < 0) continue;
    perOp.putIfAbsent(g.operazione, () => {}).putIfAbsent(g.indiceStringa, () => []).add((g, daTogliere.contains(i)));
  }
  final interessate = <int>{
    for (final i in daTogliere)
      if (tutti[i].operazione >= 0) tutti[i].operazione
  };
  final out = <Operazione>[];
  for (var k = 0; k < ops.length; k++) {
    final op = ops[k];
    if (!interessate.contains(k)) {
      out.add(op);
      continue;
    }
    final mappa = perOp[k]!;
    final elementi = <PdfOggetto>[];
    List<PdfOggetto> sorgente;
    if (op.operatore == 'TJ' && op.operandi.isNotEmpty && op.operandi[0] is PdfArray) {
      sorgente = (op.operandi[0] as PdfArray).elementi;
    } else {
      sorgente = [op.operandi.isNotEmpty ? op.operandi.last : PdfStringa(Uint8List(0))];
    }
    for (var e = 0; e < sorgente.length; e++) {
      final el = sorgente[e];
      final glifi = mappa[op.operatore == 'TJ' ? e : (op.operandi.length - 1)];
      if (el is! PdfStringa || glifi == null) {
        elementi.add(el);
        continue;
      }
      glifi.sort((a, b) => a.$1.posizioneByte.compareTo(b.$1.posizioneByte));
      var tenuti = <int>[];
      void chiudi() {
        if (tenuti.isNotEmpty) elementi.add(PdfStringa(Uint8List.fromList(tenuti), esadecimale: el.esadecimale));
        tenuti = <int>[];
      }

      for (final (g, via) in glifi) {
        final byte = el.byte.sublist(g.posizioneByte, math.min(el.byte.length, g.posizioneByte + g.numeroByte));
        if (!via) {
          tenuti.addAll(byte);
          continue;
        }
        chiudi();
        if (g.tfs != 0) {
          final n = g.font.verticale ? g.avanzamentoTesto * 1000 / g.tfs : -g.avanzamentoTesto * 1000 / (g.tfs * (g.th == 0 ? 1 : g.th));
          if (elementi.isNotEmpty && elementi.last is PdfNumero) {
            elementi[elementi.length - 1] = PdfNumero.reale((elementi.last as PdfNumero).comeReale + n);
          } else {
            elementi.add(PdfNumero.reale(n));
          }
        }
      }
      chiudi();
    }
    if (op.operatore == "'") {
      out.add(Operazione('T*'));
    } else if (op.operatore == '"') {
      out.add(Operazione('Tw', [op.operandi[0]]));
      out.add(Operazione('Tc', [op.operandi[1]]));
      out.add(Operazione('T*'));
    }
    out.add(Operazione('TJ', [PdfArray(elementi)]));
  }
  return out;
}

// ---------------------------------------------------------------------------
// Scrivere il nuovo testo

/// Fornisce i font TrueType incorporabili (per i caratteri fuori dall'alfabeto latino occidentale).
/// Sceglie il carattere TrueType da incorporare quando il font originale non ha le lettere necessarie.
typedef FontIncorporabili = FontTrueType? Function(StileCarattere stile, String testo);

class _Pezzo {
  final String testo;
  final StileCarattere stile;
  _Pezzo(this.testo, this.stile);
}

class _FontScelto {
  final String risorsa;
  final Uint8List Function(String) codifica;
  final double Function(String, double) larghezza;
  final bool fintoGrassetto, fintoCorsivo;
  _FontScelto(this.risorsa, this.codifica, this.larghezza, {this.fintoGrassetto = false, this.fintoCorsivo = false});
}

extension ModificaTesto on PdfDocumento {
  /// Sostituisce il testo del blocco con [testo] (uno stile per carattere). Restituisce false se il blocco non è modificabile.
  bool sostituisciBlocco(BloccoTesto b, TestoPagina t, String testo, List<StileCarattere> stili,
      {Allineamento? allineamento,
      FontIncorporabili? incorporabili,
      double? larghezza,
      double dx = 0,
      double dy = 0,
      double? interlinea,
      OpzioniParagrafo? paragrafo,
      Colore? copri}) {
    if (!b.modificabile) return false;
    final p = pagine()[b.pagina];
    final ops = p.operazioni();
    final via = b.glifi.toSet();
    final nuove = togliGlifi(ops, t.glifi, via);
    p.impostaOperazioni(nuove);
    if (copri != null) {
      // testo di una scansione: si copre quello dell'immagine con il colore della carta
      final r = b.riquadro.allarga(math.max(1.0, (b.stili.isEmpty ? 10 : b.stili.first.dimensione) * 0.12));
      p.aggiungiContenuto(Uint8List.fromList('q ${copri.riempimento} ${formatoNumero(r.x0)} ${formatoNumero(r.y0)} ${formatoNumero(r.larghezza)} ${formatoNumero(r.altezza)} re f Q\n'.codeUnits));
    }
    if (testo.trim().isNotEmpty) {
      scriviTesto(b.pagina, testo, stili, b.ox + dx, b.oy + dy, b.ux, b.uy, larghezza ?? b.larghezza, interlinea ?? b.interlinea, allineamento ?? b.allineamento,
          incorporabili: incorporabili, paragrafo: paragrafo ?? OpzioniParagrafo(spaziatura: b.spaziatura, scala: b.scala));
    }
    return true;
  }

  /// Trova e sostituisci in tutto il documento (o nelle [pagine] indicate), conservando carattere, dimensione
  /// e colore del testo sostituito. Restituisce il numero di sostituzioni.
  int sostituisciTesto(String cerca, String con, TestoPagina Function(int pagina) testo,
      {bool maiuscole = false, bool paroleIntere = false, FontIncorporabili? incorporabili, Iterable<int>? pagine}) {
    if (cerca.isEmpty) return 0;
    var esp = RegExp.escape(cerca);
    if (paroleIntere) esp = '(?<![\\p{L}\\p{N}])$esp(?![\\p{L}\\p{N}])';
    final re = RegExp(esp, caseSensitive: maiuscole, unicode: true);
    var n = 0;
    for (final pg in pagine ?? [for (var i = 0; i < this.pagine().length; i++) i]) {
      final t = testo(pg);
      final blocchi = blocchiTesto(t, pg).where((b) => b.modificabile && re.hasMatch(b.testo)).toList();
      if (blocchi.isEmpty) continue;
      // dal basso verso l'alto: i blocchi sopra non si spostano
      for (final b in blocchi) {
        final nuovoTesto = StringBuffer();
        final nuoviStili = <StileCarattere>[];
        var da = 0;
        for (final m in re.allMatches(b.testo)) {
          nuovoTesto.write(b.testo.substring(da, m.start));
          nuoviStili.addAll(b.stili.sublist(math.min(da, b.stili.length), math.min(m.start, b.stili.length)));
          final stile = m.start < b.stili.length ? b.stili[m.start] : (b.stili.isEmpty ? const StileCarattere() : b.stili.last);
          // la sostituzione segue le maiuscole della parola trovata, se non si distinguono
          var sost = con;
          final trovato = m.group(0)!;
          if (!maiuscole && trovato.isNotEmpty && con.isNotEmpty) {
            if (trovato == trovato.toUpperCase() && trovato != trovato.toLowerCase()) {
              sost = con.toUpperCase();
            } else if (trovato[0] == trovato[0].toUpperCase() && trovato[0] != trovato[0].toLowerCase()) {
              sost = con[0].toUpperCase() + con.substring(1);
            }
          }
          nuovoTesto.write(sost);
          nuoviStili.addAll(List.filled(sost.length, stile));
          da = m.end;
          n++;
        }
        nuovoTesto.write(b.testo.substring(da));
        if (da < b.stili.length) nuoviStili.addAll(b.stili.sublist(da));
        // i glifi tolti sono di questa pagina: dopo ogni blocco si rilegge il testo
        final tt = testo(pg);
        final attuale = blocchiTesto(tt, pg).where((x) => x.modificabile && x.testo == b.testo && (x.ox - b.ox).abs() < 0.5 && (x.oy - b.oy).abs() < 0.5).firstOrNull;
        if (attuale == null) continue;
        sostituisciBlocco(attuale, tt, nuovoTesto.toString(), nuoviStili, incorporabili: incorporabili);
      }
    }
    return n;
  }

  /// Elimina il testo del blocco.
  void eliminaBlocco(BloccoTesto b, TestoPagina t) {
    final p = pagine()[b.pagina];
    p.impostaOperazioni(togliGlifi(p.operazioni(), t.glifi, b.glifi.toSet()));
  }

  /// Scrive testo nuovo sulla pagina: (ox, oy) è l'inizio della prima riga sulla linea di base,
  /// (ux, uy) la direzione del testo, [larghezza] la misura delle righe.
  void scriviTesto(int pagina, String testo, List<StileCarattere> stili, double ox, double oy, double ux, double uy, double larghezza, double interlinea, Allineamento al,
      {FontIncorporabili? incorporabili, OpzioniParagrafo paragrafo = const OpzioniParagrafo()}) {
    final p = pagine()[pagina];
    final op = paragrafo;
    final fs = op.scala / 100;
    final fontRisorse = <String, _FontScelto>{};
    final risorsePagina = dizionario(p.risorse['Font']);
    // font per ogni stile
    String chiave(StileCarattere s) => '${s.risorsa ?? ''}|${s.nomeDesiderato ?? ''}|${s.famiglia}|${s.grassetto}|${s.corsivo}';
    final testoPerChiave = <String, StringBuffer>{};
    for (var i = 0; i < testo.length; i++) {
      final s = i < stili.length ? stili[i] : (stili.isEmpty ? const StileCarattere() : stili.last);
      testoPerChiave.putIfAbsent(chiave(s), () => StringBuffer()).write(testo[i]);
    }
    _FontScelto scegli(StileCarattere s) {
      final k = chiave(s);
      final gia = fontRisorse[k];
      if (gia != null) return gia;
      final tutti = '${testoPerChiave[k]?.toString() ?? ''}${op.elenco != null ? '•0123456789.' : ''}';
      _FontScelto? f;
      // 1. il font originale, se ha tutti i caratteri e la risorsa è nella pagina
      if (s.nomeDesiderato == null && s.font != null && s.risorsa != null && risorsePagina?[s.risorsa!] != null && s.font!.codificaTesto(tutti.replaceAll('\n', '')) != null) {
        final pf = s.font!;
        f = _FontScelto(s.risorsa!, (x) => pf.codificaTesto(x) ?? Uint8List(0), (x, d) {
          final by = pf.codificaTesto(x);
          if (by == null) return 0;
          var w = 0.0;
          for (final g in pf.decodifica(by)) {
            w += g.larghezza;
          }
          return w * d / 1000;
        });
      }
      // 2. il carattere scelto per nome
      if (f == null && s.nomeDesiderato != null) {
        final tt = incorporabili?.call(s, tutti);
        if (tt != null) {
          final rif = incorporaFont(this, tt, tutti);
          final r = p.aggiungiRisorsa('Font', rif, prefisso: 'CxF');
          final vero = tt.peso >= 600 || tt.stile.toLowerCase().contains('bold');
          final veroCorsivo = tt.corsivo || tt.angoloCorsivo != 0;
          f = _FontScelto(r, (x) => codificaIdentita(tt, x), (x, d) => tt.larghezzaTesto(x, d), fintoGrassetto: s.grassetto && !vero, fintoCorsivo: s.corsivo && !veroCorsivo);
        }
      }
      // 3. uno dei font standard (se il font originale non ha un nome riconoscibile fra quelli installati)
      if (f == null && scrivibileInWinAnsi(tutti) && (s.font == null || incorporabili?.call(s, tutti) == null)) {
        final nome = nomeStandard(s.famiglia, grassetto: s.grassetto, corsivo: s.corsivo);
        final r = p.aggiungiRisorsa('Font', PdfDizionario({'Type': const PdfNome('Font'), 'Subtype': const PdfNome('Type1'), 'BaseFont': PdfNome(nome), 'Encoding': const PdfNome('WinAnsiEncoding')}),
            prefisso: 'CxF');
        f = _FontScelto(r, (x) => codificaInWinAnsi(x), (x, d) => larghezzaStandard(nome, x, d));
      }
      // 4. il carattere installato più simile all'originale, incorporato
      if (f == null) {
        final tt = incorporabili?.call(s, tutti);
        if (tt != null) {
          final rif = incorporaFont(this, tt, tutti);
          final r = p.aggiungiRisorsa('Font', rif, prefisso: 'CxF');
          final vero = tt.peso >= 600 || tt.stile.toLowerCase().contains('bold');
          final veroCorsivo = tt.corsivo || tt.angoloCorsivo != 0;
          f = _FontScelto(r, (x) => codificaIdentita(tt, x), (x, d) => tt.larghezzaTesto(x, d), fintoGrassetto: s.grassetto && !vero, fintoCorsivo: s.corsivo && !veroCorsivo);
        } else {
          final nome = nomeStandard(s.famiglia, grassetto: s.grassetto, corsivo: s.corsivo);
          final r = p.aggiungiRisorsa('Font', PdfDizionario({'Type': const PdfNome('Font'), 'Subtype': const PdfNome('Type1'), 'BaseFont': PdfNome(nome), 'Encoding': const PdfNome('WinAnsiEncoding')}),
              prefisso: 'CxF');
          f = _FontScelto(r, (x) => codificaInWinAnsi(x), (x, d) => larghezzaStandard(nome, x, d));
        }
      }
      fontRisorse[k] = f;
      return f;
    }

    // parole con i loro pezzi di stile
    final parole = <List<_Pezzo>>[]; // ogni parola: pezzi consecutivi senza spazi
    final aCapoDopo = <int>{};
    var cur = <_Pezzo>[];
    var buf = StringBuffer();
    StileCarattere? stileBuf;
    void chiudiPezzo() {
      if (buf.isNotEmpty && stileBuf != null) cur.add(_Pezzo(buf.toString(), stileBuf!));
      buf = StringBuffer();
    }

    void chiudiParola() {
      chiudiPezzo();
      if (cur.isNotEmpty) parole.add(cur);
      cur = <_Pezzo>[];
    }

    for (var i = 0; i < testo.length; i++) {
      final c = testo[i];
      final s = i < stili.length ? stili[i] : (stili.isEmpty ? const StileCarattere() : stili.last);
      if (c == ' ' || c == '\t') {
        chiudiParola();
        continue;
      }
      if (c == '\n') {
        chiudiParola();
        aCapoDopo.add(parole.length - 1);
        continue;
      }
      if (stileBuf != null && !s.stessoAspetto(stileBuf!)) chiudiPezzo();
      stileBuf = s;
      buf.write(c);
    }
    chiudiParola();
    double largPezzo(_Pezzo x) => (scegli(x.stile).larghezza(x.testo, x.stile.dimensione) + op.spaziatura * x.testo.length) * fs;
    double largParola(List<_Pezzo> w) => w.fold(0.0, (a, x) => a + largPezzo(x));
    double spazio(List<_Pezzo> w) {
      final s = w.last.stile;
      return (scegli(s).larghezza(' ', s.dimensione) + op.spaziatura) * fs;
    }

    // paragrafi (per i rientri e gli elenchi): una parola è «prima» se apre un paragrafo
    final primaDiParagrafo = <int>{if (parole.isNotEmpty) 0, for (final i in aCapoDopo) i + 1};
    final rientroElenco = op.elenco == null ? 0.0 : (stili.isEmpty ? 12.0 : stili.first.dimensione) * 1.4;
    double inizioRiga(bool primaRiga) => op.rientroSinistro + rientroElenco + (primaRiga && op.elenco == null ? op.rientroPrimaRiga : 0);
    double misura(bool primaRiga) => math.max(10, larghezza - op.rientroDestro - inizioRiga(primaRiga));

    // righe
    final righe = <List<int>>[];
    var riga = <int>[];
    var w = 0.0;
    var primaRiga = true;
    for (var i = 0; i < parole.length; i++) {
      if (primaDiParagrafo.contains(i) && riga.isEmpty) primaRiga = true;
      final lw = largParola(parole[i]);
      final sp = riga.isEmpty ? 0.0 : spazio(parole[riga.last]);
      if (riga.isNotEmpty && w + sp + lw > misura(primaRiga) + 0.5) {
        primaRiga = false;
        righe.add(riga);
        riga = [i];
        w = lw;
      } else {
        riga.add(i);
        w += sp + lw;
      }
      if (aCapoDopo.contains(i)) {
        righe.add(riga);
        riga = [];
        w = 0;
      }
    }
    if (riga.isNotEmpty) righe.add(riga);
    // disegno
    final vx = -uy, vy = ux;
    final c = StringBuffer();
    var y = 0.0;
    var numero = 0;
    for (var r = 0; r < righe.length; r++) {
      final rg = righe[r];
      final apre = rg.isNotEmpty && primaDiParagrafo.contains(rg.first);
      final larghezzaRiga = misura(apre);
      final x0 = inizioRiga(apre);
      if (apre && op.elenco != null && rg.isNotEmpty) {
        // segno dell'elenco, appeso a sinistra del testo
        numero++;
        final s0 = parole[rg.first].first.stile;
        final segno = op.elenco == '•' ? '•' : '$numero.';
        final f = scegli(s0);
        final px = ox + ux * op.rientroSinistro, py = oy + uy * op.rientroSinistro;
        c.write('BT /${f.risorsa} ${formatoNumero(s0.dimensione)} Tf ${s0.colore.riempimento} ');
        c.write('${formatoNumero(ux)} ${formatoNumero(uy)} ${formatoNumero(vx)} ${formatoNumero(vy)} ${formatoNumero(px - vx * y)} ${formatoNumero(py - vy * y)} Tm ');
        c.writeln('${latinoDa(f.codifica(segno))} Tj ET');
      }
      var totale = 0.0;
      for (var k = 0; k < rg.length; k++) {
        totale += largParola(parole[rg[k]]);
        if (k < rg.length - 1) totale += spazio(parole[rg[k]]);
      }
      var x = x0;
      var extra = 0.0;
      final ultima = r == righe.length - 1 || aCapoDopo.contains(rg.isEmpty ? -1 : rg.last);
      switch (al) {
        case Allineamento.centro:
          x = x0 + (larghezzaRiga - totale) / 2;
        case Allineamento.destra:
          x = x0 + larghezzaRiga - totale;
        case Allineamento.giustificato:
          if (!ultima && rg.length > 1) extra = (larghezzaRiga - totale) / (rg.length - 1);
        case Allineamento.sinistra:
          break;
      }
      for (var k = 0; k < rg.length; k++) {
        for (final pz in parole[rg[k]]) {
          final f = scegli(pz.stile);
          final s = pz.stile;
          final px = ox + ux * x - vx * y, py = oy + uy * x - vy * y;
          final inclina = f.fintoCorsivo ? 0.21 : 0.0;
          final a = ux, b = uy, cc = vx + ux * inclina, d = vy + uy * inclina;
          c.write('BT /${f.risorsa} ${formatoNumero(s.dimensione)} Tf ${s.colore.riempimento} ');
          if (op.spaziatura != 0) c.write('${formatoNumero(op.spaziatura)} Tc ');
          if ((op.scala - 100).abs() > 0.01) c.write('${formatoNumero(op.scala)} Tz ');
          if (f.fintoGrassetto) c.write('2 Tr ${s.colore.tratto} ${formatoNumero(s.dimensione / 32)} w ');
          c.write('${formatoNumero(a)} ${formatoNumero(b)} ${formatoNumero(cc)} ${formatoNumero(d)} ${formatoNumero(px)} ${formatoNumero(py)} Tm ');
          c.write(latinoDa(f.codifica(pz.testo)));
          c.writeln(' Tj ET');
          x += largPezzo(pz);
        }
        if (k < rg.length - 1) x += spazio(parole[rg[k]]) + extra;
      }
      y += interlinea;
      if (ultima && r < righe.length - 1) y += op.spazioDopo;
    }
    p.aggiungiContenuto(Uint8List.fromList(c.toString().codeUnits));
  }
}

String latinoDa(Uint8List b) {
  final s = StringBuffer('<');
  for (final c in b) {
    s.write(c.toRadixString(16).padLeft(2, '0'));
  }
  s.write('>');
  return s.toString();
}

// usato dai test: stringa di un'operazione
String descriviOperazioni(List<Operazione> ops) => String.fromCharCodes(scriviContenuto(ops));
