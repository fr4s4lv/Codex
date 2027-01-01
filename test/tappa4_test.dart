import 'dart:typed_data';

import 'package:codex/motore.dart';
import 'package:codex/motore/annotazioni.dart';
import 'package:codex/motore/firma/asn1.dart';
import 'package:codex/motore/firma/cifrari.dart';
import 'package:codex/motore/firma/firma_pdf.dart';
import 'package:codex/motore/firma/pkcs12.dart';
import 'package:codex/motore/impaginatore.dart';
import 'package:codex/motore/moduli.dart';
import 'package:codex/motore/moduli_creazione.dart';
import 'package:codex/motore/redazione.dart';
import 'package:flutter_test/flutter_test.dart';

PdfDocumento _riapri(PdfDocumento d) => PdfDocumento.apri(d.salvaCompleto());
String _esa(List<int> b) => b.map((c) => c.toRadixString(16).padLeft(2, '0')).join();
List<int> _daEsa(String s) => [for (var i = 0; i < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)];

PdfDocumento _doc(String testo) {
  final d = PdfDocumento.nuovo();
  Impaginatore(d).impagina([Paragrafo([Segmento(testo)])]);
  return _riapri(d);
}

void main() {
  test('DES e RC2 (vettori di prova)', () {
    expect(_esa(Des(_daEsa('133457799BBCDFF1')).blocco(_daEsa('0123456789ABCDEF'))), '85e813540f0ab405');
    expect(_esa(Des(_daEsa('133457799BBCDFF1')).blocco(_daEsa('85e813540f0ab405'), decifra: true)), '0123456789abcdef');
    // RFC 2268: chiave 88bca90e90875a, 64 bit effettivi → 6ccf4308974c267f
    expect(_esa(Rc2(_daEsa('88bca90e90875a'), 64).decifra(_daEsa('6ccf4308974c267f'))), '0000000000000000');
  });

  test('ASN.1: OID e interi', () {
    final o = asn1(oid('1.2.840.113549.1.7.2'));
    expect(o.oid, '1.2.840.113549.1.7.2');
    expect(asn1(intero(BigInt.from(65537))).positivo, BigInt.from(65537));
  });

  test('moduli: creazione, calcolo, appiattimento', () {
    final d = _doc('Modulo di prova');
    d.aggiungiCampo(0, NuovoCampo.numero, const Rettangolo(100, 600, 200, 620), nome: 'a');
    d.aggiungiCampo(0, NuovoCampo.numero, const Rettangolo(100, 570, 200, 590), nome: 'b');
    d.aggiungiCampo(0, NuovoCampo.testo, const Rettangolo(100, 540, 200, 560), nome: 'totale');
    d.aggiungiCampo(0, NuovoCampo.casella, const Rettangolo(100, 500, 112, 512), nome: 'ok');
    d.aggiungiCampo(0, NuovoCampo.radio, const Rettangolo(100, 470, 112, 482), gruppo: 'scelta', valore: 'A');
    d.aggiungiCampo(0, NuovoCampo.radio, const Rettangolo(130, 470, 142, 482), gruppo: 'scelta', valore: 'B');
    final r = _riapri(d);
    final c = r.campi();
    expect(c.map((x) => x.nome).toList(), ['a', 'b', 'totale', 'ok', 'scelta']);
    expect(c.last.widget.length, 2);
    r.impostaProprietaCampo(c[2], calcolo: const CalcoloCampo('SUM', ['a', 'b']));
    final r2 = _riapri(r);
    final c2 = r2.campi();
    r2.impostaTesto(c2[0], '3');
    r2.impostaTesto(c2[1], '4,5');
    r2.ricalcola();
    expect(r2.campi()[2].valore, '7,50');
    r2.appiattisciModulo();
    final r3 = _riapri(r2);
    expect(r3.campi(), isEmpty);
    expect(EstrattoreTesto(r3).estrai(r3.pagine()[0]).testo.contains('7,5'), true);
  });

  test('redazione: il testo sparisce dal file', () {
    final d = _doc('Il codice fiscale è RSSMRA80A01H501U e resta segreto.');
    final t = [EstrattoreTesto(d).estrai(d.pagine()[0])];
    expect(d.segnaRicerca(t, modelliRedazione['Codice fiscale']!, espressione: true, maiuscole: true), 1);
    final r = _riapri(d);
    expect(r.applicaRedazioni(() => const []), 1);
    final r2 = _riapri(r);
    final testo = EstrattoreTesto(r2).estrai(r2.pagine()[0]).testo;
    expect(testo.contains('RSSMRA'), false);
    expect(testo.contains('resta segreto'), true);
    expect(r2.annotazioni(0).where((a) => a.tipo == 'Redact'), isEmpty);
  });

  test('pulizia dei dati nascosti', () {
    final d = _doc('x');
    d.impostaProprieta({'Author': 'Qualcuno'});
    final fatto = d.pulisci(const OpzioniPulizia());
    expect(fatto.contains('Metadati del documento'), true);
    expect(_riapri(d).proprieta(), isEmpty);
  });

  test('firma digitale: ID creato da Codex, firma e verifica', () {
    final id = creaIdDigitale(nome: 'Mario Rossi', email: 'mario@example.com');
    expect(id.certificato.nomeSoggetto, 'Mario Rossi');
    expect(id.certificato.autofirmato, true);
    final salvato = esportaId(id, 'segreta');
    expect(importaId(salvato, 'segreta').chiave.n, id.chiave.n);
    expect(() => importaId(salvato, 'sbagliata'), throwsA(isA<PasswordP12Errata>()));
    final d = _doc('Contratto da firmare');
    final firmato = d.firma(id, const AspettoFirma(pagina: 0, riquadro: Rettangolo(300, 100, 500, 160), motivo: 'Approvo'));
    final r = PdfDocumento.apri(firmato);
    final esiti = r.verificaFirme();
    expect(esiti.length, 1);
    expect(esiti.first.problema, isNull);
    expect(esiti.first.valida, true);
    expect(esiti.first.copreTutto, true);
    // modifica dopo la firma: la firma resta valida per la sua revisione, ma non copre più tutto
    r.pagine()[0].rotazione = 90;
    final r2 = PdfDocumento.apri(r.salvaIncrementale());
    final e2 = r2.verificaFirme().first;
    expect(e2.valida, true);
    expect(e2.copreTutto, false);
    // byte alterati dentro l'intervallo firmato: firma non valida
    final alterato = Uint8List.fromList(firmato);
    final i = cercaUltimo(alterato, 'Approvo');
    expect(i, greaterThan(0));
    alterato[i + 6] = 0x61; // «Approva»
    expect(PdfDocumento.apri(alterato).verificaFirme().first.valida, false);
    expect(Colore.nero.r, 0);
  }, timeout: const Timeout(Duration(minutes: 5)));
}
