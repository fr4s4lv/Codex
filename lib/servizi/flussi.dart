import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../motore.dart';
import '../motore/copia.dart';
import '../motore/decorazioni.dart';
import '../motore/esporta.dart';
import '../motore/moduli_creazione.dart';
import '../motore/ottimizza.dart';
import '../motore/redazione.dart';
import '../strumenti/redigi.dart';
import '../widget/strumenti_documento.dart' show eseguiOcr, pagineDaRiconoscere;
import 'immagini_app.dart';
import 'sessione.dart';
import 'sincronizzazione.dart';

/// Un passo di un'azione guidata.
class Passo {
  final String tipo;
  final Map<String, dynamic> parametri;
  Passo(this.tipo, [Map<String, dynamic>? parametri]) : parametri = parametri ?? {};

  Map<String, dynamic> get json => {'tipo': tipo, 'parametri': parametri};
  static Passo da(Map<String, dynamic> j) => Passo(j['tipo'] as String, Map<String, dynamic>.from((j['parametri'] as Map?) ?? const {}));
  Passo copia() => Passo(tipo, jsonDecode(jsonEncode(parametri)) as Map<String, dynamic>);

  String get descrizione {
    final q = parametri;
    switch (tipo) {
      case 'ocr':
        return q['tutte'] == true ? 'Riconosci il testo di tutte le pagine' : 'Riconosci il testo delle pagine scansionate';
      case 'riduci':
        return 'Riduci le dimensioni (${q['dpi'] ?? 150} ppi, qualità ${q['qualita'] ?? 75})';
      case 'pulisci':
        return 'Togli i dati nascosti';
      case 'appiattisci':
        return 'Appiattisci moduli e commenti';
      case 'filigrana':
        return 'Filigrana «${q['testo'] ?? 'RISERVATO'}»';
      case 'numeri':
        return 'Numeri di pagina «${q['formato'] ?? 'Pagina <<n>> di <<N>>'}»';
      case 'bates':
        return 'Numerazione Bates ${q['prefisso'] ?? ''}${'0' * ((q['cifre'] as int? ?? 6) - 1)}${q['inizio'] ?? 1}';
      case 'ruota':
        return 'Ruota le pagine di ${q['gradi'] ?? 90}°';
      case 'redigi':
        final m = (q['modelli'] as List? ?? const []).join(', ');
        final t = (q['testi'] as List? ?? const []).join(', ');
        return 'Redigi ${[if (m.isNotEmpty) m, if (t.isNotEmpty) '«$t»'].join(' e ')}';
      case 'proteggi':
        return 'Proteggi con password';
      case 'proprieta':
        return 'Autore «${q['autore'] ?? ''}»';
      case 'esporta':
        return 'Esporta in ${switch (q['formato']) { 'excel' => 'Excel', 'testo' => 'testo', 'html' => 'HTML', 'markdown' => 'Markdown', 'rtf' => 'RTF', _ => 'Word' }}';
    }
    return tipo;
  }
}

const tipiPasso = {
  'ocr': 'Riconosci il testo (OCR)',
  'redigi': 'Redigi dati personali',
  'pulisci': 'Togli i dati nascosti',
  'appiattisci': 'Appiattisci moduli e commenti',
  'filigrana': 'Aggiungi una filigrana',
  'numeri': 'Numeri di pagina',
  'bates': 'Numerazione Bates',
  'ruota': 'Ruota le pagine',
  'proprieta': 'Imposta l\'autore',
  'riduci': 'Riduci le dimensioni',
  'proteggi': 'Proteggi con password',
  'esporta': 'Esporta in un altro formato',
};

Passo passoPredefinito(String tipo) => switch (tipo) {
      'ocr' => Passo(tipo, {'tutte': false, 'lingue': ['it-IT', 'en-US']}),
      'riduci' => Passo(tipo, {'dpi': 150, 'qualita': 75}),
      'appiattisci' => Passo(tipo, {'moduli': true, 'commenti': true}),
      'filigrana' => Passo(tipo, {'testo': 'RISERVATO', 'opacita': 0.2}),
      'numeri' => Passo(tipo, {'formato': 'Pagina <<n>> di <<N>>', 'posizione': 'sottoCentro'}),
      'bates' => Passo(tipo, {'prefisso': 'DOC', 'inizio': 1, 'cifre': 6}),
      'ruota' => Passo(tipo, {'gradi': 90}),
      'redigi' => Passo(tipo, {'modelli': ['Codice fiscale', 'IBAN'], 'testi': <String>[]}),
      'proteggi' => Passo(tipo, {'password': ''}),
      'proprieta' => Passo(tipo, {'autore': ''}),
      'esporta' => Passo(tipo, {'formato': 'word'}),
      _ => Passo(tipo),
    };

class Flusso {
  String nome;
  final List<Passo> passi;
  final bool predefinito;
  Flusso(this.nome, this.passi, {this.predefinito = false});

  Map<String, dynamic> get json => {'nome': nome, 'passi': [for (final x in passi) x.json]};
  static Flusso da(Map<String, dynamic> j) => Flusso(j['nome'] as String, [for (final x in (j['passi'] as List? ?? const [])) Passo.da(Map<String, dynamic>.from(x as Map))]);
  Flusso copia({String? nome}) => Flusso(nome ?? this.nome, [for (final x in passi) x.copia()]);

  /// Il risultato è un PDF (e non solo file esportati in altri formati).
  bool get producePdf => passi.any((x) => x.tipo != 'esporta') || passi.isEmpty;
}

final flussiPredefiniti = [
  Flusso('Rendi ricercabile', [passoPredefinito('ocr')], predefinito: true),
  Flusso('Prepara per l\'invio', [passoPredefinito('pulisci'), passoPredefinito('riduci')], predefinito: true),
  Flusso('Archivia', [passoPredefinito('ocr'), Passo('appiattisci', {'moduli': true, 'commenti': true}), Passo('pulisci'), Passo('riduci', {'dpi': 200, 'qualita': 80})], predefinito: true),
  Flusso('Numera le pagine', [passoPredefinito('numeri')], predefinito: true),
  Flusso('Riservato', [passoPredefinito('filigrana'), passoPredefinito('proteggi')], predefinito: true),
  Flusso('Esporta in Word', [passoPredefinito('ocr'), passoPredefinito('esporta')], predefinito: true),
];

class Flussi {
  Flussi._();
  static final istanza = Flussi._();

  List<Flusso> personali = [];
  bool _caricato = false;

  Future<File> _file() async => File(p.join((await getApplicationSupportDirectory()).path, 'azioni_guidate.json'));

  Future<List<Flusso>> tutti() async {
    if (!_caricato) {
      _caricato = true;
      try {
        final j = jsonDecode(await (await _file()).readAsString()) as List;
        personali = [for (final x in j) Flusso.da(Map<String, dynamic>.from(x as Map))];
      } catch (_) {}
    }
    return [...personali, ...flussiPredefiniti];
  }

  Future<void> salva() async {
    try {
      await (await _file()).writeAsString(jsonEncode([for (final f in personali) f.json]));
    } catch (_) {}
    Sincronizzazione.istanza.cambiato();
  }
}

/// File prodotto da un passo di esportazione.
class FileProdotto {
  final String nome, estensione, mime;
  final Uint8List dati;
  FileProdotto(this.nome, this.estensione, this.mime, this.dati);
}

class EsitoPassi {
  final List<String> messaggi = [];
  final List<FileProdotto> file = [];

  /// Il documento va riscritto per intero (redazione, pulizia, riduzione, protezione).
  bool perIntero = false;
  String? password;
}

/// Applica i passi al documento aperto. [passwordProteggi] serve se il passo "proteggi" non ha password propria.
Future<EsitoPassi> applicaPassi(DocumentoAperto doc, List<Passo> passi, {String? passwordProteggi, bool Function()? annullato, void Function(String)? stato}) async {
  final e = EsitoPassi();
  final base = p.basenameWithoutExtension(doc.nomeFile);
  for (final x in passi) {
    if (annullato?.call() ?? false) break;
    stato?.call(x.descrizione);
    final q = x.parametri;
    switch (x.tipo) {
      case 'ocr':
        final pagine = q['tutte'] == true ? [for (var i = 0; i < doc.pagine.length; i++) i] : pagineDaRiconoscere(doc);
        if (pagine.isEmpty) {
          e.messaggi.add('Nessuna pagina da riconoscere');
          break;
        }
        final (np, parole) = await eseguiOcr(doc, pagine, [for (final l in (q['lingue'] as List? ?? const ['it-IT', 'en-US'])) l as String], annullato: annullato);
        e.messaggi.add('Testo riconosciuto in $np pagine ($parole parole)');
      case 'riduci':
        final prima = doc.pdf.fotografa();
        final rap = await doc.pdf.ottimizza(OpzioniOttimizza(dpi: (q['dpi'] as num? ?? 150).round(), qualita: (q['qualita'] as num? ?? 75).round()), decodificaJpeg: (d) => rgbaDa(d, latoMassimo: 1 << 20));
        final dopo = doc.pdf.fotografa();
        doc.pdf.ripristina(prima);
        await doc.modifica('Riduci le dimensioni', () => doc.pdf.ripristina(dopo), testoCambiato: false);
        e.perIntero = true;
        e.messaggi.add('Immagini ricompresse: ${rap.immaginiRidotte}');
      case 'pulisci':
        final fatto = await doc.modifica('Togli i dati nascosti', () => doc.pdf.pulisci(const OpzioniPulizia()));
        e.perIntero = true;
        if (fatto.isNotEmpty) e.messaggi.add('Tolti: ${fatto.join(', ').toLowerCase()}');
      case 'appiattisci':
        await doc.modifica('Appiattisci', () => doc.pdf.appiattisciModulo(moduli: q['moduli'] != false, commenti: q['commenti'] != false));
      case 'filigrana':
        final t = (q['testo'] as String? ?? '').trim();
        if (t.isNotEmpty) {
          await doc.modifica('Filigrana', () => doc.pdf.aggiungiFiligrana(Filigrana(testo: t, opacita: (q['opacita'] as num? ?? 0.2).toDouble())));
        }
      case 'numeri':
        final f = q['formato'] as String? ?? 'Pagina <<n>> di <<N>>';
        final pos = q['posizione'] as String? ?? 'sottoCentro';
        await doc.modifica(
            'Numeri di pagina',
            () => doc.pdf.aggiungiIntestazioni(
                  Intestazione(
                    sottoSinistra: pos == 'sottoSinistra' ? f : '',
                    sottoCentro: pos == 'sottoCentro' ? f : '',
                    sottoDestra: pos == 'sottoDestra' ? f : '',
                    sopraDestra: pos == 'sopraDestra' ? f : '',
                  ),
                  nomeFile: doc.nomeFile,
                  tipo: 'Numeri',
                ));
      case 'bates':
        await doc.modifica('Bates', () => doc.pdf.aggiungiBates(prefisso: q['prefisso'] as String? ?? '', inizio: (q['inizio'] as num? ?? 1).round(), cifre: (q['cifre'] as num? ?? 6).round()));
      case 'ruota':
        await doc.modifica('Ruota', () => doc.pdf.ruotaPagine([for (var i = 0; i < doc.pagine.length; i++) i], (q['gradi'] as num? ?? 90).round()));
      case 'proprieta':
        final a = (q['autore'] as String? ?? '').trim();
        if (a.isNotEmpty) await doc.modifica('Autore', () => doc.pdf.impostaProprieta({'Author': a}));
      case 'redigi':
        final testi = [for (var i = 0; i < doc.pagine.length; i++) doc.testo(i)];
        final n = await doc.modifica('Segna per la redazione', () {
          var n = 0;
          for (final m in (q['modelli'] as List? ?? const [])) {
            final re = modelliRedazione[m];
            if (re != null) n += doc.pdf.segnaRicerca(testi, re, espressione: true, maiuscole: true);
          }
          for (final t in (q['testi'] as List? ?? const [])) {
            if ((t as String).trim().isNotEmpty) n += doc.pdf.segnaRicerca(testi, t.trim());
          }
          return n;
        }, testoCambiato: false);
        if (n > 0) {
          await applicaRedazioniApp(doc, (d) => rgbaDa(d, latoMassimo: 1 << 20));
          e.perIntero = true;
        }
        e.messaggi.add(n == 0 ? 'Nessun dato da redigere' : 'Redatte $n occorrenze');
      case 'proteggi':
        final pw = ((q['password'] as String?) ?? '').isNotEmpty ? q['password'] as String : (passwordProteggi ?? '');
        if (pw.isEmpty) {
          e.messaggi.add('Protezione saltata: manca la password');
          break;
        }
        e.password = pw;
        e.perIntero = true;
      case 'esporta':
        final f = q['formato'] as String? ?? 'word';
        final testi = [for (var i = 0; i < doc.pagine.length; i++) doc.testo(i)];
        if (f == 'excel') {
          e.file.add(FileProdotto('$base.xlsx', 'xlsx', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
              comeXlsx([for (var i = 0; i < testi.length; i++) ('Pagina ${i + 1}', tabellaDaPagina(testi[i]))])));
        } else {
          final s = strutturaDocumento(doc.pdf, testi, immagini: f != 'testo');
          e.file.add(switch (f) {
            'testo' => FileProdotto('$base.txt', 'txt', 'text/plain', Uint8List.fromList(utf8.encode(comeTesto(s)))),
            'html' => FileProdotto('$base.html', 'html', 'text/html', Uint8List.fromList(utf8.encode(comeHtml(s)))),
            'markdown' => FileProdotto('$base.md', 'md', 'text/markdown', Uint8List.fromList(utf8.encode(comeMarkdown(s)))),
            'rtf' => FileProdotto('$base.rtf', 'rtf', 'application/rtf', Uint8List.fromList(comeRtf(s).codeUnits)),
            _ => FileProdotto('$base.docx', 'docx', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document', comeDocx(s)),
          });
        }
    }
  }
  return e;
}

/// Byte finali del documento dopo i passi (con la protezione, se richiesta).
Uint8List byteFinali(DocumentoAperto doc, EsitoPassi e) {
  if (e.password != null) {
    final chiaro = PdfDocumento.apri(doc.pdf.salvaCompleto(senzaCifratura: true));
    final g = GestoreSicurezza.nuovoAes256(utente: e.password!, proprietario: e.password!, permessi: -4);
    chiaro.sicurezza = g;
    chiaro.trailer['Encrypt'] = chiaro.aggiungi(g.dizionario);
    return chiaro.salvaCompleto();
  }
  return doc.pdf.salvaCompleto();
}
