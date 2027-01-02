import 'dart:io';
import 'dart:typed_data';

import 'package:codex/motore.dart';
import 'package:codex/motore/annotazioni.dart' show Colore;
import 'package:codex/motore/elementi.dart';
import 'package:codex/motore/font/truetype.dart';
import 'package:codex/motore/immagini.dart';
import 'package:codex/motore/impaginatore.dart';
import 'package:codex/motore/modifica_testo.dart';
import 'package:flutter_test/flutter_test.dart';

PdfDocumento _riapri(PdfDocumento d) => PdfDocumento.apri(d.salvaCompleto());
TestoPagina _t(PdfDocumento d, [int p = 0]) => EstrattoreTesto(d).estrai(d.pagine()[p]);

void main() {
  test('blocchi di testo e sostituzione del paragrafo', () {
    final d = PdfDocumento.nuovo();
    final lungo = List.filled(30, 'parola').join(' ');
    Impaginatore(d).impagina([
      Paragrafo([const Segmento('Titolo')], titolo: 1),
      Paragrafo([Segmento(lungo)]),
      Paragrafo([const Segmento('Ultima riga separata')], spazioPrima: 40),
    ]);
    final r = _riapri(d);
    final t = _t(r);
    final blocchi = blocchiTesto(t, 0);
    expect(blocchi.length, 3);
    expect(blocchi[0].testo, 'Titolo');
    expect(blocchi[1].righe.length > 1, true);
    expect(blocchi[1].testo, lungo);
    final ultimaPrima = t.glifi[blocchi[2].righe.first.first].base0;
    final b = blocchi[1];
    final nuovo = 'Testo nuovo più breve, città.';
    expect(r.sostituisciBlocco(b, t, nuovo, List.filled(nuovo.length, b.stili.first)), true);
    final r2 = _riapri(r);
    final t2 = _t(r2);
    expect(t2.testo.contains('parola'), false);
    expect(t2.testo.contains(nuovo), true);
    expect(t2.testo.contains('Titolo'), true);
    // la riga dopo il paragrafo non si sposta
    final b2 = blocchiTesto(t2, 0).firstWhere((x) => x.testo == 'Ultima riga separata');
    final dopo = t2.glifi[b2.righe.first.first].base0;
    expect(dopo.x, closeTo(ultimaPrima.x, 0.01));
    expect(dopo.y, closeTo(ultimaPrima.y, 0.01));
  });

  test('togliere una parola lascia le altre al loro posto', () {
    final d = PdfDocumento.nuovo();
    final p = d.inserisciPaginaVuota(0);
    final f = d.aggiungi(PdfDizionario({'Type': const PdfNome('Font'), 'Subtype': const PdfNome('Type1'), 'BaseFont': const PdfNome('Helvetica'), 'Encoding': const PdfNome('WinAnsiEncoding')}));
    final n = p.aggiungiRisorsa('Font', f, prefisso: 'F');
    d.pagine()[0].impostaContenuto(Uint8List.fromList('BT /$n 20 Tf 2 Tc 72 700 Td (uno due tre) Tj ET'.codeUnits));
    final r = _riapri(d);
    final t = _t(r);
    final xTre = t.glifi.firstWhere((g) => g.testo == 't').base0.x;
    final via = {for (var i = 4; i < 8; i++) i}; // "due "
    final pg = r.pagine()[0];
    pg.impostaOperazioni(togliGlifi(pg.operazioni(), t.glifi, via));
    final t2 = _t(_riapri(r));
    expect(t2.testo.replaceAll(RegExp(r'\s+'), ' '), 'uno tre');
    expect(t2.glifi.firstWhere((g) => g.testo == 't').base0.x, closeTo(xTre, 0.01));
  });

  test('immagini: riconoscimento, spostamento, eliminazione', () {
    final d = PdfDocumento.nuovo();
    final im = d.immagineRgba(2, 2, Uint8List.fromList(List.filled(16, 200)));
    paginaImmagine(d, im, larghezza: 400, altezza: 400, margine: 100);
    final r = _riapri(d);
    final e = r.elementi(0).where((x) => x.tipo == TipoElemento.immagine).single;
    expect(e.riquadro.x0, closeTo(100, 0.01));
    r.spostaElemento(0, e, 10, -20);
    final r2 = _riapri(r);
    final e2 = r2.elementi(0).where((x) => x.tipo == TipoElemento.immagine).single;
    expect(e2.riquadro.x0, closeTo(110, 0.01));
    expect(e2.riquadro.y0, closeTo(80, 0.01));
    r2.eliminaElemento(0, e2);
    expect(_riapri(r2).elementi(0).where((x) => x.tipo == TipoElemento.immagine), isEmpty);
  });

  test('font TrueType incorporato: caratteri non latini', () {
    final f = FontTrueType(File('assets/fonts/Inter.ttf').readAsBytesSync());
    expect(f.glifo('A'.codeUnitAt(0)) != 0, true);
    final d = PdfDocumento.nuovo();
    d.inserisciPaginaVuota(0);
    const testo = 'Ελληνικά – Čeština ŵ';
    d.scriviTesto(0, testo, List.filled(testo.length, const StileCarattere(dimensione: 14, colore: Colore.nero)), 72, 700, 1, 0, 400, 17, Allineamento.sinistra,
        incorporabili: (_, __) => f);
    final r = _riapri(d);
    expect(_t(r).testo, testo);
    final sub = f.sottoinsieme({f.glifo('A'.codeUnitAt(0))});
    expect(FontTrueType(sub).numeroGlifi, f.numeroGlifi);
  });
}
