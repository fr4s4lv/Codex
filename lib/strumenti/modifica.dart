import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../motore.dart';
import '../motore/annotazioni.dart' show Colore;
import '../motore/elementi.dart';
import '../motore/impaginatore.dart' show Allineamento;
import '../motore/modifica_testo.dart';
import '../motore/oggetti_pagina.dart';
import '../servizi/caratteri.dart';
import '../servizi/dizionario.dart';
import '../servizi/font_app.dart';
import '../servizi/sessione.dart';
import '../widget/vista_pagine.dart';

enum StrumentoModifica { seleziona, aggiungiTesto, aggiungiImmagine, forma, collegamento, riconosci }

const nomiModifica = {
  StrumentoModifica.seleziona: 'Modifica testo e oggetti',
  StrumentoModifica.aggiungiTesto: 'Aggiungi testo',
  StrumentoModifica.aggiungiImmagine: 'Aggiungi immagine',
  StrumentoModifica.forma: 'Forme',
  StrumentoModifica.collegamento: 'Collegamento',
  StrumentoModifica.riconosci: 'Riconosci il carattere',
};

const iconeModifica = {
  StrumentoModifica.seleziona: Icons.edit_document,
  StrumentoModifica.aggiungiTesto: Icons.text_fields,
  StrumentoModifica.aggiungiImmagine: Icons.add_photo_alternate_outlined,
  StrumentoModifica.forma: Icons.category_outlined,
  StrumentoModifica.collegamento: Icons.link,
  StrumentoModifica.riconosci: Icons.font_download_outlined,
};

const nomiForme = {
  TipoForma.linea: ('Linea', Icons.horizontal_rule),
  TipoForma.freccia: ('Freccia', Icons.arrow_right_alt),
  TipoForma.rettangolo: ('Rettangolo', Icons.crop_square),
  TipoForma.ellisse: ('Ellisse', Icons.circle_outlined),
};

enum Allinea { sinistra, centroOrizzontale, destra, alto, centroVerticale, basso }

/// Testo in modifica: quello di un blocco esistente oppure uno nuovo.
class TestoInModifica {
  final int pagina;
  final BloccoTesto? blocco;

  /// Per il testo nuovo: origine (linea di base) e larghezza.
  final double ox, oy, larghezza;
  TestoInModifica(this.pagina, this.blocco, {this.ox = 0, this.oy = 0, this.larghezza = 300});
}

/// Colori ricavati dall'immagine di una scansione: carta e inchiostro (e il carattere più simile, se riconosciuto).
typedef PreparaScansione = Future<(Colore carta, Colore inchiostro, String? famiglia)?> Function(BloccoTesto b);

/// Testo copiato (si incolla riscrivendolo, con gli stessi caratteri e colori).
class _TestoCopiato {
  final String testo;
  final List<StileCarattere> stili;
  final double ox, oy, ux, uy, larghezza, interlinea;
  final Allineamento allineamento;
  final OpzioniParagrafo paragrafo;
  _TestoCopiato(BloccoTesto b)
      : testo = b.testo,
        stili = b.stili,
        ox = b.ox,
        oy = b.oy,
        ux = b.ux,
        uy = b.uy,
        larghezza = b.larghezza,
        interlinea = b.interlinea,
        allineamento = b.allineamento,
        paragrafo = OpzioniParagrafo(spaziatura: b.spaziatura, scala: b.scala);
}

/// «Modifica PDF»: testo e oggetti del documento (anche più insieme), testo, immagini e forme nuovi, collegamenti.
class GestoreModifica extends GestoreInterazione {
  final DocumentoAperto doc;
  final Future<void> Function(int pagina, Rettangolo r) aggiungiImmagine;
  final Future<void> Function(int pagina, Rettangolo r) nuovoCollegamento;
  final Future<void> Function(int pagina, Rettangolo r)? riconosciCarattere;
  final PreparaScansione? preparaScansione;
  final int Function()? paginaCorrente;
  final void Function(String)? avviso;
  GestoreModifica({
    required this.doc,
    required this.aggiungiImmagine,
    required this.nuovoCollegamento,
    this.riconosciCarattere,
    this.preparaScansione,
    this.paginaCorrente,
    this.avviso,
  }) {
    doc.addListener(_invalida);
    FontApp.carica();
    RaccoltaCaratteri.istanza.avvia();
    Dizionario.istanza.carica();
  }

  StrumentoModifica strumento = StrumentoModifica.seleziona;
  final Map<int, List<BloccoTesto>> _blocchi = {};
  final Map<int, List<ElementoPagina>> _elementi = {};
  int _versione = -1;

  // selezione (anche di più oggetti insieme, sulla stessa pagina)
  final List<BloccoTesto> blocchiScelti = [];
  final List<ElementoPagina> elementiScelti = [];
  int? paginaScelta;
  TestoInModifica? inModifica;

  BloccoTesto? get bloccoScelto => blocchiScelti.length == 1 && elementiScelti.isEmpty ? blocchiScelti.first : null;
  set bloccoScelto(BloccoTesto? b) {
    blocchiScelti.clear();
    elementiScelti.clear();
    if (b != null) blocchiScelti.add(b);
  }

  ElementoPagina? get elementoScelto => elementiScelti.length == 1 && blocchiScelti.isEmpty ? elementiScelti.first : null;
  set elementoScelto(ElementoPagina? e) {
    blocchiScelti.clear();
    elementiScelti.clear();
    if (e != null) elementiScelti.add(e);
  }

  int get quantiScelti => blocchiScelti.length + elementiScelti.length;
  bool get haSelezione => quantiScelti > 0;
  bool get selezioneMultipla => quantiScelti > 1;

  // forme
  TipoForma forma = TipoForma.rettangolo;
  Colore? coloreTratto = Colore.nero;
  Colore? coloreRiempimento;
  double spessoreForma = 1.5;
  bool tratteggio = false;

  // guide e griglia
  bool griglia = false;
  bool guide = true;
  static const passoGriglia = 14.173; // 5 mm
  final List<double> _guideX = [], _guideY = [];

  // appunti (comuni a tutti i documenti aperti)
  static AppuntiPdf? _appunti;
  static List<_TestoCopiato> _testiCopiati = [];
  static int? _paginaCopiata;
  static DocumentoAperto? _docCopiato;
  bool get puoIncollare => _appunti != null || _testiCopiati.isNotEmpty;

  // trascinamento
  (double, double)? _da, _a;
  int? _paginaGesto;
  int _angolo = -1; // maniglia di ridimensionamento (0..3), -1 = spostamento
  bool _banda = false;
  (double, double) _scatto = (0, 0);

  bool get _desktop => Platform.isMacOS || Platform.isWindows || Platform.isLinux;

  @override
  void dispose() {
    doc.removeListener(_invalida);
    super.dispose();
  }

  void _invalida() {
    if (_versione != doc.versione) {
      _blocchi.clear();
      _elementi.clear();
      _versione = doc.versione;
      blocchiScelti.clear();
      elementiScelti.clear();
    }
  }

  List<BloccoTesto> blocchi(int p) => _blocchi.putIfAbsent(p, () {
        try {
          return blocchiTesto(doc.testo(p), p);
        } catch (_) {
          return const [];
        }
      });

  List<ElementoPagina> elementi(int p) => _elementi.putIfAbsent(p, () {
        try {
          return doc.pdf.elementi(p);
        } catch (_) {
          return const [];
        }
      });

  void scegli(StrumentoModifica s) {
    strumento = s;
    blocchiScelti.clear();
    elementiScelti.clear();
    notifyListeners();
  }

  void aggiornaOpzioni() => notifyListeners();

  @override
  MouseCursor get cursore => switch (strumento) {
        StrumentoModifica.aggiungiTesto => SystemMouseCursors.text,
        StrumentoModifica.seleziona => SystemMouseCursors.basic,
        _ => SystemMouseCursors.precise,
      };

  @override
  bool get catturaTrascinamento => strumento != StrumentoModifica.seleziona || haSelezione || _desktop;

  bool _sfondo(int pagina, ElementoPagina e) {
    final pg = doc.pagine[pagina];
    return e.riquadro.larghezza > pg.cropBox.larghezza * 0.95 && e.riquadro.altezza > pg.cropBox.altezza * 0.95;
  }

  /// L'oggetto (blocco di testo o elemento) sotto il punto.
  Object? _oggettoIn(int pagina, double x, double y) {
    final b = bloccoIn(blocchi(pagina), x, y);
    if (b != null) return b;
    final e = doc.pdf.elementoIn(elementi(pagina), x, y);
    if (e != null && !_sfondo(pagina, e)) return e;
    return null;
  }

  bool _scelto(Object o) => o is BloccoTesto ? blocchiScelti.contains(o) : elementiScelti.contains(o);

  void _scegliIn(int pagina, double x, double y, {bool aggiungi = false}) {
    final o = _oggettoIn(pagina, x, y);
    if (!aggiungi || paginaScelta != pagina) {
      blocchiScelti.clear();
      elementiScelti.clear();
    }
    paginaScelta = pagina;
    if (o is BloccoTesto) {
      if (aggiungi && blocchiScelti.contains(o)) {
        blocchiScelti.remove(o);
      } else {
        blocchiScelti.add(o);
      }
    } else if (o is ElementoPagina) {
      if (aggiungi && elementiScelti.contains(o)) {
        elementiScelti.remove(o);
      } else {
        elementiScelti.add(o);
      }
    }
    notifyListeners();
  }

  bool get _tastoAggiungi => HardwareKeyboard.instance.isShiftPressed || HardwareKeyboard.instance.isMetaPressed || HardwareKeyboard.instance.isControlPressed;

  @override
  void tocco(int pagina, double x, double y) {
    if (inModifica != null) return;
    switch (strumento) {
      case StrumentoModifica.seleziona:
        _scegliIn(pagina, x, y, aggiungi: _tastoAggiungi);
      case StrumentoModifica.aggiungiTesto:
        final pg = doc.pagine[pagina];
        final w = math.min(320.0, pg.cropBox.x1 - x - 20);
        inModifica = TestoInModifica(pagina, null, ox: x, oy: y - 12, larghezza: math.max(80, w));
        notifyListeners();
      case StrumentoModifica.aggiungiImmagine:
        aggiungiImmagine(pagina, Rettangolo(x, y - 150, x + 200, y));
      case StrumentoModifica.forma:
        // un tocco: forma di misura normale
        final (w, h) = forma == TipoForma.linea || forma == TipoForma.freccia ? (120.0, 0.0) : (120.0, 80.0);
        _creaForma(pagina, (x - w / 2, y + h / 2), (x + w / 2, y - h / 2));
      case StrumentoModifica.collegamento:
      case StrumentoModifica.riconosci:
        break;
    }
  }

  @override
  void doppioTocco(int pagina, double x, double y) {
    final b = bloccoIn(blocchi(pagina), x, y);
    if (b != null) apriEditor(b);
  }

  void apriEditor(BloccoTesto b) {
    if (!b.modificabile) return;
    inModifica = TestoInModifica(b.pagina, b);
    bloccoScelto = b;
    paginaScelta = b.pagina;
    notifyListeners();
  }

  void chiudiEditor() {
    inModifica = null;
    notifyListeners();
  }

  Future<void> confermaTesto(String testo, List<StileCarattere> stili, Allineamento al, {OpzioniParagrafo? paragrafo, double? interlinea}) async {
    final m = inModifica;
    inModifica = null;
    notifyListeners();
    if (m == null) return;
    final b = m.blocco;
    if (b != null) {
      final stessoParagrafo = paragrafo == null || (paragrafo.elenco == null && paragrafo.rientroSinistro == 0 && paragrafo.rientroDestro == 0 && paragrafo.rientroPrimaRiga == 0 && paragrafo.spazioDopo == 0 && (paragrafo.scala - b.scala).abs() < 0.01 && (paragrafo.spaziatura - b.spaziatura).abs() < 0.001);
      if (testo == b.testo && al == b.allineamento && _stessiStili(stili, b.stili) && stessoParagrafo && (interlinea == null || (interlinea - b.interlinea).abs() < 0.01) && !b.riconosciuto) return;
      Colore? copri;
      var st = stili;
      if (b.riconosciuto && preparaScansione != null) {
        // testo di una scansione: si copre quello dell'immagine e si scrive quello nuovo, visibile, con i colori della pagina
        final r = await preparaScansione!(b);
        if (r != null) {
          final (carta, inchiostro, famiglia) = r;
          copri = carta;
          st = [for (final s in stili) StileCarattere(famiglia: s.famiglia, grassetto: s.grassetto, corsivo: s.corsivo, dimensione: s.dimensione, colore: inchiostro, nomeDesiderato: s.nomeDesiderato ?? famiglia)];
        }
      }
      final t = doc.testo(b.pagina);
      await doc.modifica('Modifica testo', () => doc.pdf.sostituisciBlocco(b, t, testo, st, allineamento: al, incorporabili: FontApp.per, paragrafo: paragrafo, interlinea: interlinea, copri: copri));
    } else if (testo.trim().isNotEmpty) {
      final d = stili.isEmpty ? 12.0 : stili.first.dimensione;
      await doc.modifica('Aggiungi testo', () {
        final pg = doc.pagine[m.pagina];
        // il testo nuovo segue la rotazione della pagina, così appare diritto
        final (ux, uy) = switch (pg.rotazione) { 90 => (0.0, 1.0), 180 => (-1.0, 0.0), 270 => (0.0, -1.0), _ => (1.0, 0.0) };
        doc.pdf.scriviTesto(m.pagina, testo, stili, m.ox, m.oy, ux, uy, m.larghezza, interlinea ?? d * 1.2, al, incorporabili: FontApp.per, paragrafo: paragrafo ?? const OpzioniParagrafo());
      });
    }
  }

  bool _stessiStili(List<StileCarattere> a, List<StileCarattere> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!a[i].stessoAspetto(b[i])) return false;
    }
    return true;
  }

  // ---------------------------------------------------------------- operazioni sulla selezione

  BloccoTesto? _ritrovaBlocco(TestoPagina t, int pg, BloccoTesto b) {
    for (final x in blocchiTesto(t, pg)) {
      if (x.testo == b.testo && (x.ox - b.ox).abs() < 0.6 && (x.oy - b.oy).abs() < 0.6) return x;
    }
    return null;
  }

  ElementoPagina? _ritrovaElemento(List<ElementoPagina> el, ElementoPagina e) {
    for (final x in el) {
      if (x.tipo == e.tipo && x.nomeRisorsa == e.nomeRisorsa && (x.riquadro.x0 - e.riquadro.x0).abs() < 0.6 && (x.riquadro.y0 - e.riquadro.y0).abs() < 0.6 && (x.riquadro.x1 - e.riquadro.x1).abs() < 0.6) {
        return x;
      }
    }
    return null;
  }

  /// Sposta ogni oggetto della selezione del proprio scostamento (testo prima, poi gli oggetti dall'ultimo al primo).
  Future<void> _trasla(String descrizione, int pg, Map<Object, (double, double)> spostamenti) async {
    if (spostamenti.isEmpty) return;
    final bb = [for (final o in spostamenti.keys) if (o is BloccoTesto) o];
    final ee = [for (final o in spostamenti.keys) if (o is ElementoPagina) o];
    blocchiScelti.clear();
    elementiScelti.clear();
    await doc.modifica(descrizione, () {
      for (final b in bb) {
        final t = EstrattoreTesto(doc.pdf).estrai(doc.pdf.pagine()[pg]);
        final att = _ritrovaBlocco(t, pg, b);
        if (att == null) continue;
        final (dx, dy) = spostamenti[b]!;
        doc.pdf.sostituisciBlocco(att, t, att.testo, att.stili, incorporabili: FontApp.per, dx: dx, dy: dy, paragrafo: OpzioniParagrafo(spaziatura: att.spaziatura, scala: att.scala));
      }
      final el = doc.pdf.elementi(pg);
      final trovati = <(ElementoPagina, (double, double))>[
        for (final e in ee)
          if (_ritrovaElemento(el, e) case final x?) (x, spostamenti[e]!),
      ]..sort((a, b) => b.$1.inizio.compareTo(a.$1.inizio));
      for (final (e, (dx, dy)) in trovati) {
        doc.pdf.spostaElemento(pg, e, dx, dy);
      }
    }, testoCambiato: bb.isNotEmpty);
  }

  Rettangolo _riquadroOggetto(Object o) => o is BloccoTesto ? o.riquadro : (o as ElementoPagina).riquadro;
  List<Object> get _selezione => [...blocchiScelti, ...elementiScelti];

  Rettangolo? get riquadroSelezione {
    final s = _selezione;
    if (s.isEmpty) return null;
    return s.map(_riquadroOggetto).reduce((a, b) => a.unione(b));
  }

  /// Allinea gli oggetti scelti fra loro (uno solo: alla pagina).
  Future<void> allinea(Allinea a) async {
    final pg = paginaScelta;
    final s = _selezione;
    if (pg == null || s.isEmpty) return;
    final rif = s.length == 1 ? doc.pagine[pg].cropBox : riquadroSelezione!;
    final mappa = <Object, (double, double)>{};
    for (final o in s) {
      final r = _riquadroOggetto(o);
      mappa[o] = switch (a) {
        Allinea.sinistra => (rif.x0 - r.x0, 0.0),
        Allinea.destra => (rif.x1 - r.x1, 0.0),
        Allinea.centroOrizzontale => ((rif.x0 + rif.x1) / 2 - (r.x0 + r.x1) / 2, 0.0),
        Allinea.alto => (0.0, rif.y1 - r.y1),
        Allinea.basso => (0.0, rif.y0 - r.y0),
        Allinea.centroVerticale => (0.0, (rif.y0 + rif.y1) / 2 - (r.y0 + r.y1) / 2),
      };
    }
    mappa.removeWhere((_, v) => v.$1.abs() < 0.05 && v.$2.abs() < 0.05);
    await _trasla('Allinea', pg, mappa);
  }

  /// Distribuisce gli oggetti scelti con spazi uguali (in orizzontale o in verticale).
  Future<void> distribuisci({required bool orizzontale}) async {
    final pg = paginaScelta;
    final s = _selezione;
    if (pg == null || s.length < 3) return;
    final ordinati = [...s]..sort((a, b) => orizzontale ? _riquadroOggetto(a).x0.compareTo(_riquadroOggetto(b).x0) : _riquadroOggetto(b).y1.compareTo(_riquadroOggetto(a).y1));
    final misure = ordinati.map((o) => orizzontale ? _riquadroOggetto(o).larghezza : _riquadroOggetto(o).altezza).fold(0.0, (a, b) => a + b);
    final primo = _riquadroOggetto(ordinati.first), ultimo = _riquadroOggetto(ordinati.last);
    final totale = orizzontale ? ultimo.x1 - primo.x0 : primo.y1 - ultimo.y0;
    final spazio = (totale - misure) / (ordinati.length - 1);
    var pos = orizzontale ? primo.x0 : primo.y1;
    final mappa = <Object, (double, double)>{};
    for (final o in ordinati) {
      final r = _riquadroOggetto(o);
      if (orizzontale) {
        mappa[o] = (pos - r.x0, 0.0);
        pos += r.larghezza + spazio;
      } else {
        mappa[o] = (0.0, pos - r.y1);
        pos -= r.altezza + spazio;
      }
    }
    mappa.removeWhere((_, v) => v.$1.abs() < 0.05 && v.$2.abs() < 0.05);
    await _trasla('Distribuisci', pg, mappa);
  }

  Future<void> raggruppa() async {
    final pg = paginaScelta;
    if (pg == null || elementiScelti.length < 2) {
      avviso?.call('Per raggruppare servono almeno due oggetti (immagini o disegni)');
      return;
    }
    final ee = [...elementiScelti];
    if (blocchiScelti.isNotEmpty) avviso?.call('Il testo resta fuori dal gruppo e si può ancora modificare');
    blocchiScelti.clear();
    elementiScelti.clear();
    await doc.modifica('Raggruppa', () => doc.pdf.raggruppa(pg, ee), testoCambiato: false);
  }

  bool get puoSeparare {
    final e = elementoScelto, pg = paginaScelta;
    return e != null && pg != null && doc.pdf.eGruppo(pg, e);
  }

  Future<void> separa() async {
    final e = elementoScelto, pg = paginaScelta;
    if (e == null || pg == null) return;
    elementiScelti.clear();
    await doc.modifica('Separa il gruppo', () => doc.pdf.separa(pg, e), testoCambiato: false);
  }

  void copia() {
    final pg = paginaScelta;
    if (pg == null || !haSelezione) return;
    _appunti = elementiScelti.isEmpty ? null : doc.pdf.copiaElementi(pg, elementiScelti);
    _testiCopiati = [for (final b in blocchiScelti) _TestoCopiato(b)];
    _paginaCopiata = pg;
    _docCopiato = doc;
    notifyListeners();
  }

  Future<void> taglia() async {
    copia();
    await elimina();
  }

  /// Incolla sulla pagina scelta (o su quella visibile): nella stessa pagina un poco spostato, altrove nella stessa posizione.
  Future<void> incolla({int? pagina}) async {
    final pg = pagina ?? paginaScelta ?? paginaCorrente?.call() ?? 0;
    if (!puoIncollare) return;
    final stesso = identical(_docCopiato, doc) && _paginaCopiata == pg;
    final dx = stesso ? 12.0 : 0.0, dy = stesso ? -12.0 : 0.0;
    final a = _appunti;
    final testi = [..._testiCopiati];
    await doc.modifica('Incolla', () {
      if (a != null) doc.pdf.incolla(pg, a, dx: dx, dy: dy);
      for (final t in testi) {
        // i font della pagina di origine potrebbero non esserci qui: si sceglie di nuovo il carattere
        final stili = stesso ? t.stili : [for (final s in t.stili) StileCarattere(famiglia: s.famiglia, grassetto: s.grassetto, corsivo: s.corsivo, dimensione: s.dimensione, colore: s.colore, nomeDesiderato: s.nomeDesiderato ?? (s.font == null ? null : nomePulito(s.font!.nomeBase).$1))];
        doc.pdf.scriviTesto(pg, t.testo, stili, t.ox + dx, t.oy + dy, t.ux, t.uy, t.larghezza, t.interlinea, t.allineamento, incorporabili: FontApp.per, paragrafo: t.paragrafo);
      }
    }, testoCambiato: testi.isNotEmpty);
    paginaScelta = pg;
  }

  Future<void> duplica() async {
    copia();
    await incolla();
  }

  void selezionaTutto(int pagina) {
    paginaScelta = pagina;
    blocchiScelti
      ..clear()
      ..addAll(blocchi(pagina).where((b) => b.modificabile));
    elementiScelti
      ..clear()
      ..addAll(elementi(pagina).where((e) => !_sfondo(pagina, e)));
    notifyListeners();
  }

  Future<void> elimina() async {
    final pg = paginaScelta;
    if (pg == null || !haSelezione) return;
    final bb = [...blocchiScelti], ee = [...elementiScelti];
    blocchiScelti.clear();
    elementiScelti.clear();
    await doc.modifica(quantiScelti > 1 || bb.length + ee.length > 1 ? 'Elimina gli oggetti' : (bb.isNotEmpty ? 'Elimina testo' : 'Elimina oggetto'), () {
      for (final b in bb) {
        final t = EstrattoreTesto(doc.pdf).estrai(doc.pdf.pagine()[pg]);
        final att = _ritrovaBlocco(t, pg, b);
        if (att != null) doc.pdf.eliminaBlocco(att, t);
      }
      final el = doc.pdf.elementi(pg);
      final trovati = [for (final e in ee) _ritrovaElemento(el, e)].whereType<ElementoPagina>().toList()..sort((a, b) => b.inizio.compareTo(a.inizio));
      for (final e in trovati) {
        doc.pdf.eliminaElemento(pg, e);
      }
    }, testoCambiato: bb.isNotEmpty);
  }

  Future<void> operazioneElemento(String descrizione, void Function(int pagina, ElementoPagina e) f) async {
    final e = elementoScelto, p = paginaScelta;
    if (e == null || p == null) return;
    elementiScelti.clear();
    await doc.modifica(descrizione, () => f(p, e));
  }

  Future<void> _creaForma(int pagina, (double, double) a, (double, double) b) async {
    var fine = b;
    if (HardwareKeyboard.instance.isShiftPressed) {
      final dx = b.$1 - a.$1, dy = b.$2 - a.$2;
      if (forma == TipoForma.linea || forma == TipoForma.freccia) {
        // a 45° in 45°
        final ang = (math.atan2(dy, dx) / (math.pi / 4)).round() * (math.pi / 4);
        final l = math.sqrt(dx * dx + dy * dy);
        fine = (a.$1 + l * math.cos(ang), a.$2 + l * math.sin(ang));
      } else {
        final l = math.max(dx.abs(), dy.abs());
        fine = (a.$1 + l * dx.sign, a.$2 + l * dy.sign);
      }
    }
    final linea = forma == TipoForma.linea || forma == TipoForma.freccia;
    await doc.modifica(nomiForme[forma]!.$1, () {
      doc.pdf.aggiungiForma(pagina, forma, [a, fine], tratto: coloreTratto ?? (linea ? Colore.nero : null), riempimento: linea ? null : coloreRiempimento, spessore: spessoreForma, tratteggio: tratteggio);
    }, testoCambiato: false);
  }

  // ---------------------------------------------------------------- guide

  /// Scostamento che porta il riquadro [r] ad allinearsi a margini, centro della pagina, altri oggetti o griglia.
  (double, double) _aggancia(int pg, Rettangolo r) {
    _guideX.clear();
    _guideY.clear();
    if (!guide && !griglia) return (0, 0);
    final c = doc.pagine[pg].cropBox;
    const tolleranza = 5.0;
    final xs = <double>[], ys = <double>[];
    if (guide) {
      xs.addAll([c.x0, c.x1, (c.x0 + c.x1) / 2, c.x0 + 36, c.x1 - 36]);
      ys.addAll([c.y0, c.y1, (c.y0 + c.y1) / 2, c.y0 + 36, c.y1 - 36]);
      final scelti = _selezione.toSet();
      for (final b in blocchi(pg)) {
        if (scelti.contains(b)) continue;
        xs.addAll([b.riquadro.x0, b.riquadro.x1]);
        ys.addAll([b.riquadro.y0, b.riquadro.y1, b.oy]);
      }
      for (final e in elementi(pg)) {
        if (scelti.contains(e) || _sfondo(pg, e)) continue;
        xs.addAll([e.riquadro.x0, e.riquadro.x1, (e.riquadro.x0 + e.riquadro.x1) / 2]);
        ys.addAll([e.riquadro.y0, e.riquadro.y1, (e.riquadro.y0 + e.riquadro.y1) / 2]);
      }
    }
    double? migliore(List<double> punti, List<double> bersagli, List<double> guideUsate) {
      double? d;
      double? g;
      for (final p in punti) {
        for (final b in bersagli) {
          final x = b - p;
          if (x.abs() <= tolleranza && (d == null || x.abs() < d.abs())) {
            d = x;
            g = b;
          }
        }
      }
      if (g != null) guideUsate.add(g);
      return d;
    }

    var dx = migliore([r.x0, (r.x0 + r.x1) / 2, r.x1], xs, _guideX);
    var dy = migliore([r.y0, (r.y0 + r.y1) / 2, r.y1], ys, _guideY);
    if (griglia) {
      dx ??= ((r.x0 - c.x0) / passoGriglia).round() * passoGriglia + c.x0 - r.x0;
      dy ??= ((r.y1 - c.y1) / passoGriglia).round() * passoGriglia + c.y1 - r.y1;
    }
    return (dx ?? 0, dy ?? 0);
  }

  // ---------------------------------------------------------------- gesti

  @override
  void inizio(int pagina, double x, double y) {
    _paginaGesto = pagina;
    _da = (x, y);
    _a = (x, y);
    _angolo = -1;
    _banda = false;
    _scatto = (0, 0);
    if (strumento == StrumentoModifica.seleziona) {
      final e = elementoScelto;
      if (e != null && paginaScelta == pagina) {
        final r = e.riquadro;
        final angoli = [(r.x0, r.y0), (r.x1, r.y0), (r.x1, r.y1), (r.x0, r.y1)];
        final tolleranza = math.max(6.0, math.min(r.larghezza, r.altezza) * 0.12);
        for (var i = 0; i < 4; i++) {
          if ((angoli[i].$1 - x).abs() < tolleranza && (angoli[i].$2 - y).abs() < tolleranza) _angolo = i;
        }
      }
      if (_angolo < 0) {
        final dentro = paginaScelta == pagina && _selezione.any((o) => _riquadroOggetto(o).allarga(3).contiene(x, y));
        if (!dentro) {
          final o = _oggettoIn(pagina, x, y);
          if (o != null) {
            if (!_scelto(o)) _scegliIn(pagina, x, y, aggiungi: _tastoAggiungi);
          } else {
            // su uno spazio vuoto: riquadro di selezione
            if (!_tastoAggiungi) {
              blocchiScelti.clear();
              elementiScelti.clear();
            }
            paginaScelta = pagina;
            _banda = true;
          }
        }
      }
    }
    notifyListeners();
  }

  @override
  void movimento(int pagina, double x, double y) {
    if (_paginaGesto != pagina) return;
    _a = (x, y);
    if (strumento == StrumentoModifica.seleziona && !_banda && _angolo < 0 && haSelezione && _da != null) {
      final r = riquadroSelezione!;
      final dx = x - _da!.$1, dy = y - _da!.$2;
      _scatto = _aggancia(pagina, Rettangolo(r.x0 + dx, r.y0 + dy, r.x1 + dx, r.y1 + dy));
    }
    notifyListeners();
  }

  @override
  void annullaGesto() {
    _paginaGesto = null;
    _da = _a = null;
    _banda = false;
    _guideX.clear();
    _guideY.clear();
    notifyListeners();
  }

  @override
  void fine() async {
    final pg = _paginaGesto, da = _da, a = _a;
    final banda = _banda;
    final scatto = _scatto;
    _paginaGesto = null;
    _da = _a = null;
    _banda = false;
    _guideX.clear();
    _guideY.clear();
    notifyListeners();
    if (pg == null || da == null || a == null) return;
    final dx = a.$1 - da.$1 + scatto.$1, dy = a.$2 - da.$2 + scatto.$2;
    final r = Rettangolo(da.$1, da.$2, a.$1, a.$2);
    switch (strumento) {
      case StrumentoModifica.seleziona:
        if (banda) {
          if (r.larghezza < 2 && r.altezza < 2) return;
          for (final b in blocchi(pg)) {
            if (b.modificabile && b.riquadro.sovrapposto(r) && !blocchiScelti.contains(b)) blocchiScelti.add(b);
          }
          for (final e in elementi(pg)) {
            if (!_sfondo(pg, e) && e.riquadro.sovrapposto(r) && !elementiScelti.contains(e)) elementiScelti.add(e);
          }
          paginaScelta = pg;
          notifyListeners();
          return;
        }
        if ((a.$1 - da.$1).abs() < 0.5 && (a.$2 - da.$2).abs() < 0.5) return;
        final e = elementoScelto;
        if (e != null && _angolo >= 0) {
          elementiScelti.clear();
          final q = _riquadroRidimensionato(e.riquadro, _angolo, a.$1 - da.$1, a.$2 - da.$2);
          await doc.modifica('Ridimensiona', () => doc.pdf.ridimensionaElemento(pg, e, q));
        } else if (haSelezione) {
          await _trasla(selezioneMultipla ? 'Sposta gli oggetti' : (bloccoScelto != null ? 'Sposta testo' : 'Sposta'), pg, {for (final o in _selezione) o: (dx, dy)});
        }
      case StrumentoModifica.aggiungiTesto:
        if (r.larghezza > 10) {
          inModifica = TestoInModifica(pg, null, ox: r.x0, oy: r.y1 - 12, larghezza: r.larghezza);
          notifyListeners();
        }
      case StrumentoModifica.aggiungiImmagine:
        if (r.larghezza > 5 && r.altezza > 5) await aggiungiImmagine(pg, r);
      case StrumentoModifica.forma:
        if ((a.$1 - da.$1).abs() > 3 || (a.$2 - da.$2).abs() > 3) await _creaForma(pg, da, a);
      case StrumentoModifica.collegamento:
        if (r.larghezza > 3 && r.altezza > 3) await nuovoCollegamento(pg, r);
      case StrumentoModifica.riconosci:
        if (r.larghezza > 8 && r.altezza > 4) await riconosciCarattere?.call(pg, r);
    }
  }

  Rettangolo _riquadroRidimensionato(Rettangolo r, int angolo, double dx, double dy) {
    var x0 = r.x0, y0 = r.y0, x1 = r.x1, y1 = r.y1;
    switch (angolo) {
      case 0:
        x0 += dx;
        y0 += dy;
      case 1:
        x1 += dx;
        y0 += dy;
      case 2:
        x1 += dx;
        y1 += dy;
      case 3:
        x0 += dx;
        y1 += dy;
    }
    // le proporzioni si conservano, tranne con il tasto Maiusc
    if (!HardwareKeyboard.instance.isShiftPressed) {
      final w = (x1 - x0).abs(), h = (y1 - y0).abs();
      final p = r.larghezza / math.max(0.001, r.altezza);
      if (w / math.max(0.001, h) > p) {
        final nw = h * p;
        if (angolo == 0 || angolo == 3) {
          x0 = x1 - nw;
        } else {
          x1 = x0 + nw;
        }
      } else {
        final nh = w / p;
        if (angolo == 0 || angolo == 1) {
          y0 = y1 - nh;
        } else {
          y1 = y0 + nh;
        }
      }
    }
    return Rettangolo(x0, y0, x1, y1);
  }

  @override
  KeyEventResult tasto(KeyEvent e) {
    if (e is! KeyDownEvent || inModifica != null) return KeyEventResult.ignored;
    final comando = HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed;
    final k = e.logicalKey;
    if (comando) {
      if (k == LogicalKeyboardKey.keyC && haSelezione) {
        copia();
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.keyX && haSelezione) {
        taglia();
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.keyV && puoIncollare) {
        incolla();
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.keyD && haSelezione) {
        duplica();
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.keyG) {
        HardwareKeyboard.instance.isShiftPressed ? separa() : raggruppa();
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.keyA && strumento == StrumentoModifica.seleziona) {
        selezionaTutto(paginaScelta ?? paginaCorrente?.call() ?? 0);
        return KeyEventResult.handled;
      }
    }
    if (haSelezione && (k == LogicalKeyboardKey.delete || k == LogicalKeyboardKey.backspace)) {
      elimina();
      return KeyEventResult.handled;
    }
    if (bloccoScelto != null && k == LogicalKeyboardKey.enter) {
      apriEditor(bloccoScelto!);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.escape && haSelezione) {
      blocchiScelti.clear();
      elementiScelti.clear();
      notifyListeners();
      return KeyEventResult.handled;
    }
    // frecce: spostamento fine (con Maiusc di 10 punti)
    final passo = HardwareKeyboard.instance.isShiftPressed ? 10.0 : 1.0;
    final (dx, dy) = switch (k) {
      LogicalKeyboardKey.arrowLeft => (-passo, 0.0),
      LogicalKeyboardKey.arrowRight => (passo, 0.0),
      LogicalKeyboardKey.arrowUp => (0.0, passo),
      LogicalKeyboardKey.arrowDown => (0.0, -passo),
      _ => (0.0, 0.0),
    };
    if ((dx != 0 || dy != 0) && haSelezione && paginaScelta != null) {
      _trasla('Sposta', paginaScelta!, {for (final o in _selezione) o: (dx, dy)});
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void disegna(Canvas canvas, int pagina, Matrice m) {
    Offset o(double x, double y) {
      final (a, b) = m.applica(x, y);
      return Offset(a, b);
    }

    Rect rect(Rettangolo r) => Rect.fromPoints(o(r.x0, r.y0), o(r.x1, r.y1));
    final tenue = Paint()
      ..color = const Color(0x552E6BE6)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;
    final scansione = Paint()
      ..color = const Color(0x99E8701A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9;
    final forte = Paint()
      ..color = const Color(0xFF2E6BE6)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    // griglia
    if (griglia) {
      final c = doc.pagine[pagina].cropBox;
      final g = Paint()
        ..color = const Color(0x222E6BE6)
        ..strokeWidth = 0.6;
      for (var x = c.x0; x <= c.x1; x += passoGriglia) {
        canvas.drawLine(o(x, c.y0), o(x, c.y1), g);
      }
      for (var y = c.y1; y >= c.y0; y -= passoGriglia) {
        canvas.drawLine(o(c.x0, y), o(c.x1, y), g);
      }
    }
    if (strumento == StrumentoModifica.seleziona && inModifica == null) {
      for (final b in blocchi(pagina)) {
        if (!b.modificabile) continue;
        canvas.drawRect(rect(b.riquadro).inflate(1.5), b.riconosciuto ? scansione : tenue);
      }
    }
    final trascina = _paginaGesto == pagina && _da != null && _a != null;
    final dx = trascina ? _a!.$1 - _da!.$1 + _scatto.$1 : 0.0, dy = trascina ? _a!.$2 - _da!.$2 + _scatto.$2 : 0.0;
    final sposta = trascina && !_banda && _angolo < 0 && strumento == StrumentoModifica.seleziona;
    if (paginaScelta == pagina && inModifica == null) {
      for (final b in blocchiScelti) {
        final r = b.riquadro;
        canvas.drawRect(rect(sposta ? Rettangolo(r.x0 + dx, r.y0 + dy, r.x1 + dx, r.y1 + dy) : r).inflate(2), forte);
      }
      for (final e in elementiScelti) {
        var r = e.riquadro;
        if (trascina && strumento == StrumentoModifica.seleziona && !_banda) {
          r = _angolo >= 0 && elementoScelto != null ? _riquadroRidimensionato(r, _angolo, _a!.$1 - _da!.$1, _a!.$2 - _da!.$2) : Rettangolo(r.x0 + dx, r.y0 + dy, r.x1 + dx, r.y1 + dy);
        }
        final q = rect(r);
        canvas.drawRect(q, forte);
        if (elementoScelto != null) {
          for (final p in [q.topLeft, q.topRight, q.bottomLeft, q.bottomRight]) {
            canvas.drawRect(Rect.fromCenter(center: p, width: 9, height: 9), Paint()..color = Colors.white);
            canvas.drawRect(Rect.fromCenter(center: p, width: 9, height: 9), forte);
          }
        }
      }
      // riquadro dell'insieme
      if (selezioneMultipla) {
        var r = riquadroSelezione!;
        if (sposta) r = Rettangolo(r.x0 + dx, r.y0 + dy, r.x1 + dx, r.y1 + dy);
        final p = Paint()
          ..color = const Color(0xAA2E6BE6)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1;
        canvas.drawRect(rect(r).inflate(5), p);
      }
    }
    // guide magnetiche
    if (trascina && (_guideX.isNotEmpty || _guideY.isNotEmpty)) {
      final c = doc.pagine[pagina].cropBox;
      final g = Paint()
        ..color = const Color(0xFFE0218A)
        ..strokeWidth = 1;
      for (final x in _guideX) {
        canvas.drawLine(o(x, c.y0), o(x, c.y1), g);
      }
      for (final y in _guideY) {
        canvas.drawLine(o(c.x0, y), o(c.x1, y), g);
      }
    }
    if (trascina && (_banda || strumento != StrumentoModifica.seleziona)) {
      final p = Rect.fromPoints(o(_da!.$1, _da!.$2), o(_a!.$1, _a!.$2));
      if (strumento == StrumentoModifica.forma) {
        final col = Color((coloreTratto ?? Colore.nero).argb);
        final pt = Paint()
          ..color = col
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1, spessoreForma * m.scalaMedia);
        switch (forma) {
          case TipoForma.linea:
          case TipoForma.freccia:
            canvas.drawLine(o(_da!.$1, _da!.$2), o(_a!.$1, _a!.$2), pt);
          case TipoForma.ellisse:
            if (coloreRiempimento != null) canvas.drawOval(p, Paint()..color = Color(coloreRiempimento!.argb));
            canvas.drawOval(p, pt);
          default:
            if (coloreRiempimento != null) canvas.drawRect(p, Paint()..color = Color(coloreRiempimento!.argb));
            canvas.drawRect(p, pt);
        }
      } else {
        if (_banda) canvas.drawRect(p, Paint()..color = const Color(0x182E6BE6));
        canvas.drawRect(p, forte);
      }
    }
  }
}

// ---------------------------------------------------------------------------
// Editor di testo ricco: uno stile per carattere, conservato mentre si scrive.

String famigliaFlutter(StileCarattere s) {
  final pdf = s.font == null ? null : CaratteriAnteprima.famigliaPdf[s.font!.rif?.numero ?? s.font.hashCode];
  if (s.nomeDesiderato != null) return CaratteriAnteprima.famigliaNome[s.nomeDesiderato!] ?? _famigliaBase(s.famiglia);
  return pdf ?? _famigliaBase(s.famiglia);
}

String _famigliaBase(String f) => switch (f) { 'Times' => 'Cormorant', 'Courier' => 'monospace', _ => 'Inter' };

/// Caratteri caricati nell'anteprima dell'editor: quelli incorporati nel PDF (TrueType) e quelli scelti per nome.
class CaratteriAnteprima {
  static final Map<int, String> famigliaPdf = {};
  static final Map<String, String> famigliaNome = {};
  static final Set<int> _provati = {};

  /// Carica nell'anteprima il font incorporato nel PDF, così il testo in modifica ha lo stesso aspetto.
  static Future<bool> caricaPdf(PdfDocumento d, PdfFont f) async {
    final k = f.rif?.numero ?? f.hashCode;
    if (famigliaPdf.containsKey(k)) return false;
    if (!_provati.add(k)) return false;
    try {
      var desc = d.dizionario(f.diz['FontDescriptor']);
      if (desc == null) {
        final discendenti = d.array(f.diz['DescendantFonts']);
        final df = discendenti == null || discendenti.length == 0 ? null : d.dizionario(discendenti[0]);
        desc = d.dizionario(df?['FontDescriptor']);
      }
      final ff = d.risolvi(desc?['FontFile2']);
      if (ff is! PdfStream) return false;
      final dati = d.datiStream(ff);
      final nome = 'CxPdf$k';
      final l = FontLoader(nome)..addFont(Future.value(ByteData.sublistView(dati)));
      await l.load();
      famigliaPdf[k] = nome;
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> caricaNome(String famiglia, {bool grassetto = false, bool corsivo = false}) async {
    if (famigliaNome.containsKey(famiglia)) return false;
    final v = RaccoltaCaratteri.istanza.variante(famiglia, peso: grassetto ? 700 : 400, corsivo: corsivo);
    if (v == null) return false;
    try {
      final dati = v.percorso.startsWith('asset:') ? (await rootBundle.load(v.percorso.substring(6))).buffer.asByteData() : ByteData.sublistView(await File(v.percorso).readAsBytes());
      final nome = 'CxNome${famiglia.replaceAll(' ', '')}';
      final l = FontLoader(nome)..addFont(Future.value(dati));
      await l.load();
      famigliaNome[famiglia] = nome;
      return true;
    } catch (_) {
      return false;
    }
  }
}

class ControlloreRicco extends TextEditingController {
  List<StileCarattere> stili;
  StileCarattere stileCorrente;
  double scala;
  bool controlloOrtografico = true;
  ControlloreRicco(String testo, this.stili, {required this.stileCorrente, this.scala = 1}) : super(text: testo);

  @override
  set value(TextEditingValue nuovo) {
    final vecchio = text;
    final n = nuovo.text;
    if (n != vecchio) {
      // parte comune all'inizio e alla fine: il resto è il testo scritto o cancellato
      var a = 0;
      while (a < vecchio.length && a < n.length && vecchio[a] == n[a]) {
        a++;
      }
      var b = 0;
      while (b < vecchio.length - a && b < n.length - a && vecchio[vecchio.length - 1 - b] == n[n.length - 1 - b]) {
        b++;
      }
      final inseriti = n.length - a - b;
      final base = a > 0 && a - 1 < stili.length ? stili[a - 1] : (stili.isNotEmpty ? stili.first : stileCorrente);
      final st = List<StileCarattere>.of(stili);
      if (st.length < vecchio.length) st.addAll(List.filled(vecchio.length - st.length, stileCorrente));
      st.replaceRange(a, vecchio.length - b, List.filled(inseriti, base));
      stili = st;
    }
    super.value = nuovo;
  }

  /// Applica un cambio di stile alla selezione (o a tutto il testo se non c'è selezione).
  void applica(StileCarattere Function(StileCarattere s) f) {
    final s = selection;
    final a = s.isValid && !s.isCollapsed ? s.start : 0;
    final b = s.isValid && !s.isCollapsed ? s.end : text.length;
    for (var i = a; i < b && i < stili.length; i++) {
      stili[i] = f(stili[i]);
    }
    stileCorrente = f(stileCorrente);
    notifyListeners();
  }

  StileCarattere get stileSelezione {
    final s = selection;
    final i = s.isValid ? (s.isCollapsed ? math.max(0, s.start - 1) : s.start) : 0;
    return i < stili.length ? stili[i] : stileCorrente;
  }

  static final _parola = RegExp(r"[\p{L}’']+", unicode: true);

  /// Parola (e posizione) sotto il cursore.
  (String, int, int)? parolaIn(int pos) {
    for (final m in _parola.allMatches(text)) {
      if (pos >= m.start && pos <= m.end) return (m.group(0)!, m.start, m.end);
    }
    return null;
  }

  void sostituisciParola(int a, int b, String nuova) {
    final st = a < stili.length ? stili[a] : stileCorrente;
    final t = text.replaceRange(a, b, nuova);
    final s = List<StileCarattere>.of(stili);
    if (s.length >= b) s.replaceRange(a, b, List.filled(nuova.length, st));
    stili = s;
    super.value = TextEditingValue(text: t, selection: TextSelection.collapsed(offset: a + nuova.length));
  }

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final t = text;
    // caratteri delle parole sbagliate (sottolineate come nei programmi di scrittura)
    final errati = List<bool>.filled(t.length, false);
    if (controlloOrtografico && Dizionario.istanza.pronto) {
      for (final m in _parola.allMatches(t)) {
        // la parola che si sta scrivendo non si segnala finché non è finita
        if (selection.isCollapsed && selection.baseOffset == m.end) continue;
        if (Dizionario.istanza.errata(m.group(0)!)) {
          for (var i = m.start; i < m.end; i++) {
            errati[i] = true;
          }
        }
      }
    }
    final figli = <TextSpan>[];
    var i = 0;
    while (i < t.length) {
      final s = i < stili.length ? stili[i] : stileCorrente;
      final e = errati[i];
      var j = i + 1;
      while (j < t.length && errati[j] == e && (j < stili.length ? stili[j] : stileCorrente).stessoAspetto(s)) {
        j++;
      }
      figli.add(TextSpan(
        text: t.substring(i, j),
        style: TextStyle(
          fontFamily: famigliaFlutter(s),
          fontSize: s.dimensione * scala,
          fontWeight: s.grassetto ? FontWeight.w700 : FontWeight.w400,
          fontStyle: s.corsivo ? FontStyle.italic : FontStyle.normal,
          color: Color(s.colore.argb),
          height: 1.15,
          decoration: e ? TextDecoration.underline : null,
          decorationStyle: TextDecorationStyle.wavy,
          decorationColor: const Color(0xFFD9261C),
        ),
      ));
      i = j;
    }
    return TextSpan(style: style, children: figli);
  }
}

/// Finestra del paragrafo: interlinea, spaziatura, scala, rientri, spazio dopo, elenchi.
Future<(OpzioniParagrafo, double)?> opzioniParagrafo(BuildContext context, OpzioniParagrafo o, double interlinea, double dimensione) {
  var p = o;
  var il = interlinea / math.max(1, dimensione);
  return showDialog<(OpzioniParagrafo, double)>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, agg) {
        Widget cursore(String t, double v, double min, double max, String Function(double) f, ValueChanged<double> c, {int? divisioni}) => Row(children: [
              SizedBox(width: 150, child: Text(t)),
              Expanded(child: Slider(value: v.clamp(min, max), min: min, max: max, divisions: divisioni, onChanged: (x) => agg(() => c(x)))),
              SizedBox(width: 64, child: Text(f(v), textAlign: TextAlign.right)),
            ]);
        String pt(double v) => '${v.toStringAsFixed(v == v.roundToDouble() ? 0 : 1)} pt';
        return AlertDialog(
          title: const Text('Paragrafo'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: '', label: Text('Nessun elenco')),
                    ButtonSegment(value: '•', icon: Icon(Icons.format_list_bulleted, size: 18), label: Text('Puntato')),
                    ButtonSegment(value: '1.', icon: Icon(Icons.format_list_numbered, size: 18), label: Text('Numerato')),
                  ],
                  selected: {p.elenco ?? ''},
                  onSelectionChanged: (s) => agg(() => p = s.first.isEmpty ? p.con(togliElenco: true) : p.con(elenco: s.first)),
                ),
                const SizedBox(height: 10),
                cursore('Interlinea', il, 0.8, 3, (v) => '${v.toStringAsFixed(2)}×', (v) => il = v),
                cursore('Spaziatura caratteri', p.spaziatura, -2, 10, pt, (v) => p = p.con(spaziatura: v)),
                cursore('Scala orizzontale', p.scala, 50, 200, (v) => '${v.round()}%', (v) => p = p.con(scala: v.roundToDouble())),
                cursore('Rientro a sinistra', p.rientroSinistro, 0, 144, pt, (v) => p = p.con(rientroSinistro: v.roundToDouble())),
                cursore('Rientro a destra', p.rientroDestro, 0, 144, pt, (v) => p = p.con(rientroDestro: v.roundToDouble())),
                cursore('Rientro prima riga', p.rientroPrimaRiga, -36, 72, pt, (v) => p = p.con(rientroPrimaRiga: v.roundToDouble())),
                cursore('Spazio dopo', p.spazioDopo, 0, 36, pt, (v) => p = p.con(spazioDopo: v.roundToDouble())),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
            FilledButton(onPressed: () => Navigator.pop(ctx, (p, il * dimensione)), child: const Text('Applica')),
          ],
        );
      },
    ),
  );
}

/// Scelta di un carattere fra quelli installati, scaricati o inclusi in Codex.
Future<String?> scegliCarattere(BuildContext context) async {
  await RaccoltaCaratteri.istanza.avvia();
  final tutte = RaccoltaCaratteri.istanza.famiglie;
  var filtro = '';
  if (!context.mounted) return null;
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, agg) {
        final l = filtro.isEmpty ? tutte : tutte.where((f) => f.toLowerCase().contains(filtro)).toList();
        return AlertDialog(
          title: const Text('Carattere'),
          content: SizedBox(
            width: 420,
            height: 460,
            child: Column(children: [
              TextField(autofocus: true, decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Cerca fra i caratteri'), onChanged: (t) => agg(() => filtro = t.toLowerCase().trim())),
              const SizedBox(height: 8),
              Expanded(
                child: l.isEmpty
                    ? const Center(child: Text('Nessun carattere. Se ne possono scaricare con «Riconosci il carattere».'))
                    : ListView.builder(
                        itemCount: l.length,
                        itemBuilder: (_, i) => ListTile(dense: true, title: Text(l[i]), onTap: () => Navigator.pop(ctx, l[i])),
                      ),
              ),
            ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla'))],
        );
      },
    ),
  );
}

/// Editor posizionato sopra il testo della pagina, nella sua stessa larghezza, con la barra dello stile sopra.
class EditorTesto extends StatefulWidget {
  const EditorTesto({super.key, required this.gestore, required this.modifica, required this.scala, this.larghezza});
  final GestoreModifica gestore;
  final TestoInModifica modifica;
  final double scala;

  /// Larghezza del paragrafo sullo schermo (il testo si ridistribuisce come sulla pagina).
  final double? larghezza;

  @override
  State<EditorTesto> createState() => _EditorTestoState();
}

class _EditorTestoState extends State<EditorTesto> {
  late final ControlloreRicco _c;
  late Allineamento _al;
  late OpzioniParagrafo _paragrafo;
  late double _interlinea;
  final _fuoco = FocusNode();

  @override
  void initState() {
    super.initState();
    final b = widget.modifica.blocco;
    final base = b != null && b.stili.isNotEmpty ? b.stili.first : const StileCarattere(dimensione: 12, colore: Colore.nero);
    _c = ControlloreRicco(b?.testo ?? '', List.of(b?.stili ?? const []), stileCorrente: base, scala: widget.scala);
    _al = b?.allineamento ?? Allineamento.sinistra;
    _paragrafo = OpzioniParagrafo(spaziatura: b?.spaziatura ?? 0, scala: b?.scala ?? 100);
    _interlinea = b?.interlinea ?? base.dimensione * 1.2;
    _c.addListener(() => setState(() {}));
    _caricaCaratteri();
  }

  /// I font incorporati nel blocco si caricano nell'anteprima: il testo in modifica ha il suo aspetto vero.
  Future<void> _caricaCaratteri() async {
    var nuovi = false;
    for (final s in {for (final s in _c.stili) if (s.font != null) s.font!}) {
      if (await CaratteriAnteprima.caricaPdf(widget.gestore.doc.pdf, s)) nuovi = true;
    }
    await Dizionario.istanza.carica();
    if (mounted && (nuovi || Dizionario.istanza.pronto)) setState(() {});
  }

  @override
  void dispose() {
    _c.dispose();
    _fuoco.dispose();
    super.dispose();
  }

  void _conferma() {
    final stili = List<StileCarattere>.of(_c.stili);
    while (stili.length < _c.text.length) {
      stili.add(_c.stileCorrente);
    }
    widget.gestore.confermaTesto(_c.text, stili.sublist(0, _c.text.length), _al, paragrafo: _paragrafo, interlinea: _interlinea);
  }

  Future<void> _altroCarattere() async {
    final f = await scegliCarattere(context);
    if (f == null) return;
    final st = _c.stileSelezione;
    await CaratteriAnteprima.caricaNome(f, grassetto: st.grassetto, corsivo: st.corsivo);
    _c.applica((s) => s.con(nomeDesiderato: f));
  }

  Widget _menuContestuale(BuildContext context, EditableTextState stato) {
    final voci = <ContextMenuButtonItem>[];
    final sel = _c.selection;
    final p = sel.isValid ? _c.parolaIn(sel.baseOffset) : null;
    if (p != null && Dizionario.istanza.errata(p.$1)) {
      for (final s in Dizionario.istanza.suggerimenti(p.$1)) {
        voci.add(ContextMenuButtonItem(label: s, onPressed: () {
          ContextMenuController.removeAny();
          _c.sostituisciParola(p.$2, p.$3, s);
        }));
      }
      voci.add(ContextMenuButtonItem(label: 'Aggiungi al dizionario', onPressed: () async {
        ContextMenuController.removeAny();
        await Dizionario.istanza.aggiungi(p.$1);
        setState(() {});
      }));
    }
    return AdaptiveTextSelectionToolbar.buttonItems(anchors: stato.contextMenuAnchors, buttonItems: [...voci, ...stato.contextMenuButtonItems]);
  }

  @override
  Widget build(BuildContext context) {
    final st = _c.stileSelezione;
    final tema = Theme.of(context);
    Widget bottone(IconData i, String t, bool attivo, VoidCallback f) => IconButton(
          tooltip: t,
          isSelected: attivo,
          visualDensity: VisualDensity.compact,
          iconSize: 18,
          style: IconButton.styleFrom(backgroundColor: attivo ? tema.colorScheme.primary.withValues(alpha: 0.15) : null),
          icon: Icon(i),
          onPressed: f,
        );
    final nomeCarattere = st.nomeDesiderato ?? (st.font != null ? nomePulito(st.font!.nomeBase).$1 : st.famiglia);
    final barra = Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(10),
      color: tema.colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            PopupMenuButton<String>(
              tooltip: 'Carattere',
              onSelected: (f) {
                if (f == '…') {
                  _altroCarattere();
                } else {
                  _c.applica((s) => s.con(famiglia: f));
                }
              },
              itemBuilder: (_) => [
                for (final f in const ['Helvetica', 'Times', 'Courier']) CheckedPopupMenuItem(value: f, checked: st.nomeDesiderato == null && st.font == null && st.famiglia == f, child: Text(f)),
                const PopupMenuDivider(),
                const PopupMenuItem(value: '…', child: Text('Altri caratteri…')),
              ],
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 150), child: Text(nomeCarattere, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12))),
              ),
            ),
            PopupMenuButton<double>(
              tooltip: 'Dimensione',
              onSelected: (d) => _c.applica((s) => s.con(dimensione: d, tieniFont: true)),
              itemBuilder: (_) => [for (final d in const [6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0, 14.0, 16.0, 18.0, 20.0, 24.0, 28.0, 32.0, 36.0, 48.0, 72.0]) CheckedPopupMenuItem(value: d, checked: (st.dimensione - d).abs() < 0.3, child: Text('${d.round()}'))],
              child: Padding(padding: const EdgeInsets.all(8), child: Text(st.dimensione.toStringAsFixed(st.dimensione == st.dimensione.roundToDouble() ? 0 : 1), style: const TextStyle(fontSize: 12))),
            ),
            bottone(Icons.format_bold, 'Grassetto', st.grassetto, () => _c.applica((s) => s.con(grassetto: !st.grassetto))),
            bottone(Icons.format_italic, 'Corsivo', st.corsivo, () => _c.applica((s) => s.con(corsivo: !st.corsivo))),
            PopupMenuButton<int>(
              tooltip: 'Colore',
              onSelected: (c) => _c.applica((s) => s.con(colore: Colore.argb(c), tieniFont: true)),
              itemBuilder: (_) => [
                for (final c in const [0xFF000000, 0xFF444444, 0xFF888888, 0xFFD9261C, 0xFFE8701A, 0xFF1E6FD9, 0xFF0F8A4F, 0xFF6A1B9A, 0xFFFFFFFF])
                  PopupMenuItem(value: c, child: Row(children: [Container(width: 18, height: 18, decoration: BoxDecoration(color: Color(c), border: Border.all(color: Colors.black26))), const SizedBox(width: 8), Text('#${(c & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}')])),
              ],
              child: Padding(padding: const EdgeInsets.all(8), child: Icon(Icons.format_color_text, size: 18, color: Color(st.colore.argb))),
            ),
            const SizedBox(height: 24, child: VerticalDivider(width: 10)),
            bottone(Icons.format_align_left, 'A sinistra', _al == Allineamento.sinistra, () => setState(() => _al = Allineamento.sinistra)),
            bottone(Icons.format_align_center, 'Al centro', _al == Allineamento.centro, () => setState(() => _al = Allineamento.centro)),
            bottone(Icons.format_align_right, 'A destra', _al == Allineamento.destra, () => setState(() => _al = Allineamento.destra)),
            bottone(Icons.format_align_justify, 'Giustificato', _al == Allineamento.giustificato, () => setState(() => _al = Allineamento.giustificato)),
            bottone(Icons.format_list_bulleted, 'Elenco puntato', _paragrafo.elenco == '•', () => setState(() => _paragrafo = _paragrafo.elenco == '•' ? _paragrafo.con(togliElenco: true) : _paragrafo.con(elenco: '•'))),
            bottone(Icons.format_list_numbered, 'Elenco numerato', _paragrafo.elenco == '1.', () => setState(() => _paragrafo = _paragrafo.elenco == '1.' ? _paragrafo.con(togliElenco: true) : _paragrafo.con(elenco: '1.'))),
            bottone(Icons.format_line_spacing, 'Paragrafo: interlinea, spaziatura, rientri', false, () async {
              final r = await opzioniParagrafo(context, _paragrafo, _interlinea, st.dimensione);
              if (r != null) {
                setState(() {
                  _paragrafo = r.$1;
                  _interlinea = r.$2;
                });
              }
            }),
            bottone(Icons.spellcheck, 'Controllo ortografico', _c.controlloOrtografico, () => setState(() => _c.controlloOrtografico = !_c.controlloOrtografico)),
            const SizedBox(height: 24, child: VerticalDivider(width: 10)),
            bottone(Icons.close, 'Annulla (Esc)', false, widget.gestore.chiudiEditor),
            bottone(Icons.check, 'Applica', false, _conferma),
          ]),
        ),
      ),
    );
    final interlineaRel = _interlinea / math.max(1, st.dimensione);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: barra),
      const SizedBox(height: 4),
      Focus(
        onKeyEvent: (n, e) {
          if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
            widget.gestore.chiudiEditor();
            return KeyEventResult.handled;
          }
          if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.enter && (HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed)) {
            _conferma();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Container(
          width: widget.larghezza,
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.96), border: Border.all(color: const Color(0xFF2E6BE6), width: 1.5)),
          padding: EdgeInsets.only(left: (_paragrafo.rientroSinistro + (_paragrafo.elenco != null ? st.dimensione * 1.4 : 0)) * widget.scala, right: _paragrafo.rientroDestro * widget.scala),
          child: TextField(
            controller: _c,
            focusNode: _fuoco,
            autofocus: true,
            maxLines: null,
            contextMenuBuilder: _menuContestuale,
            textAlign: switch (_al) { Allineamento.centro => TextAlign.center, Allineamento.destra => TextAlign.right, Allineamento.giustificato => TextAlign.justify, _ => TextAlign.left },
            style: TextStyle(color: Colors.black, height: interlineaRel.clamp(0.8, 3.0), letterSpacing: _paragrafo.spaziatura * widget.scala),
            strutStyle: StrutStyle(fontSize: st.dimensione * widget.scala, height: interlineaRel.clamp(0.8, 3.0), forceStrutHeight: true),
            decoration: const InputDecoration(isDense: true, filled: false, border: InputBorder.none, contentPadding: EdgeInsets.all(2)),
          ),
        ),
      ),
    ]);
  }
}
