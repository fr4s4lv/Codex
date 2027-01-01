import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../motore.dart';
import '../motore/annotazioni.dart';
import '../motore/moduli.dart';
import '../motore/redazione.dart';
import '../servizi/biblioteca.dart';
import '../servizi/sessione.dart';
import '../widget/vista_pagine.dart';

enum StrumentoRedazione { testo, area, seleziona, firma }

/// Strumenti della modalità "Proteggi": si segnano testo e aree da redigere (cancellare per sempre).
class GestoreRedazione extends GestoreInterazione {
  GestoreRedazione({required this.doc, required this.suFirma});
  final DocumentoAperto doc;

  /// Strumento "Firma con certificato": riquadro disegnato, oppure campo firma toccato.
  final void Function(int pagina, Rettangolo? riquadro, Campo? campo) suFirma;

  StrumentoRedazione strumento = StrumentoRedazione.testo;
  Annotazione? selezionata;

  int _pagina = -1;
  double _x0 = 0, _y0 = 0, _x1 = 0, _y1 = 0;
  bool _attivo = false;

  void scegli(StrumentoRedazione s) {
    strumento = s;
    selezionata = null;
    notifyListeners();
  }

  List<Annotazione> segni() {
    final out = <Annotazione>[];
    for (var i = 0; i < doc.pagine.length; i++) {
      try {
        out.addAll(doc.pdf.annotazioni(i).where((a) => a.tipo == 'Redact'));
      } catch (_) {}
    }
    return out;
  }

  @override
  MouseCursor get cursore => switch (strumento) {
        StrumentoRedazione.testo => SystemMouseCursors.text,
        StrumentoRedazione.area || StrumentoRedazione.firma => SystemMouseCursors.precise,
        StrumentoRedazione.seleziona => SystemMouseCursors.basic,
      };

  @override
  bool get catturaTrascinamento => strumento != StrumentoRedazione.seleziona;

  @override
  void inizio(int pagina, double x, double y) {
    if (strumento == StrumentoRedazione.seleziona) return;
    _pagina = pagina;
    _x0 = _x1 = x;
    _y0 = _y1 = y;
    _attivo = true;
    notifyListeners();
  }

  @override
  void movimento(int pagina, double x, double y) {
    if (!_attivo || pagina != _pagina) return;
    _x1 = x;
    _y1 = y;
    notifyListeners();
  }

  List<List<double>> _quadTesto() {
    final t = doc.testo(_pagina);
    var a = t.carattereVicino(_x0, _y0), b = t.carattereVicino(_x1, _y1);
    if (a < 0 || b < 0) return const [];
    if (b < a) (a, b) = (b, a);
    if (a == b) {
      final (p, q) = t.parola(a);
      a = p;
      b = q;
    }
    return [for (final q in t.quadrilateri(a, b)) [q[3].x, q[3].y, q[2].x, q[2].y, q[0].x, q[0].y, q[1].x, q[1].y]];
  }

  List<List<double>> _quadArea() {
    final x0 = math.min(_x0, _x1), x1 = math.max(_x0, _x1), y0 = math.min(_y0, _y1), y1 = math.max(_y0, _y1);
    if (x1 - x0 < 2 || y1 - y0 < 2) return const [];
    return [
      [x0, y1, x1, y1, x0, y0, x1, y0]
    ];
  }

  @override
  void fine() {
    if (!_attivo) return;
    _attivo = false;
    final q = strumento == StrumentoRedazione.testo ? _quadTesto() : _quadArea();
    if (strumento == StrumentoRedazione.firma) {
      if (q.isNotEmpty && (q[0][2] - q[0][0]) > 30 && (q[0][1] - q[0][5]) > 14) {
        suFirma(_pagina, Rettangolo(q[0][0], q[0][5], q[0][2], q[0][1]), null);
      }
      notifyListeners();
      return;
    }
    if (q.isNotEmpty) {
      final p = _pagina;
      doc.modifica('Segna per la redazione', () => doc.pdf.segnaRedazione(p, q, autore: Impostazioni.istanza.autore.value), testoCambiato: false);
    }
    notifyListeners();
  }

  @override
  void annullaGesto() {
    _attivo = false;
    notifyListeners();
  }

  @override
  void tocco(int pagina, double x, double y) {
    if (strumento == StrumentoRedazione.firma) {
      try {
        for (final c in doc.pdf.campi()) {
          if (c.tipo != TipoCampo.firma || c.ereditato('V') != null) continue;
          for (final w in c.widget) {
            if (w.pagina == pagina && w.rettangolo.contiene(x, y)) {
              suFirma(pagina, w.rettangolo, c);
              return;
            }
          }
        }
      } catch (_) {}
      // un tocco senza campo: riquadro di misura normale centrato sul punto
      suFirma(pagina, Rettangolo(x - 90, y - 24, x + 90, y + 24), null);
      return;
    }
    selezionata = null;
    for (final a in segni()) {
      if (a.pagina == pagina && a.rettangolo.contiene(x, y)) selezionata = a;
    }
    if (selezionata == null && strumento == StrumentoRedazione.testo) {
      // un tocco sul testo segna la parola
      _pagina = pagina;
      _x0 = _x1 = x;
      _y0 = _y1 = y;
      final q = _quadTesto();
      if (q.isNotEmpty) {
        doc.modifica('Segna per la redazione', () => doc.pdf.segnaRedazione(pagina, q, autore: Impostazioni.istanza.autore.value), testoCambiato: false);
      }
    }
    notifyListeners();
  }

  Future<void> eliminaSelezionata() async {
    final a = selezionata;
    if (a == null) return;
    selezionata = null;
    await doc.modifica('Togli il segno di redazione', () => doc.pdf.eliminaAnnotazione(a), testoCambiato: false);
  }

  @override
  KeyEventResult tasto(KeyEvent e) {
    if (e is KeyDownEvent && selezionata != null && (e.logicalKey == LogicalKeyboardKey.delete || e.logicalKey == LogicalKeyboardKey.backspace)) {
      eliminaSelezionata();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void disegna(Canvas canvas, int pagina, Matrice m) {
    const rosso = Color(0xFFD9261C);
    Path percorso(List<List<double>> quad) {
      final p = Path();
      for (final q in quad) {
        final (ax, ay) = m.applica(q[0], q[1]);
        final (bx, by) = m.applica(q[2], q[3]);
        final (cx, cy) = m.applica(q[6], q[7]);
        final (dx, dy) = m.applica(q[4], q[5]);
        p
          ..moveTo(ax, ay)
          ..lineTo(bx, by)
          ..lineTo(cx, cy)
          ..lineTo(dx, dy)
          ..close();
      }
      return p;
    }

    final s = selezionata;
    if (s != null && s.pagina == pagina) {
      final r = s.rettangolo;
      final (ax, ay) = m.applica(r.x0, r.y0);
      final (bx, by) = m.applica(r.x1, r.y1);
      canvas.drawRect(Rect.fromPoints(Offset(ax, ay), Offset(bx, by)).inflate(2), Paint()..color = const Color(0x44D9261C));
    }
    if (_attivo && _pagina == pagina) {
      final q = strumento == StrumentoRedazione.testo ? _quadTesto() : _quadArea();
      final p = percorso(q);
      canvas.drawPath(p, Paint()..color = strumento == StrumentoRedazione.firma ? const Color(0x332E6BE6) : const Color(0x55000000));
      canvas.drawPath(
          p,
          Paint()
            ..color = rosso
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5);
    }
  }
}

/// Applica i segni di redazione. Le immagini JPEG toccate si decodificano prima (in modo asincrono)
/// con il sistema, poi il motore annerisce i pixel coperti.
Future<int> applicaRedazioniApp(DocumentoAperto doc, Future<(int, int, Uint8List)?> Function(Uint8List) decodificaSistema) async {
  // primo giro di prova, solo per sapere quali immagini servono
  final richieste = <Uint8List>[];
  final prima = doc.pdf.fotografa();
  try {
    doc.pdf.applicaRedazioni(() => [for (var i = 0; i < doc.pagine.length; i++) doc.testo(i)], decodifica: (d, f) {
      richieste.add(d);
      return null;
    });
  } catch (_) {}
  doc.pdf.ripristina(prima);
  final pronte = <int, (int, int, Uint8List)?>{};
  for (final d in richieste) {
    pronte[Object.hashAll(d)] = await decodificaSistema(d);
  }
  return doc.modifica('Applica le redazioni', () {
    final testi = [for (var i = 0; i < doc.pagine.length; i++) doc.testo(i)];
    return doc.pdf.applicaRedazioni(() => testi, decodifica: (d, f) => pronte[Object.hashAll(d)]);
  });
}
