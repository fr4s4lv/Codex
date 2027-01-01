import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:codex/motore.dart';
import 'package:codex/motore/confronto.dart';
import 'package:codex/motore/elementi.dart';
import 'package:codex/motore/esporta.dart';
import 'package:codex/motore/immagini.dart';
import 'package:codex/motore/impaginatore.dart';
import 'package:codex/motore/jpeg.dart';
import 'package:codex/motore/ocr.dart';
import 'package:codex/motore/ottimizza.dart';
import 'package:flutter_test/flutter_test.dart';

PdfDocumento _riapri(PdfDocumento d) => PdfDocumento.apri(d.salvaCompleto());

PdfDocumento _doc(List<Blocco> blocchi) {
  final d = PdfDocumento.nuovo();
  Impaginatore(d).impagina(blocchi);
  return _riapri(d);
}

List<TestoPagina> _testi(PdfDocumento d) => [for (final p in d.pagine()) EstrattoreTesto(d).estrai(p)];

void main() {
  test('tabelle JPEG: numero dei valori di Huffman', () {
    expect(bitsAcLum.fold<int>(0, (a, b) => a + b), valAcLum.length);
    expect(bitsAcCrom.fold<int>(0, (a, b) => a + b), valAcCrom.length);
    expect(bitsDcLum.fold<int>(0, (a, b) => a + b), valDc.length);
    expect(bitsDcCrom.fold<int>(0, (a, b) => a + b), valDc.length);
  });

  testWidgets('JPEG: il sistema legge ciò che Codex scrive', (tester) async {
    const w = 61, h = 37;
    final px = Uint8List(w * h * 3);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final i = (y * w + x) * 3;
        px[i] = (x * 255 ~/ w);
        px[i + 1] = (y * 255 ~/ h);
        px[i + 2] = 128;
      }
    }
    final j = codificaJpeg(w, h, px, 3, qualita: 90);
    final g = codificaJpeg(w, h, Uint8List.fromList([for (var i = 0; i < w * h; i++) px[i * 3]]), 1, qualita: 90);
    await tester.runAsync(() async {
      for (final (dati, grigio) in [(j, false), (g, true)]) {
        final codec = await ui.instantiateImageCodec(dati);
        final f = await codec.getNextFrame();
        expect(f.image.width, w);
        expect(f.image.height, h);
        final rgba = (await f.image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
        // confronto del colore in alcuni punti (tolleranza della compressione)
        for (final (x, y) in const [(5, 5), (30, 18), (55, 30)]) {
          final i = (y * w + x) * 4, k = (y * w + x) * 3;
          expect((rgba[i] - px[k]).abs(), lessThan(14), reason: 'rosso in $x,$y');
          if (!grigio) expect((rgba[i + 1] - px[k + 1]).abs(), lessThan(14), reason: 'verde in $x,$y');
        }
      }
    });
  });

  test('confronto: parole cambiate, aggiunte e tolte', () {
    final a = _doc([Paragrafo([Segmento('Il contratto dura tre anni e si rinnova in automatico salvo disdetta.')])]);
    final b = _doc([Paragrafo([Segmento('Il contratto dura cinque anni e si rinnova salvo disdetta scritta.')])]);
    final d = confronta(_testi(a), _testi(b));
    expect(d.map((x) => x.tipo).toList(), [TipoDifferenza.cambiato, TipoDifferenza.tolto, TipoDifferenza.cambiato]);
    expect(d[0].testoVecchio, 'tre');
    expect(d[0].testoNuovo, 'cinque');
    expect(d[1].testoVecchio, 'in automatico');
    expect(d[2].testoVecchio, 'disdetta.');
    expect(d[2].testoNuovo, 'disdetta scritta.');
    expect(confronta(_testi(a), _testi(a)), isEmpty);
  });

  test('esportazione: Word, Excel, HTML, Markdown, RTF', () {
    final d = _doc([
      Paragrafo([Segmento('Relazione annuale')], titolo: 1),
      Paragrafo([Segmento('Questo è il primo paragrafo con una parola '), Segmento('importante', grassetto: true), Segmento(' nel testo.')]),
      Paragrafo([Segmento('Prima voce dell\'elenco')], segno: '•'),
      Paragrafo([Segmento('Seconda voce dell\'elenco')], segno: '•'),
    ]);
    final s = strutturaDocumento(d, _testi(d));
    final par = s.blocchi.whereType<Paragrafo>().toList();
    expect(par.first.titolo, 1);
    expect(par.first.testo, 'Relazione annuale');
    expect(par.where((p) => p.segno == '•').length, 2);
    expect(par[1].segmenti.any((x) => x.grassetto && x.testo.contains('importante')), true);
    final docx = ZipDecoder().decodeBytes(comeDocx(s));
    final xml = String.fromCharCodes(docx.findFile('word/document.xml')!.content as List<int>);
    expect(xml.contains('Titolo1'), true);
    expect(xml.contains('importante'), true);
    expect(comeHtml(s).contains('Relazione annuale</h1>'), true);
    expect(comeMarkdown(s).contains('# Relazione annuale'), true);
    expect(comeMarkdown(s).contains('**importante**'), true);
    expect(comeRtf(s).startsWith('{\\rtf1'), true);
    expect(comeTesto(s).contains('• Prima voce'), true);
    final t = _doc([
      Tabella([
        [[Paragrafo([Segmento('Voce')])], [Paragrafo([Segmento('Importo')])]],
        [[Paragrafo([Segmento('Affitto')])], [Paragrafo([Segmento('1.250,00')])]],
      ])
    ]);
    final righe = tabellaDaPagina(_testi(t).first);
    expect(righe.any((r) => r.contains('Affitto') && r.contains('1.250,00')), true);
    final x = ZipDecoder().decodeBytes(comeXlsx([('Pagina 1', righe)]));
    final foglio = String.fromCharCodes(x.findFile('xl/worksheets/foglio1.xml')!.content as List<int>);
    expect(foglio.contains('<v>1250.0</v>'), true);
    expect(numeroDaTesto('1.234,56'), 1234.56);
    expect(numeroDaTesto('€ 12,5'), 12.5);
    expect(numeroDaTesto('abc'), isNull);
  });

  test('OCR: lo strato di testo invisibile si cerca e si estrae', () {
    final d = PdfDocumento.nuovo();
    d.inserisciPaginaVuota(0, larghezza: 595, altezza: 842);
    final r = _riapri(d);
    expect(r.paginaSenzaTesto(_testi(r).first), true);
    r.aggiungiStratoOcr(0, const [ParolaOcr('Fattura', 72, 90, 140, 104), ParolaOcr('n.', 146, 90, 158, 104), ParolaOcr('42', 162, 90, 178, 104)]);
    final r2 = _riapri(r);
    expect(r2.haStratoOcr(0), true);
    final t = _testi(r2).first;
    expect(t.testo, 'Fattura n. 42');
    expect(t.glifi.every((g) => g.invisibile), true);
    // posizione: la prima parola sta dove è stata riconosciuta (y della vista → y del PDF)
    final q = t.glifi.first.riquadro;
    expect(q.x0, closeTo(72, 1.5));
    expect(842 - q.y0, closeTo(104, 4));
    r2.togliStratoOcr(0);
    expect(_testi(_riapri(r2)).first.testo, '');
  });

  test('ottimizzazione: le immagini grandi si ricampionano', () async {
    final d = PdfDocumento.nuovo();
    const w = 1200, h = 900;
    final rgba = Uint8List(w * h * 4);
    for (var i = 0; i < w * h; i++) {
      rgba[i * 4] = (i * 7) & 0xFF;
      rgba[i * 4 + 1] = (i ~/ w) & 0xFF;
      rgba[i * 4 + 2] = 90;
      rgba[i * 4 + 3] = 255;
    }
    final im = d.immagineRgba(w, h, rgba);
    Impaginatore(d).impagina([Paragrafo([Segmento('Foto')])]);
    final p = d.pagine()[0];
    final nome = p.aggiungiRisorsa('XObject', im.rif);
    p.aggiungiContenuto(Uint8List.fromList('q 200 0 0 150 100 400 cm /$nome Do Q'.codeUnits));
    final r = _riapri(d);
    final prima = r.salvaCompleto().length;
    final rap = await r.ottimizza(const OpzioniOttimizza(dpi: 150, qualita: 70));
    expect(rap.immaginiRidotte, 1);
    final dopo = r.salvaCompleto();
    expect(dopo.length, lessThan(prima ~/ 2));
    final r2 = PdfDocumento.apri(dopo);
    final el = r2.elementi(0);
    expect(el.isNotEmpty, true);
    expect(EstrattoreTesto(r2).estrai(r2.pagine()[0]).testo, 'Foto');
  });
}
