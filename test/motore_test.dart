import 'dart:convert';
import 'dart:typed_data';

import 'package:codex/motore.dart';
import 'package:codex/motore/cifratura.dart';
import 'package:codex/motore/filtri.dart';
import 'package:codex/motore/font/cmap.dart';
import 'package:codex/motore/lessico.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _b(String s) => Uint8List.fromList(latin1.encode(s));
String _esa(List<int> b) => b.map((c) => c.toRadixString(16).padLeft(2, '0')).join();
List<int> _daEsa(String s) => [for (var i = 0; i < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)];

PdfDocumento _conTesto(String contenuto, {String font = 'Helvetica'}) {
  final d = PdfDocumento.nuovo();
  final p = d.inserisciPaginaVuota(0);
  final f = d.aggiungi(PdfDizionario({
    'Type': const PdfNome('Font'),
    'Subtype': const PdfNome('Type1'),
    'BaseFont': PdfNome(font),
    'Encoding': const PdfNome('WinAnsiEncoding'),
  }));
  final nome = p.aggiungiRisorsa('Font', f, prefisso: 'F');
  d.pagine()[0].impostaContenuto(_b(contenuto.replaceAll('/F1', '/$nome')));
  return d;
}

void main() {
  group('lessico', () {
    test('oggetti di base', () {
      final an = Analizzatore(Lessico(_b('<< /A 1 /B [2 3.5 -.5 (a\\(b\\)) <4142>] /C 5 0 R /D#20x true /E null >>')));
      final d = an.oggetto() as PdfDizionario;
      expect(d['A'].intero, 1);
      final b = d['B'] as PdfArray;
      expect(b[1].reale, 3.5);
      expect(b[2].reale, -0.5);
      expect((b[3] as PdfStringa).latino, 'a(b)');
      expect((b[4] as PdfStringa).latino, 'AB');
      expect(d['C'], const PdfRif(5, 0));
      expect(d['D x'], const PdfBool(true));
      expect(d.contiene('E'), false);
    });

    test('stringhe con ottali e a capo', () {
      final an = Analizzatore(Lessico(_b('(\\101\\102C\\\nD\\n)')));
      expect((an.oggetto() as PdfStringa).latino, 'ABCD\n');
    });

    test('numeri malformati tollerati', () {
      final an = Analizzatore(Lessico(_b('[--5 1.2.3 +.5]')));
      final a = an.oggetto() as PdfArray;
      expect(a[0].intero, 5);
      expect(a[1].reale, closeTo(1.2, 1e-9));
      expect(a[2].reale, 0.5);
    });
  });

  group('filtri', () {
    test('LZW (esempio della specifica)', () {
      expect(latin1.decode(lzwDecodifica(Uint8List.fromList([0x80, 0x0B, 0x60, 0x50, 0x22, 0x0C, 0x0C, 0x85, 0x01]), 1)), '-----A---B');
    });
    test('Flate andata e ritorno', () {
      final d = Uint8List.fromList(List.generate(5000, (i) => i % 251));
      expect(inflate(deflate(d)), d);
    });
    test('ASCIIHex e RunLength', () {
      expect(latin1.decode(esaDecodifica(_b('41 42 4>'))), 'AB@');
      expect(rlDecodifica(Uint8List.fromList([2, 65, 66, 67, 254, 68, 128])), _b('ABCDDD'));
    });
    test('ASCII85', () {
      expect(latin1.decode(a85Decodifica(_b('87cURD]i,"Ebo80~>'))), 'Hello World!');
    });
  });

  group('cifratura', () {
    test('AES-128 FIPS-197', () {
      final a = Aes(_daEsa('000102030405060708090a0b0c0d0e0f'));
      final c = a.cifraBlocco(_daEsa('00112233445566778899aabbccddeeff'));
      expect(_esa(c), '69c4e0d86a7b0430d8cdb78070b4c55a');
      expect(_esa(a.decifraBlocco(c)), '00112233445566778899aabbccddeeff');
    });
    test('AES-256 FIPS-197', () {
      final a = Aes(_daEsa('000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f'));
      expect(_esa(a.cifraBlocco(_daEsa('00112233445566778899aabbccddeeff'))), '8ea2b7ca516745bfeafc49904b496089');
    });
    test('RC4', () {
      expect(_esa(rc4(latin1.encode('Key'), latin1.encode('Plaintext'))), 'bbf316e8d940af0ad3');
    });
    test('protezione AES-256 e riapertura', () {
      final d = _conTesto('BT /F1 20 Tf 72 700 Td (Segreto) Tj ET');
      final g = GestoreSicurezza.nuovoAes256(utente: 'pippo', proprietario: 'pluto', permessi: 0xFFFFFFFC);
      d.sicurezza = g;
      d.trailer['Encrypt'] = d.aggiungi(g.dizionario);
      final b = d.salvaCompleto();
      expect(() => PdfDocumento.apri(b), throwsA(isA<PasswordRichiesta>()));
      for (final pw in ['pippo', 'pluto']) {
        final r = PdfDocumento.apri(b, password: pw);
        expect(EstrattoreTesto(r).estrai(r.pagine()[0]).testo, 'Segreto');
      }
      final r = PdfDocumento.apri(b, password: 'pippo');
      final chiaro = PdfDocumento.apri(r.salvaCompleto(senzaCifratura: true));
      expect(chiaro.sicurezza, isNull);
      expect(EstrattoreTesto(chiaro).estrai(chiaro.pagine()[0]).testo, 'Segreto');
    });
  });

  group('documento', () {
    test('creazione, salvataggio compatto e testo', () {
      final d = _conTesto('BT /F1 24 Tf 72 700 Td (Ciao mondo) Tj 0 -30 Td [(Seconda) -300 (riga)] TJ ET');
      final b = d.salvaCompleto();
      final r = PdfDocumento.apri(b);
      expect(r.ricostruito, false);
      expect(r.pagine().length, 1);
      final t = EstrattoreTesto(r).estrai(r.pagine()[0]);
      expect(t.testo, 'Ciao mondo\nSeconda riga');
      final trovati = cercaNelTesto(t.testo, 'MONDO');
      expect(trovati, [(5, 10)]);
      expect(t.quadrilateri(5, 10).length, 1);
    });

    test('salvataggio con tabella xref classica', () {
      final d = _conTesto('BT /F1 12 Tf 10 10 Td (x) Tj ET');
      final b = d.salvaCompleto(compatto: false);
      expect(latin1.decode(b).contains('\nxref\n'), true);
      expect(PdfDocumento.apri(b).pagine().length, 1);
    });

    test('salvataggio incrementale', () {
      final b = _conTesto('BT /F1 12 Tf 10 10 Td (abc) Tj ET').salvaCompleto(compatto: false);
      final d = PdfDocumento.apri(b);
      d.pagine()[0].rotazione = 90;
      d.inserisciPaginaVuota(1);
      final b2 = d.salvaIncrementale();
      expect(b2.length > b.length, true);
      expect(Uint8List.sublistView(b2, 0, b.length), b);
      final r = PdfDocumento.apri(b2);
      expect(r.pagine().length, 2);
      expect(r.pagine()[0].rotazione, 90);
      expect(r.pagine()[0].larghezza, closeTo(841.89, 0.01));
    });

    test('ricostruzione di un file danneggiato', () {
      final b = _conTesto('BT /F1 12 Tf 10 10 Td (rotto) Tj ET').salvaCompleto(compatto: false);
      final s = latin1.decode(b);
      final rotto = _b(s.substring(0, s.indexOf('xref')));
      final r = PdfDocumento.apri(rotto);
      expect(r.ricostruito, true);
      expect(EstrattoreTesto(r).estrai(r.pagine()[0]).testo, 'rotto');
    });

    test('pagine: elimina e riordina', () {
      final d = PdfDocumento.nuovo();
      for (var i = 0; i < 4; i++) {
        d.inserisciPaginaVuota(i, larghezza: 100.0 + i);
      }
      d.riordinaPagine([3, 2, 1, 0]);
      d.eliminaPagine([1]);
      final r = PdfDocumento.apri(d.salvaCompleto());
      expect(r.pagine().map((p) => p.larghezza.round()).toList(), [103, 101, 100]);
    });
  });

  group('font', () {
    test('ToUnicode con intervalli', () {
      final c = CMap.leggi(_b('begincodespacerange <0000> <FFFF> endcodespacerange 2 beginbfrange <0010> <0012> <0041> <0020> <0021> [<0061> <00660069>] endbfrange 1 beginbfchar <0030> <00E8> endbfchar'));
      expect(c.codici(Uint8List.fromList([0, 0x11, 0, 0x30])).map((e) => e.$1).toList(), [0x11, 0x30]);
      expect(c.unicodeDi(0x12), 'C');
      expect(c.unicodeDi(0x21), 'fi');
      expect(c.unicodeDi(0x30), 'è');
    });
    test('nomi dei glifi', () {
      expect(unicodeDaNomeGlifo('egrave'), 'è');
      expect(unicodeDaNomeGlifo('uni20AC'), '€');
      expect(unicodeDaNomeGlifo('f_f_i'), 'ffi');
      expect(unicodeDaNomeGlifo('a.sc'), 'a');
    });
    test('accenti WinAnsi nel testo estratto', () {
      final d = _conTesto('BT /F1 12 Tf 10 10 Td (perch\\351 citt\\340) Tj ET');
      final r = PdfDocumento.apri(d.salvaCompleto());
      expect(EstrattoreTesto(r).estrai(r.pagine()[0]).testo, 'perché città');
      expect(cercaNelTesto('perché città', 'citta'), [(7, 12)]);
    });
  });
}
