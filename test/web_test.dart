import 'dart:typed_data';

import 'package:codex/motore.dart';
import 'package:codex/motore/impaginatore.dart';
import 'package:codex/motore/opuscolo.dart';
import 'package:codex/motore/pagine_web.dart';
import 'package:flutter_test/flutter_test.dart';

PdfDocumento _riapri(PdfDocumento d) => PdfDocumento.apri(d.salvaCompleto());

void main() {
  test('pagina web lunga divisa in fogli A4 senza tagliare le righe', () {
    final d = PdfDocumento.nuovo();
    d.inserisciPaginaVuota(0, larghezza: 820, altezza: 5000);
    final p = d.pagine()[0];
    final f = p.aggiungiRisorsa('Font', d.aggiungi(PdfDizionario({'Type': const PdfNome('Font'), 'Subtype': const PdfNome('Type1'), 'BaseFont': const PdfNome('Helvetica')})));
    final b = StringBuffer('BT /$f 18 Tf ');
    for (var i = 0; i < 180; i++) {
      b.write('1 0 0 1 40 ${4960 - i * 27} Tm (Riga $i) Tj ');
    }
    b.write('ET');
    p.aggiungiContenuto(Uint8List.fromList(b.toString().codeUnits));
    final r = _riapri(d);
    r.dividiInFogli();
    final r2 = _riapri(r);
    final pg = r2.pagine();
    expect(pg.length, greaterThan(3));
    expect(pg.every((x) => (x.larghezza - 595.28).abs() < 0.5), true);
    final righe = <String>[];
    for (final x in pg) {
      righe.addAll(EstrattoreTesto(r2).estrai(x).testo.split('\n').where((t) => t.trim().isNotEmpty));
    }
    // ogni riga compare una sola volta: nessuna è stata tagliata a metà tra due fogli
    expect(righe.length, 180);
    expect(righe.first, 'Riga 0');
    expect(righe.last, 'Riga 179');
    // e di nuovo in una pagina continua
    r2.uniscInPagineContinue();
    final r3 = _riapri(r2);
    expect(r3.pagine().length, 1);
  });

  test('opuscolo: ordine delle pagine a quaderno', () {
    expect(ordineFascicolo(0, 2, 8), [(7, 0, 1, 6), (5, 2, 3, 4)]);
    expect(ordineFascicolo(0, 2, 6), [(-1, 0, 1, -1), (5, 2, 3, 4)]);
    final d = PdfDocumento.nuovo();
    Impaginatore(d).impagina([
      for (var i = 1; i <= 6; i++) ...[Paragrafo([Segmento('Pagina $i')]), if (i < 6) InterruzionePagina()]
    ]);
    final op = creaOpuscolo(_riapri(d), const OpzioniOpuscolo());
    final pg = op.pagine();
    expect(pg.length, 4);
    expect(pg.every((p) => (p.larghezza - 841.89).abs() < 0.5), true);
    String t(int i) => EstrattoreTesto(op).estrai(pg[i]).testo.replaceAll('\n', ' ').trim();
    expect(t(0).contains('Pagina 1'), true);
    expect(t(1).contains('Pagina 2') && t(1).contains('Pagina 3'), false);
    expect(t(2), anyOf('Pagina 6 Pagina 3', 'Pagina 6  Pagina 3', contains('Pagina 6')));
  });
}
