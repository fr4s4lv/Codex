import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:codex/motore.dart';
import 'package:codex/motore/annotazioni.dart';
import 'package:codex/motore/conversioni.dart';
import 'package:codex/motore/copia.dart';
import 'package:codex/motore/docx.dart';
import 'package:codex/motore/immagini.dart';
import 'package:codex/motore/impaginatore.dart';
import 'package:codex/motore/moduli.dart';
import 'package:flutter_test/flutter_test.dart';

PdfDocumento _riapri(PdfDocumento d) => PdfDocumento.apri(d.salvaCompleto());
String _testo(PdfDocumento d, int p) => EstrattoreTesto(d).estrai(d.pagine()[p]).testo;

PdfDocumento _documento(List<String> pagine) {
  final d = PdfDocumento.nuovo();
  Impaginatore(d).impagina([
    for (var i = 0; i < pagine.length; i++) ...[if (i > 0) InterruzionePagina(), Paragrafo([Segmento(pagine[i])])]
  ]);
  return _riapri(d);
}

void main() {
  test('impaginatore: titoli, elenchi, tabella, a capo automatico', () {
    final d = PdfDocumento.nuovo();
    final lungo = List.filled(120, 'parola').join(' ');
    Impaginatore(d, const ImpostazioniPagina(numeriPagina: true)).impagina([
      Paragrafo([const Segmento('Titolo del documento')], titolo: 1),
      Paragrafo([const Segmento('Testo '), const Segmento('grassetto', grassetto: true), const Segmento(' e città.')]),
      Paragrafo([const Segmento('primo')], segno: '•'),
      Tabella([
        [[Paragrafo([const Segmento('A')])], [Paragrafo([const Segmento('B')])]],
        [[Paragrafo([const Segmento('1')])], [Paragrafo([const Segmento('2')])]],
      ], intestazione: true),
      Paragrafo([Segmento(lungo)], allineamento: Allineamento.giustificato),
    ]);
    final r = _riapri(d);
    final t = _testo(r, 0);
    expect(t.contains('Titolo del documento'), true);
    expect(t.contains('Testo grassetto e città.'), true);
    expect(t.contains('• primo') || t.contains('•primo'), true);
    expect(t.split('\n').length > 5, true);
  });

  test('pagine: estrai, inserisci da altro documento, duplica', () {
    final a = _documento(['uno', 'due', 'tre']);
    final b = _documento(['alfa', 'beta']);
    a.inserisciDa(b, [1, 0], 1);
    final r = _riapri(a);
    expect([for (var i = 0; i < 5; i++) _testo(r, i)], ['uno', 'beta', 'alfa', 'due', 'tre']);
    final e = _riapri(r.estraiPagine([4, 0]));
    expect([_testo(e, 0), _testo(e, 1)], ['tre', 'uno']);
    r.duplicaPagine([0]);
    final r2 = _riapri(r);
    expect(r2.pagine().length, 6);
    expect(_testo(r2, 1), 'uno');
    expect(gruppiDaIntervalli('1-2, 4, 5-', 6), [[0, 1], [3], [4, 5]]);
  });

  test('annotazioni: creazione, lettura, spostamento, eliminazione', () {
    final d = _documento(['testo da commentare']);
    d.aggiungiMarcatura(0, 'Highlight', [quadDaPunti(60, 700, 200, 700, 200, 714, 60, 714)], const Stile(colore: Colore.giallo, opacita: 0.5), autore: 'Io', testo: 'nota');
    d.aggiungiNota(0, 300, 600, 'Ciao');
    d.aggiungiTesto(0, const Rettangolo(100, 400, 300, 450), 'Casella di testo lunga che va a capo', dimensione: 12);
    d.aggiungiForma(0, 'Circle', const Rettangolo(50, 50, 150, 120), const Stile());
    d.aggiungiLinea(0, 10, 10, 100, 100, const Stile(), fine: Estremita.frecciaPiena);
    d.aggiungiInchiostro(0, [[(10.0, 10.0), (20.0, 25.0), (30.0, 20.0), (40.0, 40.0)]], const Stile());
    d.aggiungiTimbro(0, const Rettangolo(300, 700, 450, 750), 'Approvato', sottotitolo: 'Io, oggi');
    final r = _riapri(d);
    final a = r.annotazioni(0);
    expect(a.map((x) => x.tipo).toList(), ['Highlight', 'Text', 'FreeText', 'Circle', 'Line', 'Ink', 'Stamp']);
    expect(a[0].autore, 'Io');
    expect(a[1].contenuto, 'Ciao');
    r.rispondi(a[1], 'Risposta');
    r.spostaAnnotazione(a[3], 10, 5);
    final r2 = _riapri(r);
    final a2 = r2.annotazioni(0);
    expect(a2.length, 8);
    expect(a2[3].rettangolo.x0, closeTo(60, 0.01));
    r2.eliminaAnnotazione(a2[1]);
    final r3 = _riapri(r2);
    expect(r3.annotazioni(0).length, 6); // la nota e la sua risposta
  });

  test('moduli: compilazione di testo e caselle', () {
    final d = _documento(['modulo']);
    final p = d.pagine()[0];
    final campoTesto = d.aggiungi(PdfDizionario({
      'Type': const PdfNome('Annot'), 'Subtype': const PdfNome('Widget'), 'FT': const PdfNome('Tx'),
      'T': PdfStringa.testo('nome'), 'Rect': PdfArray.numeri([100, 600, 300, 620]), 'P': p.rif, 'DA': PdfStringa.ascii('/Helv 0 Tf 0 g'),
    }));
    final casella = d.aggiungi(PdfDizionario({
      'Type': const PdfNome('Annot'), 'Subtype': const PdfNome('Widget'), 'FT': const PdfNome('Btn'),
      'T': PdfStringa.testo('accetto'), 'Rect': PdfArray.numeri([100, 560, 115, 575]), 'P': p.rif,
    }));
    p.modifica((x) => x['Annots'] = PdfArray([campoTesto, casella]));
    final cat = d.radice!.copia();
    cat['AcroForm'] = PdfDizionario({'Fields': PdfArray([campoTesto, casella]), 'DA': PdfStringa.ascii('/Helv 0 Tf 0 g')});
    d.imposta(d.trailer['Root'] as PdfRif, cat);
    final r = _riapri(d);
    final c = r.campi();
    expect(c.map((x) => x.nome).toList(), ['nome', 'accetto']);
    r.impostaTesto(c[0], 'Mario Rossi');
    r.impostaCasella(c[1], 'Yes');
    final r2 = _riapri(r);
    final c2 = r2.campi();
    expect(c2[0].valore, 'Mario Rossi');
    expect(c2[1].selezionata, true);
  });

  test('immagini: JPEG e RGBA', () {
    final d = PdfDocumento.nuovo();
    final rgba = Uint8List.fromList(List.generate(4 * 4 * 4, (i) => i % 4 == 3 ? 128 : 200));
    final im = d.immagineRgba(4, 4, rgba);
    paginaImmagine(d, im, larghezza: 200, altezza: 200);
    final r = _riapri(d);
    expect(r.pagine().length, 1);
    // JPEG minimo (solo intestazione SOF)
    final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xC0, 0, 17, 8, 0, 10, 0, 20, 3, 1, 0x22, 0, 2, 0x11, 1, 3, 0x11, 1, 0xFF, 0xD9]);
    final j = d.immagineJpeg(jpeg)!;
    expect((j.larghezza, j.altezza), (20, 10));
  });

  test('conversioni: Markdown, HTML, RTF, Word', () {
    final md = blocchiDaMarkdown('# Titolo\n\nUn **grassetto** e [link](https://x.it).\n\n- uno\n- due\n\n| a | b |\n|---|---|\n| 1 | 2 |');
    expect(md.whereType<Paragrafo>().first.titolo, 1);
    expect(md.whereType<Tabella>().length, 1);
    final html = blocchiDaHtml('<html><head><style>p{}</style></head><body><h2>Capitolo</h2><p>Perch&eacute; <b>no</b>?</p><ul><li>a</li></ul></body></html>');
    final ps = html.whereType<Paragrafo>().toList();
    expect(ps[0].titolo, 2);
    expect(ps[1].testo, 'Perché no?');
    expect(ps[2].segno, '•');
    final rtf = blocchiDaRtf(r"{\rtf1\ansi{\fonttbl{\f0 Times;}}{\colortbl;\red255\green0\blue0;}\f0 Ciao {\b mondo}\par\qc citt\'e0\par}");
    final pr = rtf.whereType<Paragrafo>().toList();
    expect(pr[0].testo, 'Ciao mondo');
    expect(pr[0].segmenti.last.grassetto, true);
    expect(pr[1].testo, 'città');
    expect(pr[1].allineamento, Allineamento.centro);
    final zip = Archive()
      ..addFile(ArchiveFile.string('word/document.xml',
          '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>'
          '<w:p><w:pPr><w:jc w:val="center"/></w:pPr><w:r><w:rPr><w:b/></w:rPr><w:t>Ciao</w:t></w:r><w:r><w:t xml:space="preserve"> Word</w:t></w:r></w:p>'
          '<w:sectPr><w:pgSz w:w="11906" w:h="16838"/></w:sectPr></w:body></w:document>'));
    final w = leggiDocx(Uint8List.fromList(ZipEncoder().encode(zip)!))!;
    final pw = w.blocchi.whereType<Paragrafo>().first;
    expect(pw.testo, 'Ciao Word');
    expect(pw.allineamento, Allineamento.centro);
    expect(w.impostazioni.larghezza, closeTo(595.3, 0.1));
    final d = PdfDocumento.nuovo();
    Impaginatore(d, w.impostazioni).impagina(w.blocchi);
    expect(_testo(_riapri(d), 0), 'Ciao Word');
    expect(utf8.encode('x').length, 1);
  });
}
