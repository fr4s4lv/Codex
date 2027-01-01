import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../motore.dart';
import '../motore/moduli.dart';
import '../motore/moduli_creazione.dart';
import '../servizi/sessione.dart';
import '../widget/vista_pagine.dart';

const nomiNuoviCampi = {
  NuovoCampo.testo: 'Campo di testo',
  NuovoCampo.multiriga: 'Testo su più righe',
  NuovoCampo.numero: 'Numero',
  NuovoCampo.data: 'Data',
  NuovoCampo.casella: 'Casella di controllo',
  NuovoCampo.radio: 'Pulsante di scelta',
  NuovoCampo.menu: 'Menu a discesa',
  NuovoCampo.elenco: 'Elenco',
  NuovoCampo.pulsante: 'Pulsante',
  NuovoCampo.firma: 'Campo firma',
};

const iconeNuoviCampi = {
  NuovoCampo.testo: Icons.text_fields,
  NuovoCampo.multiriga: Icons.notes,
  NuovoCampo.numero: Icons.pin_outlined,
  NuovoCampo.data: Icons.calendar_month_outlined,
  NuovoCampo.casella: Icons.check_box_outlined,
  NuovoCampo.radio: Icons.radio_button_checked,
  NuovoCampo.menu: Icons.arrow_drop_down_circle_outlined,
  NuovoCampo.elenco: Icons.list_alt,
  NuovoCampo.pulsante: Icons.smart_button_outlined,
  NuovoCampo.firma: Icons.draw_outlined,
};

/// Misure predefinite (punti) quando il campo si crea con un tocco invece che trascinando.
(double, double) misuraPredefinita(NuovoCampo t) => switch (t) {
      NuovoCampo.casella || NuovoCampo.radio => (14, 14),
      NuovoCampo.multiriga => (220, 60),
      NuovoCampo.elenco => (160, 60),
      NuovoCampo.firma => (180, 48),
      NuovoCampo.pulsante => (90, 24),
      NuovoCampo.numero || NuovoCampo.data => (110, 20),
      _ => (180, 20),
    };

enum _Gesto { nessuno, disegna, sposta, ridimensiona }

/// Modalità "Prepara modulo": si disegnano, spostano, ridimensionano ed eliminano i campi.
class GestorePreparaModulo extends GestoreInterazione {
  GestorePreparaModulo({required this.doc, required this.chiediGruppo, required this.suProprieta}) {
    doc.addListener(ricarica);
    ricarica();
  }

  final DocumentoAperto doc;

  /// Per i pulsanti di scelta: nome del gruppo e valore del pulsante (null = annulla).
  final Future<(String, String)?> Function(String gruppoSuggerito, String valoreSuggerito) chiediGruppo;
  final void Function(Campo c) suProprieta;

  NuovoCampo? strumento; // null = seleziona
  List<Campo> campi = [];
  (Campo, WidgetCampo)? selezionato;
  String ultimoGruppo = '';

  _Gesto _gesto = _Gesto.nessuno;
  int _pagina = -1;
  double _x0 = 0, _y0 = 0, _x1 = 0, _y1 = 0;
  Rettangolo? _anteprima;

  void ricarica() {
    try {
      campi = doc.pdf.campi();
    } catch (_) {
      campi = [];
    }
    final s = selezionato;
    if (s != null) {
      selezionato = null;
      for (final c in campi) {
        for (final w in c.widget) {
          if (w.rif.numero == s.$2.rif.numero) selezionato = (c, w);
        }
      }
    }
    notifyListeners();
  }

  @override
  void dispose() {
    doc.removeListener(ricarica);
    super.dispose();
  }

  void scegli(NuovoCampo? t) {
    strumento = t;
    if (t != null) selezionato = null;
    notifyListeners();
  }

  @override
  MouseCursor get cursore => strumento == null ? SystemMouseCursors.basic : SystemMouseCursors.precise;

  @override
  bool get catturaTrascinamento => strumento != null || selezionato != null;

  (Campo, WidgetCampo)? _colpito(int pagina, double x, double y) {
    for (final c in campi.reversed) {
      for (final w in c.widget) {
        if (w.pagina == pagina && w.rettangolo.contiene(x, y)) return (c, w);
      }
    }
    return null;
  }

  bool _suManiglia(int pagina, double x, double y) {
    final s = selezionato;
    if (s == null || s.$2.pagina != pagina) return false;
    final r = s.$2.rettangolo;
    return (x - r.x1).abs() < 7 && (y - r.y0).abs() < 7;
  }

  @override
  void inizio(int pagina, double x, double y) {
    _pagina = pagina;
    _x0 = _x1 = x;
    _y0 = _y1 = y;
    if (strumento != null) {
      _gesto = _Gesto.disegna;
      return;
    }
    if (_suManiglia(pagina, x, y)) {
      _gesto = _Gesto.ridimensiona;
      return;
    }
    final c = _colpito(pagina, x, y);
    if (c != null) {
      selezionato = c;
      _gesto = _Gesto.sposta;
    } else {
      selezionato = null;
      _gesto = _Gesto.nessuno;
    }
    notifyListeners();
  }

  @override
  void movimento(int pagina, double x, double y) {
    if (pagina != _pagina || _gesto == _Gesto.nessuno) return;
    _x1 = x;
    _y1 = y;
    final dx = _x1 - _x0, dy = _y1 - _y0;
    switch (_gesto) {
      case _Gesto.disegna:
        _anteprima = Rettangolo(_x0, _y0, _x1, _y1);
      case _Gesto.sposta:
        final r = selezionato!.$2.rettangolo;
        _anteprima = Rettangolo(r.x0 + dx, r.y0 + dy, r.x1 + dx, r.y1 + dy);
      case _Gesto.ridimensiona:
        final r = selezionato!.$2.rettangolo;
        _anteprima = Rettangolo(r.x0, math.min(r.y0 + dy, r.y1 - 6), math.max(r.x1 + dx, r.x0 + 6), r.y1);
      case _Gesto.nessuno:
    }
    notifyListeners();
  }

  @override
  void fine() {
    final g = _gesto;
    final a = _anteprima;
    _gesto = _Gesto.nessuno;
    _anteprima = null;
    if (a == null) {
      notifyListeners();
      return;
    }
    if (g == _Gesto.disegna) {
      if (a.larghezza < 6 || a.altezza < 6) {
        _crea(_pagina, _x0, _y0);
      } else {
        _creaIn(_pagina, a);
      }
    } else if ((g == _Gesto.sposta || g == _Gesto.ridimensiona) && selezionato != null) {
      final (c, w) = selezionato!;
      if ((a.x0 - w.rettangolo.x0).abs() > 0.5 || (a.y1 - w.rettangolo.y1).abs() > 0.5 || (a.x1 - w.rettangolo.x1).abs() > 0.5) {
        doc.modifica(g == _Gesto.sposta ? 'Sposta campo' : 'Ridimensiona campo', () => doc.pdf.spostaCampo(c, w, a), testoCambiato: false);
      }
    }
    notifyListeners();
  }

  @override
  void annullaGesto() {
    _gesto = _Gesto.nessuno;
    _anteprima = null;
    notifyListeners();
  }

  @override
  void tocco(int pagina, double x, double y) {
    if (strumento != null) {
      _crea(pagina, x, y);
      return;
    }
    selezionato = _colpito(pagina, x, y);
    notifyListeners();
  }

  @override
  void doppioTocco(int pagina, double x, double y) {
    final c = _colpito(pagina, x, y);
    if (c != null) {
      selezionato = c;
      notifyListeners();
      suProprieta(c.$1);
    }
  }

  void _crea(int pagina, double x, double y) {
    final (w, h) = misuraPredefinita(strumento!);
    _creaIn(pagina, Rettangolo(x - w / 2, y - h / 2, x + w / 2, y + h / 2));
  }

  Future<void> _creaIn(int pagina, Rettangolo r) async {
    final t = strumento!;
    String? gruppo;
    var valore = 'Sì';
    if (t == NuovoCampo.radio) {
      final g0 = ultimoGruppo.isEmpty ? doc.pdf.nomeLibero('Scelta') : ultimoGruppo;
      final n = campi.where((c) => c.nome == g0).firstOrNull?.widget.length ?? 0;
      final s = await chiediGruppo(g0, 'Scelta ${n + 1}');
      if (s == null) return;
      (gruppo, valore) = s;
      ultimoGruppo = gruppo;
    }
    final opzioni = (t == NuovoCampo.menu || t == NuovoCampo.elenco) ? const ['Prima scelta', 'Seconda scelta', 'Terza scelta'] : const <String>[];
    final rif = await doc.modifica(
      'Aggiungi ${nomiNuoviCampi[t]!.toLowerCase()}',
      () => doc.pdf.aggiungiCampo(pagina, t, r, gruppo: gruppo, valore: valore, opzioni: opzioni),
      testoCambiato: false,
    );
    ricarica();
    for (final c in campi) {
      for (final w in c.widget) {
        if (w.rif.numero == rif.numero || c.rif.numero == rif.numero) selezionato ??= (c, w);
      }
    }
    // dopo averlo posato si torna a selezionare, così il campo si può subito sistemare
    strumento = null;
    notifyListeners();
  }

  Future<void> eliminaSelezionato() async {
    final s = selezionato;
    if (s == null) return;
    selezionato = null;
    await doc.modifica('Elimina campo', () => doc.pdf.eliminaCampo(s.$1), testoCambiato: false);
  }

  Future<void> duplicaSelezionato() async {
    final s = selezionato;
    if (s == null) return;
    final (c, w) = s;
    final r = w.rettangolo;
    final tipo = switch (c.tipo) {
      TipoCampo.testo => c.multiriga ? NuovoCampo.multiriga : NuovoCampo.testo,
      TipoCampo.casella => NuovoCampo.casella,
      TipoCampo.radio => NuovoCampo.radio,
      TipoCampo.scelta => NuovoCampo.menu,
      TipoCampo.elenco => NuovoCampo.elenco,
      TipoCampo.pulsante => NuovoCampo.pulsante,
      TipoCampo.firma => NuovoCampo.firma,
    };
    final nuovo = Rettangolo(r.x0, r.y0 - r.altezza - 6, r.x1, r.y1 - r.altezza - 6);
    await doc.modifica(
      'Duplica campo',
      () => doc.pdf.aggiungiCampo(w.pagina, tipo, nuovo,
          gruppo: tipo == NuovoCampo.radio ? c.nome : null,
          valore: tipo == NuovoCampo.radio ? 'Scelta ${c.widget.length + 1}' : 'Sì',
          opzioni: [for (final o in c.opzioni) o.$2]),
      testoCambiato: false,
    );
  }

  /// Riconoscimento automatico: restituisce quanti campi sono stati aggiunti.
  Future<int> riconosci() async {
    final testi = [for (var i = 0; i < doc.pagine.length; i++) doc.testo(i)];
    final trovati = doc.pdf.riconosciCampi(testi);
    if (trovati.isEmpty) return 0;
    await doc.modifica('Riconosci i campi', () {
      for (final (p, t, r, nome) in trovati) {
        doc.pdf.aggiungiCampo(p, t, r, nome: doc.pdf.nomeLibero(nome));
      }
    }, testoCambiato: false);
    return trovati.length;
  }

  @override
  KeyEventResult tasto(KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final s = selezionato;
    if (s == null) return KeyEventResult.ignored;
    if (e.logicalKey == LogicalKeyboardKey.delete || e.logicalKey == LogicalKeyboardKey.backspace) {
      eliminaSelezionato();
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.enter) {
      suProprieta(s.$1);
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.escape) {
      selezionato = null;
      notifyListeners();
      return KeyEventResult.handled;
    }
    final passo = HardwareKeyboard.instance.isShiftPressed ? 10.0 : 1.0;
    final (dx, dy) = switch (e.logicalKey) {
      LogicalKeyboardKey.arrowLeft => (-passo, 0.0),
      LogicalKeyboardKey.arrowRight => (passo, 0.0),
      LogicalKeyboardKey.arrowUp => (0.0, passo),
      LogicalKeyboardKey.arrowDown => (0.0, -passo),
      _ => (0.0, 0.0),
    };
    if (dx == 0 && dy == 0) return KeyEventResult.ignored;
    final (c, w) = s;
    final r = w.rettangolo;
    doc.modifica('Sposta campo', () => doc.pdf.spostaCampo(c, w, Rettangolo(r.x0 + dx, r.y0 + dy, r.x1 + dx, r.y1 + dy)), testoCambiato: false);
    return KeyEventResult.handled;
  }

  Rect _rect(Rettangolo r, Matrice m) {
    final (ax, ay) = m.applica(r.x0, r.y0);
    final (bx, by) = m.applica(r.x1, r.y1);
    return Rect.fromPoints(Offset(ax, ay), Offset(bx, by));
  }

  @override
  void disegna(Canvas canvas, int pagina, Matrice m) {
    const blu = Color(0xFF2E6BE6);
    for (final c in campi) {
      for (final w in c.widget) {
        if (w.pagina != pagina) continue;
        final sel = selezionato?.$2.rif.numero == w.rif.numero;
        final rect = _rect(sel && _anteprima != null && _gesto != _Gesto.disegna ? _anteprima! : w.rettangolo, m);
        canvas.drawRect(rect, Paint()..color = sel ? const Color(0x332E6BE6) : const Color(0x1F2E6BE6));
        canvas.drawRect(
            rect,
            Paint()
              ..color = sel ? blu : const Color(0x992E6BE6)
              ..style = PaintingStyle.stroke
              ..strokeWidth = sel ? 2 : 1);
        final etichetta = TextPainter(
          text: TextSpan(
            text: c.tipo == TipoCampo.radio ? '${c.nomeBreve}: ${w.statoAcceso ?? ''}' : c.nomeBreve,
            style: const TextStyle(fontSize: 10, color: Colors.white, fontWeight: FontWeight.w600),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: math.max(40, rect.width + 60));
        final sfondo = Rect.fromLTWH(rect.left, rect.top - etichetta.height - 2, etichetta.width + 8, etichetta.height + 2);
        canvas.drawRRect(RRect.fromRectAndRadius(sfondo, const Radius.circular(3)), Paint()..color = sel ? blu : const Color(0xB32E6BE6));
        etichetta.paint(canvas, Offset(sfondo.left + 4, sfondo.top + 1));
        if (sel) {
          canvas.drawRect(Rect.fromCenter(center: rect.bottomRight, width: 9, height: 9), Paint()..color = Colors.white);
          canvas.drawRect(
              Rect.fromCenter(center: rect.bottomRight, width: 9, height: 9),
              Paint()
                ..color = blu
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.5);
        }
      }
    }
    if (_gesto == _Gesto.disegna && _anteprima != null && _pagina == pagina) {
      final rect = _rect(_anteprima!, m);
      canvas.drawRect(rect, Paint()..color = const Color(0x332E6BE6));
      canvas.drawRect(
          rect,
          Paint()
            ..color = blu
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5);
    }
  }
}
