import 'dart:typed_data';

import 'package:codex/motore.dart';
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
}
