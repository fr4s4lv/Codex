import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../motore.dart';
import '../motore/annotazioni.dart';
import '../motore/immagini.dart';
import '../motore/moduli.dart';
import '../servizi/biblioteca.dart';
import '../servizi/sessione.dart';
import '../widget/firma.dart' show pngFirmaColorata;
import '../widget/vista_pagine.dart';

enum StrumentoCompila { campi, testo, spunta, croce, punto, data, firma, iniziali }

const nomiCompila = {
  StrumentoCompila.campi: 'Compila i campi',
  StrumentoCompila.testo: 'Aggiungi testo',
  StrumentoCompila.spunta: 'Segno di spunta',
  StrumentoCompila.croce: 'Croce',
  StrumentoCompila.punto: 'Punto',
  StrumentoCompila.data: 'Data di oggi',
  StrumentoCompila.firma: 'Firma',
  StrumentoCompila.iniziali: 'Iniziali',
};

const iconeCompila = {
  StrumentoCompila.campi: Icons.edit_note,
  StrumentoCompila.testo: Icons.title,
  StrumentoCompila.spunta: Icons.check,
  StrumentoCompila.croce: Icons.close,
  StrumentoCompila.punto: Icons.circle,
  StrumentoCompila.data: Icons.today_outlined,
  StrumentoCompila.firma: Icons.draw,
  StrumentoCompila.iniziali: Icons.gesture,
};

/// Compila e firma: campi dei moduli, testo libero, simboli e firme disegnate.
class GestoreCompila extends GestoreInterazione {
  final DocumentoAperto doc;
  final Future<String?> Function(String titolo, String iniziale, {bool multiriga}) chiediTesto;
  final Future<Map<String, dynamic>?> Function(String tipo) scegliFirma;
  final Future<List<String>?> Function(Campo c) scegliDaElenco;
  GestoreCompila({required this.doc, required this.chiediTesto, required this.scegliFirma, required this.scegliDaElenco}) {
    _campi = doc.pdf.campi();
    doc.addListener(_ricarica);
  }

  StrumentoCompila strumento = StrumentoCompila.campi;
  double dimensioneTesto = 12;
  int colore = 0xFF000000;
  List<Campo> _campi = const [];
  List<Campo> get campi => _campi;

  /// Campo di testo in modifica (con il widget su cui si scrive).
  (Campo, WidgetCampo)? attivo;

  bool evidenziaCampi = true;

  void _ricarica() {
    _campi = doc.pdf.campi();
    if (attivo != null) {
      final nome = attivo!.$1.nome, w = attivo!.$2.rif.numero;
      attivo = null;
      for (final c in _campi) {
        if (c.nome == nome) {
          for (final x in c.widget) {
            if (x.rif.numero == w) attivo = (c, x);
          }
        }
      }
    }
  }

  @override
  void dispose() {
    doc.removeListener(_ricarica);
    super.dispose();
  }

  void scegli(StrumentoCompila s) {
    strumento = s;
    attivo = null;
    notifyListeners();
  }

  @override
  bool get catturaTrascinamento => false;

  @override
  MouseCursor get cursore => strumento == StrumentoCompila.campi ? SystemMouseCursors.click : SystemMouseCursors.precise;

  (Campo, WidgetCampo)? campoIn(int pagina, double x, double y) {
    for (final c in _campi) {
      for (final w in c.widget) {
        if (w.pagina == pagina && w.rettangolo.contiene(x, y)) return (c, w);
      }
    }
    return null;
  }

  Future<void> _esegui(String d, void Function() f) => doc.modifica(d, f, testoCambiato: false);

  @override
  void tocco(int pagina, double x, double y) async {
    final campo = campoIn(pagina, x, y);
    if (strumento == StrumentoCompila.campi || (campo != null && strumento == StrumentoCompila.testo)) {
      if (campo == null) {
        attivo = null;
        notifyListeners();
        return;
      }
      await attiva(campo);
      return;
    }
    final autore = Impostazioni.istanza.autore.value;
    final s = dimensioneTesto;
    switch (strumento) {
      case StrumentoCompila.testo:
        final t = await chiediTesto('Aggiungi testo', '', multiriga: true);
        if (t == null || t.trim().isEmpty) return;
        final righe = righeStandard(t, 'Helvetica', s, 10000);
        final w = righe.map((r) => larghezzaStandard('Helvetica', r, s)).fold<double>(20, math.max) + 6;
        final h = righe.length * s * 1.18 + 4;
        await _esegui('Testo', () => doc.pdf.aggiungiTesto(pagina, Rettangolo(x, y - h, x + w, y), t,
            dimensione: s, colore: Colore.argb(colore), autore: autore, tipoIntento: 'FreeTextTypewriter'));
      case StrumentoCompila.data:
        final d = DateTime.now();
        final t = '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
        final w = larghezzaStandard('Helvetica', t, s) + 6;
        await _esegui('Data', () => doc.pdf.aggiungiTesto(pagina, Rettangolo(x, y - s * 1.3, x + w, y), t,
            dimensione: s, colore: Colore.argb(colore), autore: autore, tipoIntento: 'FreeTextTypewriter'));
      case StrumentoCompila.spunta:
      case StrumentoCompila.croce:
        final l = s * 1.1;
        final tratti = strumento == StrumentoCompila.spunta
            ? [
                [(0.1, 0.55), (0.38, 0.85), (0.92, 0.12)]
              ]
            : [
                [(0.12, 0.12), (0.88, 0.88)],
                [(0.88, 0.12), (0.12, 0.88)]
              ];
        await _esegui(nomiCompila[strumento]!, () => doc.pdf.aggiungiTimbroTratti(pagina, Rettangolo(x - l / 2, y - l / 2, x + l / 2, y + l / 2), tratti,
            colore: Colore.argb(colore), spessore: math.max(1, s / 8), autore: autore, soggetto: nomiCompila[strumento]!));
      case StrumentoCompila.punto:
        final r = s * 0.3;
        await _esegui('Punto', () => doc.pdf.aggiungiForma(pagina, 'Circle', Rettangolo(x - r, y - r, x + r, y + r),
            Stile(colore: Colore.argb(colore), riempimento: Colore.argb(colore), spessore: 0.5), autore: autore));
      case StrumentoCompila.firma:
      case StrumentoCompila.iniziali:
        final tipo = strumento == StrumentoCompila.firma ? 'firma' : 'iniziali';
        final f = await scegliFirma(tipo);
        if (f == null) return;
        await mettiFirma(pagina, x, y, f, campo: campo?.$2);
      case StrumentoCompila.campi:
        break;
    }
  }

  /// Mette una firma salvata centrata nel punto (o dentro il campo firma, se c'è).
  Future<void> mettiFirma(int pagina, double x, double y, Map<String, dynamic> f, {WidgetCampo? campo}) async {
    final png = f['png'] != null ? await pngFirmaColorata(f) : null;
    final tratti = [
      for (final t in (f['tratti'] as List? ?? const []))
        [for (final q in (t as List)) ...[((q as List)[0] as num).toDouble(), (q[1] as num).toDouble()]]
    ];
    final pt = [
      for (final t in tratti) [for (var i = 0; i + 1 < t.length; i += 2) (t[i], t[i + 1])]
    ];
    final proporzione = ((f['proporzione'] as num?) ?? 3).toDouble();
    final iniziali = f['tipo'] == 'iniziali';
    Rettangolo r;
    if (campo != null) {
      final c = campo.rettangolo;
      var w = c.larghezza, h = w / proporzione;
      if (h > c.altezza) {
        h = c.altezza;
        w = h * proporzione;
      }
      r = Rettangolo(c.x0 + (c.larghezza - w) / 2, c.y0 + (c.altezza - h) / 2, c.x0 + (c.larghezza + w) / 2, c.y0 + (c.altezza + h) / 2);
    } else {
      final w = iniziali ? 60.0 : 150.0;
      final h = w / proporzione;
      r = Rettangolo(x - w / 2, y - h / 2, x + w / 2, y + h / 2);
    }
    if (png != null) {
      await _esegui(iniziali ? 'Iniziali' : 'Firma', () {
        final im = doc.pdf.immaginePng(png);
        if (im == null) return;
        doc.pdf.aggiungiTimbroImmagine(pagina, r, im.rif, autore: Impostazioni.istanza.autore.value, soggetto: iniziali ? 'Iniziali' : 'Firma');
      });
      return;
    }
    await _esegui(iniziali ? 'Iniziali' : 'Firma', () => doc.pdf.aggiungiTimbroTratti(pagina, r, pt,
        colore: Colore.argb((f['colore'] as int?) ?? 0xFF10204A), spessore: ((f['spessore'] as num?) ?? 1.6).toDouble(), autore: Impostazioni.istanza.autore.value, soggetto: iniziali ? 'Iniziali' : 'Firma'));
  }

  Future<void> attiva((Campo, WidgetCampo) campo) async {
    final (c, w) = campo;
    if (c.solaLettura) return;
    switch (c.tipo) {
      case TipoCampo.testo:
        attivo = campo;
        notifyListeners();
      case TipoCampo.casella:
        final acceso = c.selezionata;
        await _esegui('Casella', () => doc.pdf.impostaCasella(c, acceso ? null : (w.statoAcceso ?? 'Yes')));
      case TipoCampo.radio:
        await _esegui('Scelta', () => doc.pdf.impostaCasella(c, w.statoAcceso ?? 'Yes'));
      case TipoCampo.scelta:
      case TipoCampo.elenco:
        final v = await scegliDaElenco(c);
        if (v == null) return;
        if (c.tipo == TipoCampo.scelta) {
          await _esegui('Scelta', () => doc.pdf.impostaTesto(c, v.isEmpty ? '' : v.first));
        } else {
          await _esegui('Elenco', () => doc.pdf.impostaSceltaMultipla(c, v));
        }
      case TipoCampo.firma:
        final f = await scegliFirma('firma');
        if (f != null) await mettiFirma(w.pagina, 0, 0, f, campo: w);
      case TipoCampo.pulsante:
        break;
    }
  }

  /// Conferma il testo del campo attivo e passa al successivo (Tab) se richiesto.
  Future<void> conferma(String valore, {bool successivo = false, bool precedente = false}) async {
    final a = attivo;
    if (a == null) return;
    final (c, _) = a;
    if (valore != c.valore) {
      await _esegui('Compila «${c.nomeBreve}»', () => doc.pdf.impostaTesto(c, valore));
    }
    if (!successivo && !precedente) {
      attivo = null;
      notifyListeners();
      return;
    }
    // ordine: pagina, poi dall'alto in basso e da sinistra a destra
    final elenco = <(Campo, WidgetCampo)>[
      for (final x in _campi)
        if (x.tipo == TipoCampo.testo && !x.solaLettura)
          for (final w in x.widget) (x, w)
    ]..sort((p, q) {
        if (p.$2.pagina != q.$2.pagina) return p.$2.pagina.compareTo(q.$2.pagina);
        final dy = q.$2.rettangolo.y1.compareTo(p.$2.rettangolo.y1);
        if ((p.$2.rettangolo.y1 - q.$2.rettangolo.y1).abs() > 4) return dy;
        return p.$2.rettangolo.x0.compareTo(q.$2.rettangolo.x0);
      });
    final i = elenco.indexWhere((e) => e.$1.nome == c.nome && e.$2.rif.numero == a.$2.rif.numero);
    if (elenco.isEmpty) {
      attivo = null;
    } else {
      final j = ((i < 0 ? 0 : i) + (precedente ? -1 : 1)) % elenco.length;
      attivo = elenco[j < 0 ? j + elenco.length : j];
    }
    notifyListeners();
  }

  @override
  KeyEventResult tasto(KeyEvent e) {
    if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape && attivo != null) {
      attivo = null;
      notifyListeners();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void disegna(Canvas canvas, int pagina, Matrice m) {
    if (!evidenziaCampi) return;
    for (final c in _campi) {
      for (final w in c.widget) {
        if (w.pagina != pagina) continue;
        final r = w.rettangolo;
        final (ax, ay) = m.applica(r.x0, r.y0);
        final (bx, by) = m.applica(r.x1, r.y1);
        final rect = Rect.fromPoints(Offset(ax, ay), Offset(bx, by));
        final attuale = attivo != null && attivo!.$2.rif.numero == w.rif.numero;
        canvas.drawRect(rect, Paint()..color = (c.obbligatorio ? const Color(0x22E53935) : const Color(0x222E6BE6)));
        canvas.drawRect(
            rect,
            Paint()
              ..color = attuale ? const Color(0xFF2E6BE6) : (c.obbligatorio ? const Color(0x99E53935) : const Color(0x662E6BE6))
              ..style = PaintingStyle.stroke
              ..strokeWidth = attuale ? 2 : 1);
      }
    }
  }
}
