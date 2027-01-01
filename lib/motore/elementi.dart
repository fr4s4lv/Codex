// Immagini e disegni vettoriali già presenti nelle pagine: riconoscimento, spostamento,
// ridimensionamento, rotazione, capovolgimento, ritaglio, sostituzione, colore e spessore, eliminazione.

import 'dart:math' as math;
import 'dart:typed_data';

import 'annotazioni.dart' show Colore;
import 'contenuto.dart';
import 'documento.dart';
import 'oggetti.dart';
import 'pagine.dart';
import 'scrittore.dart';

enum TipoElemento { immagine, immagineInLinea, tracciato, modulo }

class ElementoPagina {
  final TipoElemento tipo;

  /// Operazione che disegna l'elemento (Do, BI o l'operatore di disegno del tracciato).
  final int operazione;

  /// Prima operazione del tracciato (per i tracciati), altrimenti uguale a [operazione].
  final int inizio;

  /// Matrice che porta il quadrato unitario (immagini) o lo spazio utente (tracciati) nello spazio della pagina.
  final Matrice matrice;
  final Rettangolo riquadro;
  final String? nomeRisorsa;
  final List<double>? coloreTratto, coloreRiempimento;
  final double spessore;
  final bool traccia, riempie;
  ElementoPagina(this.tipo, this.operazione, this.inizio, this.matrice, this.riquadro,
      {this.nomeRisorsa, this.coloreTratto, this.coloreRiempimento, this.spessore = 1, this.traccia = false, this.riempie = false});

  /// I quattro vertici dell'immagine nello spazio della pagina.
  List<(double, double)> get vertici => [matrice.applica(0, 0), matrice.applica(1, 0), matrice.applica(1, 1), matrice.applica(0, 1)];
}

Rettangolo _riquadroDi(Iterable<(double, double)> punti) {
  var x0 = double.infinity, y0 = double.infinity, x1 = -double.infinity, y1 = -double.infinity;
  for (final (x, y) in punti) {
    x0 = math.min(x0, x);
    y0 = math.min(y0, y);
    x1 = math.max(x1, x);
    y1 = math.max(y1, y);
  }
  if (x0 == double.infinity) return const Rettangolo(0, 0, 0, 0);
  return Rettangolo(x0, y0, x1, y1);
}

extension ElementiPagina on PdfDocumento {
  /// Immagini e tracciati disegnati direttamente nel contenuto della pagina.
  List<ElementoPagina> elementi(int indicePagina) {
    final p = pagine()[indicePagina];
    final ops = p.operazioni();
    final xo = dizionario(p.risorse['XObject']);
    final out = <ElementoPagina>[];
    var ctm = Matrice.identita;
    final pila = <(Matrice, List<double>, List<double>, double)>[];
    var tratto = <double>[0], riemp = <double>[0];
    var w = 1.0;
    var inizioTracciato = -1;
    final punti = <(double, double)>[];
    var corrente = (0.0, 0.0);
    var inTesto = false;
    for (var i = 0; i < ops.length; i++) {
      final op = ops[i];
      switch (op.operatore) {
        case 'q':
          pila.add((ctm, tratto, riemp, w));
        case 'Q':
          if (pila.isNotEmpty) (ctm, tratto, riemp, w) = pila.removeLast();
        case 'cm':
          ctm = Matrice.da(op.operandi).per(ctm);
        case 'BT':
          inTesto = true;
        case 'ET':
          inTesto = false;
        case 'w':
          w = op.d(0);
        case 'G':
        case 'RG':
        case 'K':
        case 'SC':
        case 'SCN':
          tratto = [for (final o in op.operandi) if (o is PdfNumero) o.comeReale];
        case 'g':
        case 'rg':
        case 'k':
        case 'sc':
        case 'scn':
          riemp = [for (final o in op.operandi) if (o is PdfNumero) o.comeReale];
        case 'Do':
          final nome = op.nome(0);
          final x = risolvi(xo?[nome ?? '']);
          if (x is PdfStream) {
            final sub = x.dizionario.nome('Subtype');
            if (sub == 'Image') {
              out.add(ElementoPagina(TipoElemento.immagine, i, i, ctm, _riquadroDi([ctm.applica(0, 0), ctm.applica(1, 0), ctm.applica(1, 1), ctm.applica(0, 1)]), nomeRisorsa: nome));
            } else if (sub == 'Form') {
              final bb = Rettangolo.da(risolvi(x.dizionario['BBox']));
              final m = array(x.dizionario['Matrix']);
              final mf = (m != null ? Matrice.da(m.elementi.map(risolvi).toList()) : Matrice.identita).per(ctm);
              if (bb != null) {
                out.add(ElementoPagina(TipoElemento.modulo, i, i, ctm, _riquadroDi([mf.applica(bb.x0, bb.y0), mf.applica(bb.x1, bb.y0), mf.applica(bb.x1, bb.y1), mf.applica(bb.x0, bb.y1)]),
                    nomeRisorsa: nome));
              }
            }
          }
        case 'BI':
          out.add(ElementoPagina(TipoElemento.immagineInLinea, i, i, ctm, _riquadroDi([ctm.applica(0, 0), ctm.applica(1, 0), ctm.applica(1, 1), ctm.applica(0, 1)])));
        case 'm':
        case 're':
          if (inTesto) break;
          if (inizioTracciato < 0) inizioTracciato = i;
          if (op.operatore == 're') {
            final x = op.d(0), y = op.d(1), ww = op.d(2), hh = op.d(3);
            punti.addAll([ctm.applica(x, y), ctm.applica(x + ww, y), ctm.applica(x + ww, y + hh), ctm.applica(x, y + hh)]);
          } else {
            corrente = (op.d(0), op.d(1));
            punti.add(ctm.applica(corrente.$1, corrente.$2));
          }
        case 'l':
          corrente = (op.d(0), op.d(1));
          punti.add(ctm.applica(corrente.$1, corrente.$2));
        case 'c':
          punti.addAll([ctm.applica(op.d(0), op.d(1)), ctm.applica(op.d(2), op.d(3)), ctm.applica(op.d(4), op.d(5))]);
        case 'v':
        case 'y':
          punti.addAll([ctm.applica(op.d(0), op.d(1)), ctm.applica(op.d(2), op.d(3))]);
        case 'S':
        case 's':
        case 'f':
        case 'F':
        case 'f*':
        case 'B':
        case 'B*':
        case 'b':
        case 'b*':
          if (inizioTracciato >= 0 && punti.isNotEmpty) {
            // i tracciati preceduti da un ritaglio (W n) non si trattano come disegni
            final traccia = const {'S', 's', 'B', 'B*', 'b', 'b*'}.contains(op.operatore);
            final riempie = op.operatore != 'S' && op.operatore != 's';
            final r = _riquadroDi(punti).allarga(traccia ? w * ctm.scalaMedia / 2 : 0);
            out.add(ElementoPagina(TipoElemento.tracciato, i, inizioTracciato, ctm, r,
                coloreTratto: tratto, coloreRiempimento: riemp, spessore: w * ctm.scalaMedia, traccia: traccia, riempie: riempie));
          }
          inizioTracciato = -1;
          punti.clear();
        case 'n':
          inizioTracciato = -1;
          punti.clear();
      }
    }
    return out;
  }

  /// Elemento sotto il punto: le immagini prima dei tracciati, l'ultimo disegnato per primo.
  ElementoPagina? elementoIn(List<ElementoPagina> el, double x, double y) {
    for (final tipo in const [TipoElemento.immagine, TipoElemento.immagineInLinea, TipoElemento.modulo, TipoElemento.tracciato]) {
      for (final e in el.reversed) {
        if (e.tipo != tipo) continue;
        final r = e.riquadro.allarga(e.tipo == TipoElemento.tracciato ? 3 : 0);
        // si ignorano gli sfondi grandi quanto la pagina
        if (r.contiene(x, y)) return e;
      }
    }
    return null;
  }

  /// Applica all'elemento la trasformazione [t] (nello spazio della pagina).
  void trasformaElemento(int pagina, ElementoPagina e, Matrice t) => _trasforma(pagina, e, e.matrice.per(t));

  /// L'elemento si ridisegna con [nuova] al posto della sua matrice (CTM × trasformazione).
  void _trasforma(int pagina, ElementoPagina e, Matrice nuova) {
    final p = pagine()[pagina];
    final ops = p.operazioni();
    final inv = e.matrice.inversa();
    if (inv == null) return;
    // X tale che X × CTM = nuova (si applica prima della CTM corrente)
    final x = nuova.per(inv);
    final out = <Operazione>[];
    for (var i = 0; i < ops.length; i++) {
      if (i == e.inizio) {
        out.add(Operazione('q'));
        out.add(Operazione('cm', x.comeOperandi()));
      }
      out.add(ops[i]);
      if (i == e.operazione) out.add(Operazione('Q'));
    }
    p.impostaOperazioni(out);
  }

  /// Sposta l'elemento di (dx, dy) punti.
  void spostaElemento(int pagina, ElementoPagina e, double dx, double dy) => trasformaElemento(pagina, e, Matrice.traslazione(dx, dy));

  /// Ridimensiona l'elemento in modo che il suo riquadro diventi [r].
  void ridimensionaElemento(int pagina, ElementoPagina e, Rettangolo r) {
    final a = e.riquadro;
    if (a.larghezza <= 0 || a.altezza <= 0) return;
    final sx = r.larghezza / a.larghezza, sy = r.altezza / a.altezza;
    final t = Matrice.traslazione(-a.x0, -a.y0).per(Matrice.scala(sx, sy)).per(Matrice.traslazione(r.x0, r.y0));
    trasformaElemento(pagina, e, t);
  }

  /// Ruota l'elemento attorno al suo centro (gradi, in senso orario come si vede).
  void ruotaElemento(int pagina, ElementoPagina e, double gradi) {
    final c = e.riquadro;
    final cx = (c.x0 + c.x1) / 2, cy = (c.y0 + c.y1) / 2;
    final a = -gradi * math.pi / 180;
    final r = Matrice(math.cos(a), math.sin(a), -math.sin(a), math.cos(a), 0, 0);
    trasformaElemento(pagina, e, Matrice.traslazione(-cx, -cy).per(r).per(Matrice.traslazione(cx, cy)));
  }

  /// Capovolge l'elemento (orizzontale o verticale) nel suo riquadro.
  void capovolgiElemento(int pagina, ElementoPagina e, {bool orizzontale = true}) {
    final c = e.riquadro;
    final cx = (c.x0 + c.x1) / 2, cy = (c.y0 + c.y1) / 2;
    final s = orizzontale ? Matrice.scala(-1, 1) : Matrice.scala(1, -1);
    trasformaElemento(pagina, e, Matrice.traslazione(-cx, -cy).per(s).per(Matrice.traslazione(cx, cy)));
  }

  /// Ritaglia un'immagine: [frazione] è la parte da tenere, in coordinate 0..1 dell'immagine (x0, y0, x1, y1; y verso l'alto).
  void ritagliaImmagine(int pagina, ElementoPagina e, Rettangolo frazione) {
    final p = pagine()[pagina];
    final ops = p.operazioni();
    final out = <Operazione>[];
    for (var i = 0; i < ops.length; i++) {
      if (i == e.operazione) {
        // il ritaglio si fa nello spazio dell'immagine (quadrato unitario)
        out.add(Operazione('q'));
        out.add(Operazione('re', PdfArray.numeri([frazione.x0, frazione.y0, frazione.larghezza, frazione.altezza]).elementi));
        out.add(Operazione('W'));
        out.add(Operazione('n'));
        out.add(ops[i]);
        out.add(Operazione('Q'));
        continue;
      }
      out.add(ops[i]);
    }
    p.impostaOperazioni(out);
  }

  /// Toglie l'elemento dalla pagina.
  void eliminaElemento(int pagina, ElementoPagina e) {
    final p = pagine()[pagina];
    final ops = p.operazioni();
    final out = <Operazione>[];
    for (var i = 0; i < ops.length; i++) {
      if (i >= e.inizio && i <= e.operazione) {
        // dei tracciati si tengono gli operatori di stato (colori, spessori) che compaiono in mezzo
        if (e.tipo == TipoElemento.tracciato && !_costruzione.contains(ops[i].operatore) && i != e.operazione) out.add(ops[i]);
        continue;
      }
      out.add(ops[i]);
    }
    p.impostaOperazioni(out);
  }

  /// Porta l'elemento davanti a tutto (o dietro a tutto), con il suo stato grafico.
  void ordineElemento(int pagina, ElementoPagina e, {required bool primoPiano}) {
    final p = pagine()[pagina];
    final ops = p.operazioni();
    final spostate = <Operazione>[Operazione('q'), Operazione('cm', e.matrice.comeOperandi())];
    List<PdfOggetto> n(List<double> v) => [for (final x in v) PdfNumero.reale(x)];
    if (e.tipo == TipoElemento.tracciato) {
      final t = e.coloreTratto ?? const [0.0], f = e.coloreRiempimento ?? const [0.0];
      spostate.add(Operazione(t.length == 3 ? 'RG' : (t.length == 4 ? 'K' : 'G'), n(t)));
      spostate.add(Operazione(f.length == 3 ? 'rg' : (f.length == 4 ? 'k' : 'g'), n(f)));
      final s = e.matrice.scalaMedia == 0 ? 1.0 : e.matrice.scalaMedia;
      spostate.add(Operazione('w', [PdfNumero.reale(e.spessore / s)]));
    }
    final resto = <Operazione>[];
    for (var i = 0; i < ops.length; i++) {
      if (i >= e.inizio && i <= e.operazione) {
        final op = ops[i];
        if (e.tipo != TipoElemento.tracciato || _costruzione.contains(op.operatore) || i == e.operazione) {
          spostate.add(op);
        } else {
          resto.add(op);
          if (!_colore.contains(op.operatore)) spostate.add(op);
        }
        continue;
      }
      resto.add(ops[i]);
    }
    spostate.add(Operazione('Q'));
    if (primoPiano) {
      p.impostaOperazioni([Operazione('q'), ...resto, Operazione('Q'), ...spostate]);
    } else {
      p.impostaOperazioni([...spostate, ...resto]);
    }
  }

  /// Sostituisce l'immagine con un'altra (già aggiunta al documento), nello stesso riquadro.
  void sostituisciImmagine(int pagina, ElementoPagina e, PdfRif nuova) {
    final p = pagine()[pagina];
    final nome = p.aggiungiRisorsa('XObject', nuova, prefisso: 'CxIm');
    final ops = p.operazioni();
    final out = <Operazione>[];
    for (var i = 0; i < ops.length; i++) {
      out.add(i == e.operazione ? Operazione('Do', [PdfNome(nome)]) : ops[i]);
    }
    p.impostaOperazioni(out);
  }

  /// Colore del tratto e/o del riempimento e spessore di un tracciato.
  void stileTracciato(int pagina, ElementoPagina e, {Colore? tratto, Colore? riempimento, double? spessore}) {
    final p = pagine()[pagina];
    final ops = p.operazioni();
    final out = <Operazione>[];
    final s = e.matrice.scalaMedia == 0 ? 1.0 : e.matrice.scalaMedia;
    for (var i = 0; i < ops.length; i++) {
      if (i == e.inizio) {
        out.add(Operazione('q'));
        if (tratto != null) out.add(Operazione('RG', PdfArray.numeri([tratto.r, tratto.g, tratto.b]).elementi));
        if (riempimento != null) out.add(Operazione('rg', PdfArray.numeri([riempimento.r, riempimento.g, riempimento.b]).elementi));
        if (spessore != null) out.add(Operazione('w', [PdfNumero.reale(spessore / s)]));
      }
      // i cambi di colore dentro il tracciato non devono annullare quelli nuovi
      if (i > e.inizio && i < e.operazione && _colore.contains(ops[i].operatore)) continue;
      out.add(ops[i]);
      if (i == e.operazione) out.add(Operazione('Q'));
    }
    p.impostaOperazioni(out);
  }

  /// Aggiunge un'immagine nel riquadro dato (spazio della pagina), con rotazione della pagina rispettata.
  void aggiungiImmagineAPagina(int pagina, PdfRif immagine, Rettangolo r) {
    final p = pagine()[pagina];
    final nome = p.aggiungiRisorsa('XObject', immagine, prefisso: 'CxIm');
    // l'immagine deve apparire diritta anche sulle pagine ruotate
    final rot = p.rotazione;
    Matrice m;
    switch (rot) {
      case 90:
        m = Matrice(0, r.altezza, -r.larghezza, 0, r.x1, r.y0);
      case 180:
        m = Matrice(-r.larghezza, 0, 0, -r.altezza, r.x1, r.y1);
      case 270:
        m = Matrice(0, -r.altezza, r.larghezza, 0, r.x0, r.y1);
      default:
        m = Matrice(r.larghezza, 0, 0, r.altezza, r.x0, r.y0);
    }
    final c = 'q ${m.comeOperandi().map((o) => formatoNumero((o as PdfNumero).valore)).join(' ')} cm /$nome Do Q';
    p.aggiungiContenuto(Uint8List.fromList(c.codeUnits));
  }
}

const _costruzione = {'m', 'l', 'c', 'v', 'y', 'h', 're', 'W', 'W*'};
const _colore = {'G', 'RG', 'K', 'SC', 'SCN', 'g', 'rg', 'k', 'sc', 'scn', 'CS', 'cs', 'w'};
