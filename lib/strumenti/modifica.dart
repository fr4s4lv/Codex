import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../motore.dart';
import '../motore/annotazioni.dart' show Colore;
import '../motore/elementi.dart';
import '../motore/impaginatore.dart' show Allineamento;
import '../motore/modifica_testo.dart';
import '../servizi/font_app.dart';
import '../servizi/sessione.dart';
import '../widget/vista_pagine.dart';

enum StrumentoModifica { seleziona, aggiungiTesto, aggiungiImmagine, collegamento }

const nomiModifica = {
  StrumentoModifica.seleziona: 'Modifica testo e oggetti',
  StrumentoModifica.aggiungiTesto: 'Aggiungi testo',
  StrumentoModifica.aggiungiImmagine: 'Aggiungi immagine',
  StrumentoModifica.collegamento: 'Collegamento',
};

const iconeModifica = {
  StrumentoModifica.seleziona: Icons.edit_document,
  StrumentoModifica.aggiungiTesto: Icons.text_fields,
  StrumentoModifica.aggiungiImmagine: Icons.add_photo_alternate_outlined,
  StrumentoModifica.collegamento: Icons.link,
};

/// Testo in modifica: quello di un blocco esistente oppure uno nuovo.
class TestoInModifica {
  final int pagina;
  final BloccoTesto? blocco;

  /// Per il testo nuovo: origine (linea di base) e larghezza.
  final double ox, oy, larghezza;
  TestoInModifica(this.pagina, this.blocco, {this.ox = 0, this.oy = 0, this.larghezza = 300});
}

/// «Modifica PDF»: testo e immagini del documento, testo e immagini nuovi, collegamenti.
class GestoreModifica extends GestoreInterazione {
  final DocumentoAperto doc;
  final Future<void> Function(int pagina, Rettangolo r) aggiungiImmagine;
  final Future<void> Function(int pagina, Rettangolo r) nuovoCollegamento;
  GestoreModifica({required this.doc, required this.aggiungiImmagine, required this.nuovoCollegamento}) {
    doc.addListener(_invalida);
    FontApp.carica();
  }

  StrumentoModifica strumento = StrumentoModifica.seleziona;
  final Map<int, List<BloccoTesto>> _blocchi = {};
  final Map<int, List<ElementoPagina>> _elementi = {};
  int _versione = -1;

  BloccoTesto? bloccoScelto;
  ElementoPagina? elementoScelto;
  int? paginaScelta;
  TestoInModifica? inModifica;

  // trascinamento
  (double, double)? _da, _a;
  int? _paginaGesto;
  int _angolo = -1; // maniglia di ridimensionamento (0..3), -1 = spostamento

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
      bloccoScelto = null;
      elementoScelto = null;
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
    bloccoScelto = null;
    elementoScelto = null;
    notifyListeners();
  }

  @override
  MouseCursor get cursore => switch (strumento) {
        StrumentoModifica.aggiungiTesto => SystemMouseCursors.text,
        StrumentoModifica.seleziona => SystemMouseCursors.basic,
        _ => SystemMouseCursors.precise,
      };

  @override
  bool get catturaTrascinamento => strumento != StrumentoModifica.seleziona || bloccoScelto != null || elementoScelto != null;

  void _scegliIn(int pagina, double x, double y) {
    bloccoScelto = null;
    elementoScelto = null;
    paginaScelta = pagina;
    final b = bloccoIn(blocchi(pagina), x, y);
    if (b != null) {
      bloccoScelto = b;
    } else {
      final pg = doc.pagine[pagina];
      final e = doc.pdf.elementoIn(elementi(pagina), x, y);
      // uno sfondo grande quanto la pagina non si sceglie con un tocco
      if (e != null && !(e.riquadro.larghezza > pg.cropBox.larghezza * 0.95 && e.riquadro.altezza > pg.cropBox.altezza * 0.95)) elementoScelto = e;
    }
    notifyListeners();
  }

  @override
  void tocco(int pagina, double x, double y) {
    if (inModifica != null) return;
    switch (strumento) {
      case StrumentoModifica.seleziona:
        _scegliIn(pagina, x, y);
      case StrumentoModifica.aggiungiTesto:
        final pg = doc.pagine[pagina];
        final w = math.min(320.0, pg.cropBox.x1 - x - 20);
        inModifica = TestoInModifica(pagina, null, ox: x, oy: y - 12, larghezza: math.max(80, w));
        notifyListeners();
      case StrumentoModifica.aggiungiImmagine:
        aggiungiImmagine(pagina, Rettangolo(x, y - 150, x + 200, y));
      case StrumentoModifica.collegamento:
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
    notifyListeners();
  }

  void chiudiEditor() {
    inModifica = null;
    notifyListeners();
  }

  Future<void> confermaTesto(String testo, List<StileCarattere> stili, Allineamento al) async {
    final m = inModifica;
    inModifica = null;
    notifyListeners();
    if (m == null) return;
    final b = m.blocco;
    if (b != null) {
      if (testo == b.testo && al == b.allineamento && _stessiStili(stili, b.stili)) return;
      final t = doc.testo(b.pagina);
      await doc.modifica('Modifica testo', () => doc.pdf.sostituisciBlocco(b, t, testo, stili, allineamento: al, incorporabili: FontApp.per));
    } else if (testo.trim().isNotEmpty) {
      final d = stili.isEmpty ? 12.0 : stili.first.dimensione;
      await doc.modifica('Aggiungi testo', () {
        final pg = doc.pagine[m.pagina];
        // il testo nuovo segue la rotazione della pagina, così appare diritto
        final (ux, uy) = switch (pg.rotazione) { 90 => (0.0, 1.0), 180 => (-1.0, 0.0), 270 => (0.0, -1.0), _ => (1.0, 0.0) };
        doc.pdf.scriviTesto(m.pagina, testo, stili, m.ox, m.oy, ux, uy, m.larghezza, d * 1.2, al, incorporabili: FontApp.per);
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

  Future<void> elimina() async {
    final b = bloccoScelto, e = elementoScelto;
    bloccoScelto = null;
    elementoScelto = null;
    if (b != null) {
      final t = doc.testo(b.pagina);
      await doc.modifica('Elimina testo', () => doc.pdf.eliminaBlocco(b, t));
    } else if (e != null && paginaScelta != null) {
      await doc.modifica('Elimina oggetto', () => doc.pdf.eliminaElemento(paginaScelta!, e));
    }
  }

  Future<void> operazioneElemento(String descrizione, void Function(int pagina, ElementoPagina e) f) async {
    final e = elementoScelto, p = paginaScelta;
    if (e == null || p == null) return;
    elementoScelto = null;
    await doc.modifica(descrizione, () => f(p, e));
  }

  @override
  void inizio(int pagina, double x, double y) {
    _paginaGesto = pagina;
    _da = (x, y);
    _a = (x, y);
    _angolo = -1;
    final e = elementoScelto;
    if (strumento == StrumentoModifica.seleziona) {
      if (e != null && paginaScelta == pagina) {
        final r = e.riquadro;
        final angoli = [(r.x0, r.y0), (r.x1, r.y0), (r.x1, r.y1), (r.x0, r.y1)];
        final tolleranza = math.max(6.0, math.min(r.larghezza, r.altezza) * 0.12);
        for (var i = 0; i < 4; i++) {
          if ((angoli[i].$1 - x).abs() < tolleranza && (angoli[i].$2 - y).abs() < tolleranza) _angolo = i;
        }
        if (_angolo < 0 && !r.allarga(3).contiene(x, y)) {
          _scegliIn(pagina, x, y);
          _paginaGesto = null;
        }
      } else if (bloccoScelto != null && !bloccoScelto!.riquadro.allarga(3).contiene(x, y)) {
        _scegliIn(pagina, x, y);
        _paginaGesto = null;
      }
    }
    notifyListeners();
  }

  @override
  void movimento(int pagina, double x, double y) {
    if (_paginaGesto != pagina) return;
    _a = (x, y);
    notifyListeners();
  }

  @override
  void annullaGesto() {
    _paginaGesto = null;
    _da = _a = null;
    notifyListeners();
  }

  @override
  void fine() async {
    final pg = _paginaGesto, da = _da, a = _a;
    _paginaGesto = null;
    _da = _a = null;
    notifyListeners();
    if (pg == null || da == null || a == null) return;
    final dx = a.$1 - da.$1, dy = a.$2 - da.$2;
    final r = Rettangolo(da.$1, da.$2, a.$1, a.$2);
    switch (strumento) {
      case StrumentoModifica.seleziona:
        if (dx.abs() < 0.5 && dy.abs() < 0.5) return;
        final e = elementoScelto, b = bloccoScelto;
        if (e != null) {
          elementoScelto = null;
          if (_angolo >= 0) {
            final q = _riquadroRidimensionato(e.riquadro, _angolo, dx, dy);
            await doc.modifica('Ridimensiona', () => doc.pdf.ridimensionaElemento(pg, e, q));
          } else {
            await doc.modifica('Sposta', () => doc.pdf.spostaElemento(pg, e, dx, dy));
          }
        } else if (b != null && b.modificabile) {
          bloccoScelto = null;
          final t = doc.testo(pg);
          await doc.modifica('Sposta testo', () => doc.pdf.sostituisciBlocco(b, t, b.testo, b.stili, incorporabili: FontApp.per, dx: dx, dy: dy));
        }
      case StrumentoModifica.aggiungiTesto:
        if (r.larghezza > 10) {
          inModifica = TestoInModifica(pg, null, ox: r.x0, oy: r.y1 - 12, larghezza: r.larghezza);
          notifyListeners();
        }
      case StrumentoModifica.aggiungiImmagine:
        if (r.larghezza > 5 && r.altezza > 5) await aggiungiImmagine(pg, r);
      case StrumentoModifica.collegamento:
        if (r.larghezza > 3 && r.altezza > 3) await nuovoCollegamento(pg, r);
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
    if ((bloccoScelto != null || elementoScelto != null) && (e.logicalKey == LogicalKeyboardKey.delete || e.logicalKey == LogicalKeyboardKey.backspace)) {
      elimina();
      return KeyEventResult.handled;
    }
    if (bloccoScelto != null && e.logicalKey == LogicalKeyboardKey.enter) {
      apriEditor(bloccoScelto!);
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.escape && (bloccoScelto != null || elementoScelto != null)) {
      bloccoScelto = null;
      elementoScelto = null;
      notifyListeners();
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
    final forte = Paint()
      ..color = const Color(0xFF2E6BE6)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    if (strumento == StrumentoModifica.seleziona && inModifica == null) {
      for (final b in blocchi(pagina)) {
        if (!b.modificabile) continue;
        canvas.drawRect(rect(b.riquadro).inflate(1.5), tenue);
      }
    }
    final trascina = _paginaGesto == pagina && _da != null && _a != null;
    final dx = trascina ? _a!.$1 - _da!.$1 : 0.0, dy = trascina ? _a!.$2 - _da!.$2 : 0.0;
    final b = bloccoScelto;
    if (b != null && b.pagina == pagina && inModifica == null) {
      final r = b.riquadro;
      canvas.drawRect(rect(Rettangolo(r.x0 + dx, r.y0 + dy, r.x1 + dx, r.y1 + dy)).inflate(2), forte);
    }
    final e = elementoScelto;
    if (e != null && paginaScelta == pagina) {
      var r = e.riquadro;
      if (trascina) r = _angolo >= 0 ? _riquadroRidimensionato(r, _angolo, dx, dy) : Rettangolo(r.x0 + dx, r.y0 + dy, r.x1 + dx, r.y1 + dy);
      final q = rect(r);
      canvas.drawRect(q, forte);
      for (final p in [q.topLeft, q.topRight, q.bottomLeft, q.bottomRight]) {
        canvas.drawRect(Rect.fromCenter(center: p, width: 9, height: 9), Paint()..color = Colors.white);
        canvas.drawRect(Rect.fromCenter(center: p, width: 9, height: 9), forte);
      }
    }
    if (trascina && strumento != StrumentoModifica.seleziona) {
      canvas.drawRect(Rect.fromPoints(o(_da!.$1, _da!.$2), o(_a!.$1, _a!.$2)), forte);
    }
  }
}

// ---------------------------------------------------------------------------
// Editor di testo ricco: uno stile per carattere, conservato mentre si scrive.

String famigliaFlutter(String f) => switch (f) { 'Times' => 'Cormorant', 'Courier' => 'monospace', _ => 'Inter' };

class ControlloreRicco extends TextEditingController {
  List<StileCarattere> stili;
  StileCarattere stileCorrente;
  double scala;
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

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final figli = <TextSpan>[];
    var i = 0;
    final t = text;
    while (i < t.length) {
      final s = i < stili.length ? stili[i] : stileCorrente;
      var j = i + 1;
      while (j < t.length && (j < stili.length ? stili[j] : stileCorrente).stessoAspetto(s)) {
        j++;
      }
      figli.add(TextSpan(
        text: t.substring(i, j),
        style: TextStyle(
          fontFamily: famigliaFlutter(s.famiglia),
          fontSize: s.dimensione * scala,
          fontWeight: s.grassetto ? FontWeight.w700 : FontWeight.w400,
          fontStyle: s.corsivo ? FontStyle.italic : FontStyle.normal,
          color: Color(s.colore.argb),
          height: 1.15,
        ),
      ));
      i = j;
    }
    return TextSpan(style: style, children: figli);
  }
}

/// Editor posizionato sopra il testo della pagina, con la barra dello stile.
class EditorTesto extends StatefulWidget {
  const EditorTesto({super.key, required this.gestore, required this.modifica, required this.scala});
  final GestoreModifica gestore;
  final TestoInModifica modifica;
  final double scala;

  @override
  State<EditorTesto> createState() => _EditorTestoState();
}

class _EditorTestoState extends State<EditorTesto> {
  late final ControlloreRicco _c;
  late Allineamento _al;
  final _fuoco = FocusNode();

  @override
  void initState() {
    super.initState();
    final b = widget.modifica.blocco;
    final base = b != null && b.stili.isNotEmpty ? b.stili.first : const StileCarattere(dimensione: 12, colore: Colore.nero);
    _c = ControlloreRicco(b?.testo ?? '', List.of(b?.stili ?? const []), stileCorrente: base, scala: widget.scala);
    _al = b?.allineamento ?? Allineamento.sinistra;
    _c.addListener(() => setState(() {}));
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
    widget.gestore.confermaTesto(_c.text, stili.sublist(0, _c.text.length), _al);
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
    final barra = Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(10),
      color: tema.colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          PopupMenuButton<String>(
            tooltip: 'Carattere',
            onSelected: (f) => _c.applica((s) => s.con(famiglia: f)),
            itemBuilder: (_) => [for (final f in const ['Helvetica', 'Times', 'Courier']) CheckedPopupMenuItem(value: f, checked: st.famiglia == f, child: Text(f))],
            child: Padding(padding: const EdgeInsets.all(8), child: Text(st.font != null ? st.font!.nome.split(RegExp(r'[-,]')).first : st.famiglia, style: const TextStyle(fontSize: 12))),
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
          const SizedBox(height: 24, child: VerticalDivider(width: 10)),
          bottone(Icons.close, 'Annulla (Esc)', false, widget.gestore.chiudiEditor),
          bottone(Icons.check, 'Applica', false, _conferma),
        ]),
      ),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      barra,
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
          decoration: BoxDecoration(color: Colors.white, border: Border.all(color: const Color(0xFF2E6BE6), width: 1.5)),
          child: TextField(
            controller: _c,
            focusNode: _fuoco,
            autofocus: true,
            maxLines: null,
            spellCheckConfiguration: Platform.isIOS || Platform.isAndroid ? const SpellCheckConfiguration() : null,
            textAlign: switch (_al) { Allineamento.centro => TextAlign.center, Allineamento.destra => TextAlign.right, Allineamento.giustificato => TextAlign.justify, _ => TextAlign.left },
            style: const TextStyle(color: Colors.black),
            decoration: const InputDecoration(isDense: true, filled: false, border: InputBorder.none, contentPadding: EdgeInsets.all(2)),
          ),
        ),
      ),
    ]);
  }
}
