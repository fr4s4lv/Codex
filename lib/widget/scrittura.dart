import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:pdf_nativo/pdf_nativo.dart';

import '../motore.dart';
import '../motore/annotazioni.dart';
import '../servizi/biblioteca.dart';
import '../servizi/sessione.dart';
import 'dialoghi.dart';

/// Trasforma un disegno a mano libera (scrittura con la penna o il dito) in una casella di testo,
/// con il riconoscimento del testo del sistema.
Future<void> scritturaInTesto(BuildContext context, DocumentoAperto doc, Annotazione a) async {
  final pagina = a.pagina;
  final r = a.rettangolo;
  final m = doc.pagine[pagina].matriceVista;
  final angoli = [m.applica(r.x0, r.y0), m.applica(r.x1, r.y0), m.applica(r.x0, r.y1), m.applica(r.x1, r.y1)];
  final misura = doc.misure[pagina];
  const margine = 6.0;
  final vx0 = math.max(0.0, angoli.map((e) => e.$1).reduce(math.min) - margine), vx1 = math.min(misura.width, angoli.map((e) => e.$1).reduce(math.max) + margine);
  final vy0 = math.max(0.0, angoli.map((e) => e.$2).reduce(math.min) - margine), vy1 = math.min(misura.height, angoli.map((e) => e.$2).reduce(math.max) + margine);
  final lw = vx1 - vx0, lh = vy1 - vy0;
  if (lw <= 2 || lh <= 2) return;
  final scala = math.max(3.0, 1800 / math.max(lw, lh)).clamp(1.0, 12.0);
  final pw = (lw * scala).round(), ph = (lh * scala).round();
  List<(String, double, double, double, double)> parole;
  try {
    final img = await doc.nativo.disegna(pagina, pw, ph, area: [vx0 / misura.width, vy0 / misura.height, lw / misura.width, lh / misura.height]);
    final png = (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    img.dispose();
    parole = await DocumentoNativo.riconosciTesto(png, lingue: const ['it-IT', 'en-US']);
  } on ErrorePdfNativo catch (e) {
    if (context.mounted) avviso(context, 'Riconoscimento non riuscito: ${e.messaggio}');
    return;
  }
  if (!context.mounted) return;
  if (parole.isEmpty) {
    avviso(context, 'Nessuna scrittura riconosciuta');
    return;
  }
  // righe: parole con la stessa fascia verticale
  final ordinate = [...parole]..sort((x, y) => (x.$3 + x.$5).compareTo(y.$3 + y.$5));
  final righe = <List<(String, double, double, double, double)>>[];
  for (final w in ordinate) {
    final centro = (w.$3 + w.$5) / 2;
    final riga = righe.where((rr) {
      final c = rr.map((x) => (x.$3 + x.$5) / 2).reduce((a, b) => a + b) / rr.length;
      final h = rr.map((x) => x.$5 - x.$3).reduce(math.max);
      return (centro - c).abs() < h * 0.6;
    }).firstOrNull;
    if (riga != null) {
      riga.add(w);
    } else {
      righe.add([w]);
    }
  }
  final testo = [
    for (final rr in righe) (rr..sort((x, y) => x.$2.compareTo(y.$2))).map((w) => w.$1).join(' '),
  ].join('\n');
  final altezzaMedia = parole.map((w) => (w.$5 - w.$3) * lh).reduce((a, b) => a + b) / parole.length;
  final dim = (altezzaMedia * 0.75).clamp(6.0, 72.0).toDouble();
  final corretto = await chiediTesto(context, 'Testo riconosciuto', 'Correggere se serve', iniziale: testo, conferma: 'Inserisci', multiriga: true);
  if (corretto == null || corretto.trim().isEmpty || !context.mounted) return;
  final c = doc.pdf.risolvi(a.d['C']);
  var colore = Colore.nero;
  if (c is PdfArray && c.length >= 3) colore = Colore(c[0].reale ?? 0, c[1].reale ?? 0, c[2].reale ?? 0);
  await doc.modifica('Scrittura in testo', () {
    doc.pdf.aggiungiTesto(pagina, r, corretto.trim(), dimensione: dim, colore: colore, autore: Impostazioni.istanza.autore.value, tipoIntento: 'FreeTextTypewriter');
    doc.pdf.eliminaAnnotazione(a);
  }, testoCambiato: false);
}
