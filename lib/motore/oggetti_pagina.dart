// Oggetti della pagina: gruppi, copia e incolla (anche fra pagine e documenti), forme come contenuto.

import 'dart:math' as math;
import 'dart:typed_data';

import 'annotazioni.dart' show Colore;
import 'contenuto.dart';
import 'copia.dart';
import 'documento.dart';
import 'elementi.dart';
import 'oggetti.dart';
import 'pagine.dart';
import 'scrittore.dart';

const _costruzione = {'m', 'l', 'c', 'v', 'y', 'h', 're', 'W', 'W*'};

/// Oggetti copiati: un XObject Form nel documento di origine, con il suo riquadro sulla pagina.
class AppuntiPdf {
  final PdfDocumento documento;
  final PdfRif forma;
  final Rettangolo riquadro;
  AppuntiPdf(this.documento, this.forma, this.riquadro);
}

enum TipoForma { linea, freccia, rettangolo, ellisse, poligono }

Rettangolo _unione(Iterable<Rettangolo> r) => r.reduce((a, b) => a.unione(b));

extension OggettiPagina on PdfDocumento {
  /// Le operazioni che disegnano l'elemento, autonome (con matrice e stato grafico propri), nello spazio della pagina.
  List<Operazione> _operazioniDi(List<Operazione> ops, ElementoPagina e) {
    List<PdfOggetto> n(List<double> v) => [for (final x in v) PdfNumero.reale(x)];
    final out = <Operazione>[Operazione('q'), Operazione('cm', e.matrice.comeOperandi())];
    if (e.tipo == TipoElemento.tracciato) {
      final t = e.coloreTratto ?? const [0.0], f = e.coloreRiempimento ?? const [0.0];
      out.add(Operazione(t.length == 3 ? 'RG' : (t.length == 4 ? 'K' : 'G'), n(t)));
      out.add(Operazione(f.length == 3 ? 'rg' : (f.length == 4 ? 'k' : 'g'), n(f)));
      final s = e.matrice.scalaMedia == 0 ? 1.0 : e.matrice.scalaMedia;
      out.add(Operazione('w', [PdfNumero.reale(e.spessore / s)]));
      for (var i = e.inizio; i <= e.operazione && i < ops.length; i++) {
        final op = ops[i];
        if (_costruzione.contains(op.operatore) || i == e.operazione || const {'J', 'j', 'M', 'd', 'gs'}.contains(op.operatore)) out.add(op);
      }
    } else {
      for (var i = e.inizio; i <= e.operazione && i < ops.length; i++) {
        out.add(ops[i]);
      }
    }
    out.add(Operazione('Q'));
    return out;
  }

  /// XObject Form con gli elementi dati (restano dove sono nella pagina).
  PdfRif formaDaElementi(int pagina, List<ElementoPagina> el, {bool gruppo = false}) {
    final p = pagine()[pagina];
    final ops = p.operazioni();
    final contenuto = <Operazione>[];
    for (final e in [...el]..sort((a, b) => a.inizio.compareTo(b.inizio))) {
      contenuto.addAll(_operazioniDi(ops, e));
    }
    final r = _unione(el.map((e) => e.riquadro)).allarga(2);
    final risorse = p.ereditato('Resources');
    return aggiungi(nuovoStream(scriviContenuto(contenuto),
        diz: PdfDizionario({
          'Type': const PdfNome('XObject'),
          'Subtype': const PdfNome('Form'),
          'BBox': r.comeArray(),
          if (risorse != null) 'Resources': risorse,
          if (gruppo) 'Codex:Gruppo': const PdfBool(true),
        })));
  }

  void _eliminaTutti(int pagina, List<ElementoPagina> el) {
    // dall'ultimo al primo: gli indici delle operazioni precedenti non cambiano
    for (final e in [...el]..sort((a, b) => b.inizio.compareTo(a.inizio))) {
      eliminaElemento(pagina, e);
    }
  }

  /// Raggruppa gli elementi: diventano un solo oggetto, che si sposta e si ridimensiona insieme.
  void raggruppa(int pagina, List<ElementoPagina> el) {
    if (el.length < 2) return;
    final forma = formaDaElementi(pagina, el, gruppo: true);
    final primo = el.map((e) => e.inizio).reduce(math.min);
    _eliminaTutti(pagina, el);
    final p = pagine()[pagina];
    final nome = p.aggiungiRisorsa('XObject', forma, prefisso: 'CxGr');
    final ops = pagine()[pagina].operazioni();
    final dove = math.min(primo, ops.length);
    // il gruppo prende il posto del primo elemento (stesso ordine di sovrapposizione)
    final pg = pagine()[pagina];
    pg.impostaOperazioni([
      ...ops.sublist(0, dove),
      Operazione('q'),
      Operazione('Do', [PdfNome(nome)]),
      Operazione('Q'),
      ...ops.sublist(dove),
    ]);
  }

  /// true se l'elemento è un gruppo creato con Codex (e quindi si può separare).
  bool eGruppo(int pagina, ElementoPagina e) {
    if (e.tipo != TipoElemento.modulo || e.nomeRisorsa == null) return false;
    final xo = dizionario(pagine()[pagina].risorse['XObject']);
    final f = risolvi(xo?[e.nomeRisorsa!]);
    return f is PdfStream && risolvi(f.dizionario['Codex:Gruppo']).booleano == true;
  }

  /// Separa un gruppo nei suoi elementi.
  void separa(int pagina, ElementoPagina e) {
    if (!eGruppo(pagina, e)) return;
    final p = pagine()[pagina];
    final xo = dizionario(p.risorse['XObject']);
    final f = risolvi(xo![e.nomeRisorsa!]) as PdfStream;
    final interne = leggiContenuto(datiStream(f));
    final m = e.matrice;
    final ops = p.operazioni();
    final out = <Operazione>[];
    for (var i = 0; i < ops.length; i++) {
      if (i >= e.inizio && i <= e.operazione) {
        if (i == e.operazione) {
          out.add(Operazione('q'));
          out.add(Operazione('cm', m.comeOperandi()));
          out.addAll(interne);
          out.add(Operazione('Q'));
        } else {
          out.add(ops[i]);
        }
        continue;
      }
      out.add(ops[i]);
    }
    p.impostaOperazioni(out);
  }

  /// Copia gli elementi (restano nella pagina).
  AppuntiPdf copiaElementi(int pagina, List<ElementoPagina> el) => AppuntiPdf(this, formaDaElementi(pagina, el), _unione(el.map((e) => e.riquadro)));

  /// Incolla gli oggetti copiati (anche da un altro documento), spostati di (dx, dy) rispetto a dove erano.
  void incolla(int pagina, AppuntiPdf a, {double dx = 0, double dy = 0}) {
    var forma = a.forma;
    if (!identical(a.documento, this)) forma = Copiatore(a.documento, this).copia(a.forma) as PdfRif;
    final p = pagine()[pagina];
    final nome = p.aggiungiRisorsa('XObject', forma, prefisso: 'CxIn');
    p.aggiungiContenuto(Uint8List.fromList('q 1 0 0 1 ${formatoNumero(dx)} ${formatoNumero(dy)} cm /$nome Do Q\n'.codeUnits));
  }

  /// Disegna una forma come contenuto della pagina (non come commento). [punti] nello spazio della pagina:
  /// due punti per linea, freccia, rettangolo ed ellisse (angoli opposti), tre o più per il poligono.
  void aggiungiForma(int pagina, TipoForma tipo, List<(double, double)> punti,
      {Colore? tratto = Colore.nero, Colore? riempimento, double spessore = 1.5, bool tratteggio = false, double opacita = 1}) {
    if (punti.length < 2) return;
    final p = pagine()[pagina];
    final b = StringBuffer('q ');
    if (opacita < 1) {
      final gs = p.aggiungiRisorsa('ExtGState', aggiungi(PdfDizionario({'Type': const PdfNome('ExtGState'), 'CA': PdfNumero.reale(opacita), 'ca': PdfNumero.reale(opacita)})), prefisso: 'CxGs');
      b.write('/$gs gs ');
    }
    if (tratto != null) b.write('${tratto.tratto} ');
    if (riempimento != null) b.write('${riempimento.riempimento} ');
    b.write('${formatoNumero(spessore)} w 1 J 1 j ');
    if (tratteggio) b.write('[${formatoNumero(spessore * 3)} ${formatoNumero(spessore * 2)}] 0 d ');
    String n(double v) => formatoNumero(v);
    final (x0, y0) = punti.first;
    final (x1, y1) = punti.last;
    switch (tipo) {
      case TipoForma.linea:
      case TipoForma.freccia:
        b.write('${n(x0)} ${n(y0)} m ${n(x1)} ${n(y1)} l S ');
        if (tipo == TipoForma.freccia) {
          final a = math.atan2(y1 - y0, x1 - x0);
          final l = math.max(8.0, spessore * 5);
          final pa = (x1 - l * math.cos(a - 0.45), y1 - l * math.sin(a - 0.45));
          final pb = (x1 - l * math.cos(a + 0.45), y1 - l * math.sin(a + 0.45));
          final colore = tratto ?? Colore.nero;
          b.write('${colore.riempimento} ${n(x1)} ${n(y1)} m ${n(pa.$1)} ${n(pa.$2)} l ${n(pb.$1)} ${n(pb.$2)} l h f ');
        }
      case TipoForma.rettangolo:
        final r = Rettangolo(x0, y0, x1, y1);
        b.write('${n(r.x0)} ${n(r.y0)} ${n(r.larghezza)} ${n(r.altezza)} re ');
        b.write(_pittura(tratto, riempimento));
      case TipoForma.ellisse:
        final r = Rettangolo(x0, y0, x1, y1);
        final cx = (r.x0 + r.x1) / 2, cy = (r.y0 + r.y1) / 2, rx = r.larghezza / 2, ry = r.altezza / 2;
        const k = 0.5523;
        b.write('${n(cx + rx)} ${n(cy)} m ');
        b.write('${n(cx + rx)} ${n(cy + ry * k)} ${n(cx + rx * k)} ${n(cy + ry)} ${n(cx)} ${n(cy + ry)} c ');
        b.write('${n(cx - rx * k)} ${n(cy + ry)} ${n(cx - rx)} ${n(cy + ry * k)} ${n(cx - rx)} ${n(cy)} c ');
        b.write('${n(cx - rx)} ${n(cy - ry * k)} ${n(cx - rx * k)} ${n(cy - ry)} ${n(cx)} ${n(cy - ry)} c ');
        b.write('${n(cx + rx * k)} ${n(cy - ry)} ${n(cx + rx)} ${n(cy - ry * k)} ${n(cx + rx)} ${n(cy)} c h ');
        b.write(_pittura(tratto, riempimento));
      case TipoForma.poligono:
        b.write('${n(x0)} ${n(y0)} m ');
        for (final (x, y) in punti.skip(1)) {
          b.write('${n(x)} ${n(y)} l ');
        }
        b.write('h ${_pittura(tratto, riempimento)}');
    }
    b.write('Q\n');
    p.aggiungiContenuto(Uint8List.fromList(b.toString().codeUnits));
  }
}

String _pittura(Colore? tratto, Colore? riempimento) => switch ((tratto != null, riempimento != null)) {
      (true, true) => 'B ',
      (true, false) => 'S ',
      (false, true) => 'f ',
      _ => 'n ',
    };
