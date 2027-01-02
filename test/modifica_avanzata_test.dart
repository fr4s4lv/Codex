import 'dart:io';
import 'dart:typed_data';

import 'package:codex/motore.dart';
import 'package:codex/motore/annotazioni.dart' show Colore;
import 'package:codex/motore/elementi.dart';
import 'package:codex/motore/font/truetype.dart';
import 'package:codex/motore/impaginatore.dart';
import 'package:codex/motore/modifica_testo.dart';
import 'package:codex/motore/oggetti_pagina.dart';
import 'package:codex/servizi/caratteri.dart' show nomePulito, alternativePer;
import 'package:flutter_test/flutter_test.dart';

PdfDocumento _riapri(PdfDocumento d) => PdfDocumento.apri(d.salvaCompleto());

PdfDocumento _doc(List<Blocco> b) {
  final d = PdfDocumento.nuovo();
  Impaginatore(d).impagina(b);
  return _riapri(d);
}

String _testo(PdfDocumento d, [int p = 0]) => EstrattoreTesto(d).estrai(d.pagine()[p]).testo;

void main() {
  test('trova e sostituisci in tutto il documento', () {
    final d = _doc([
      Paragrafo([Segmento('Il contratto di Mario Rossi scade a marzo.')]),
      InterruzionePagina(),
      Paragrafo([Segmento('MARIO ROSSI firma per accettazione; mario rossi è il titolare.')]),
    ]);
    final n = d.sostituisciTesto('mario rossi', 'Luca Bianchi', (p) => EstrattoreTesto(d).estrai(d.pagine()[p]));
    expect(n, 3);
    final r = _riapri(d);
    expect(_testo(r, 0).contains('Luca Bianchi'), true);
    expect(_testo(r, 1).contains('LUCA BIANCHI'), true);
    expect(_testo(r, 1).contains('Rossi'), false);
  });

  test('paragrafo: elenco puntato, rientri, spaziatura e scala', () {
    final d = PdfDocumento.nuovo();
    d.inserisciPaginaVuota(0, larghezza: 595, altezza: 842);
    final r = _riapri(d);
    r.scriviTesto(0, 'Prima voce\nSeconda voce', List.filled(23, const StileCarattere(dimensione: 12)), 72, 700, 1, 0, 300, 16, Allineamento.sinistra,
        paragrafo: const OpzioniParagrafo(elenco: '•', rientroSinistro: 10, spaziatura: 0.5, scala: 90, spazioDopo: 6));
    final r2 = _riapri(r);
    final t = _testo(r2);
    expect(t.contains('•'), true);
    expect(t.contains('Prima voce'), true);
    expect(t.contains('Seconda voce'), true);
    final contenuto = String.fromCharCodes(r2.pagine()[0].contenuto());
    expect(contenuto.contains(' Tc'), true);
    expect(contenuto.contains('90 Tz'), true);
  });

  test('forme, gruppi, copia e incolla', () {
    final d = PdfDocumento.nuovo();
    d.inserisciPaginaVuota(0, larghezza: 595, altezza: 842);
    d.inserisciPaginaVuota(1, larghezza: 595, altezza: 842);
    final r = _riapri(d);
    r.aggiungiForma(0, TipoForma.rettangolo, const [(100, 100), (200, 150)], tratto: Colore.nero, riempimento: const Colore(1, 0.9, 0.5));
    r.aggiungiForma(0, TipoForma.ellisse, const [(300, 300), (400, 380)], tratto: Colore.rosso);
    r.aggiungiForma(0, TipoForma.freccia, const [(100, 500), (250, 520)], spessore: 2);
    final r2 = _riapri(r);
    var el = r2.elementi(0).where((e) => e.tipo == TipoElemento.tracciato).toList();
    expect(el.length, greaterThanOrEqualTo(3));
    // gruppo dei primi due
    final due = el.where((e) => e.riquadro.y1 < 400).toList();
    r2.raggruppa(0, due);
    final r3 = _riapri(r2);
    final gruppi = r3.elementi(0).where((e) => e.tipo == TipoElemento.modulo).toList();
    expect(gruppi.length, 1);
    expect(r3.eGruppo(0, gruppi.first), true);
    expect(gruppi.first.riquadro.x0, lessThan(110));
    expect(gruppi.first.riquadro.x1, greaterThan(390));
    // copia nella seconda pagina, spostato
    final a = r3.copiaElementi(0, gruppi);
    r3.incolla(1, a, dx: 20, dy: -20);
    final r4 = _riapri(r3);
    final copiati = r4.elementi(1);
    expect(copiati.isNotEmpty, true);
    expect(copiati.first.riquadro.x0, closeTo(gruppi.first.riquadro.x0 + 20, 3));
    // separazione
    r4.separa(0, r4.elementi(0).firstWhere((e) => e.tipo == TipoElemento.modulo));
    final r5 = _riapri(r4);
    expect(r5.elementi(0).where((e) => e.tipo == TipoElemento.modulo), isEmpty);
    expect(r5.elementi(0).where((e) => e.tipo == TipoElemento.tracciato).length, greaterThanOrEqualTo(3));
    // incolla in un altro documento
    final altro = PdfDocumento.nuovo()..inserisciPaginaVuota(0, larghezza: 595, altezza: 842);
    final altro2 = _riapri(altro);
    altro2.incolla(0, a);
    expect(_riapri(altro2).elementi(0).isNotEmpty, true);
  });

  test('caratteri TrueType: nomi, peso, genere; nomi dei font dei PDF', () {
    final f = FontTrueType(File('assets/fonts/Inter.ttf').readAsBytesSync());
    expect(f.famiglia.contains('Inter'), true);
    expect(f.incorporabile, true);
    expect(f.genere, 'senzaGrazie');
    expect(f.haTutti('àèìòù€'), true);
    expect(nomePulito('ABCDEF+GaramondPremrPro-Smbd'), ('Garamond Premier Pro', 'Semibold'));
    expect(nomePulito('TimesNewRomanPS-BoldItalicMT').$1, 'Times New Roman');
    expect(nomePulito('Arial-BoldMT'), ('Arial', 'Bold'));
    expect(alternativePer('Garamond Premier Pro').contains('EB Garamond'), true);
  });

  test('testo di una scansione coperto dal colore della carta', () {
    final d = _doc([Paragrafo([Segmento('Testo da correggere')])]);
    final t = EstrattoreTesto(d).estrai(d.pagine()[0]);
    final b = blocchiTesto(t, 0).first;
    d.sostituisciBlocco(b, t, 'Testo corretto', b.stili, copri: const Colore(0.98, 0.97, 0.95));
    final r = _riapri(d);
    expect(_testo(r).contains('Testo corretto'), true);
    expect(String.fromCharCodes(r.pagine()[0].contenuto()).contains(' re f'), true);
    expect(Uint8List(0).isEmpty, true);
  });
}
