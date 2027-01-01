import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../motore.dart';
import '../motore/conversioni.dart';
import '../motore/copia.dart';
import '../motore/docx.dart';
import '../motore/impaginatore.dart';
import 'immagini_app.dart';

/// Formati di pagina (punti).
const formatiPagina = {
  'A4': (595.28, 841.89),
  'A3': (841.89, 1190.55),
  'A5': (419.53, 595.28),
  'Letter': (612.0, 792.0),
  'Legal': (612.0, 1008.0),
};

const estensioniConvertibili = ['pdf', 'txt', 'text', 'md', 'markdown', 'html', 'htm', 'xhtml', 'rtf', 'docx', 'csv', 'log', 'json', 'xml', ...estensioniImmagini];

/// Impostazioni per i PDF creati da immagini.
class OpzioniImmagini {
  /// null = pagina grande quanto l'immagine.
  final (double, double)? formato;
  final double margine;
  const OpzioniImmagini({this.formato = (595.28, 841.89), this.margine = 18});
}

String _testoDa(Uint8List b) {
  // UTF-8 con o senza BOM, UTF-16 con BOM, altrimenti Windows-1252/Latin-1
  if (b.length >= 2 && b[0] == 0xFF && b[1] == 0xFE) {
    return String.fromCharCodes([for (var i = 2; i + 1 < b.length; i += 2) b[i] | (b[i + 1] << 8)]);
  }
  if (b.length >= 2 && b[0] == 0xFE && b[1] == 0xFF) {
    return String.fromCharCodes([for (var i = 2; i + 1 < b.length; i += 2) (b[i] << 8) | b[i + 1]]);
  }
  try {
    final s = utf8.decode(b);
    return s.startsWith('\uFEFF') ? s.substring(1) : s;
  } catch (_) {
    return latin1.decode(b);
  }
}

/// Aggiunge in fondo a [doc] le pagine ottenute dal file (PDF, immagine, testo, Markdown, HTML, RTF, Word).
Future<void> aggiungiFile(PdfDocumento doc, String percorso, {OpzioniImmagini immagini = const OpzioniImmagini(), String password = ''}) async {
  final est = p.extension(percorso).toLowerCase().replaceFirst('.', '');
  final dati = await File(percorso).readAsBytes();
  await aggiungiDati(doc, dati, est, cartella: p.dirname(percorso), password: password, immagini: immagini);
}

Future<void> aggiungiDati(PdfDocumento doc, Uint8List dati, String est,
    {String? cartella, String password = '', OpzioniImmagini immagini = const OpzioniImmagini()}) async {
  Uint8List? leggi(String s) {
    if (cartella == null || s.startsWith('http')) return null;
    final f = File(p.isAbsolute(s) ? s : p.join(cartella, Uri.decodeFull(s)));
    return f.existsSync() ? f.readAsBytesSync() : null;
  }

  if (est == 'pdf') {
    final altro = PdfDocumento.apri(dati, password: password);
    doc.inserisciDa(altro, [for (var i = 0; i < altro.pagine().length; i++) i], doc.pagine().length);
    return;
  }
  if (estensioniImmagini.contains(est)) {
    final pi = await preparaImmagine(dati);
    if (pi == null) throw const FormatException('Immagine non leggibile');
    final im = pi.nel(doc);
    if (im == null) throw const FormatException('Immagine non leggibile');
    final f = immagini.formato;
    if (f == null) {
      paginaImmagine(doc, im, margine: immagini.margine);
    } else {
      final orizzontale = im.larghezza > im.altezza;
      final (a, b) = f;
      paginaImmagine(doc, im, larghezza: orizzontale ? b : a, altezza: orizzontale ? a : b, margine: immagini.margine);
    }
    return;
  }
  List<Blocco> blocchi;
  var imp = const ImpostazioniPagina();
  switch (est) {
    case 'md':
    case 'markdown':
      blocchi = blocchiDaMarkdown(_testoDa(dati), leggiImmagine: leggi);
      imp = const ImpostazioniPagina(famiglia: 'Helvetica', dimensione: 11);
    case 'html':
    case 'htm':
    case 'xhtml':
      blocchi = blocchiDaHtml(_testoDa(dati), leggiImmagine: leggi);
      imp = const ImpostazioniPagina(famiglia: 'Helvetica', dimensione: 11, margineSinistro: 54, margineDestro: 54);
    case 'rtf':
      blocchi = blocchiDaRtf(latin1.decode(dati));
    case 'docx':
      final w = leggiDocx(dati);
      if (w == null) throw const FormatException('Documento Word non leggibile');
      blocchi = w.blocchi;
      imp = w.impostazioni;
    case 'csv':
      final righe = const LineSplitter().convert(_testoDa(dati)).where((r) => r.trim().isNotEmpty).toList();
      final sep = righe.isNotEmpty && righe.first.split(';').length > righe.first.split(',').length ? ';' : ',';
      blocchi = [
        Tabella([
          for (var i = 0; i < righe.length; i++) [for (final c in righe[i].split(sep)) [Paragrafo([Segmento(c.trim().replaceAll('"', ''), grassetto: i == 0)])]]
        ], intestazione: true)
      ];
      imp = const ImpostazioniPagina(famiglia: 'Helvetica', dimensione: 9, larghezza: 841.89, altezza: 595.28, margineSinistro: 36, margineDestro: 36, margineSu: 36, margineGiu: 36);
    case 'json':
    case 'xml':
    case 'log':
      blocchi = blocchiDaTesto(_testoDa(dati), monospaziato: true);
      imp = const ImpostazioniPagina(famiglia: 'Courier', dimensione: 9, margineSinistro: 42, margineDestro: 42);
    default:
      blocchi = blocchiDaTesto(_testoDa(dati));
  }
  if (blocchi.isEmpty) blocchi = [Paragrafo([const Segmento('')])];
  Impaginatore(doc, imp).impagina(blocchi);
}

/// Pagine vuote.
void aggiungiPagineVuote(PdfDocumento doc, int numero, double larghezza, double altezza) {
  for (var i = 0; i < numero; i++) {
    doc.inserisciPaginaVuota(doc.pagine().length, larghezza: larghezza, altezza: altezza);
  }
}

/// Proprietà iniziali di un documento creato da Codex.
void proprietaNuovo(PdfDocumento doc, String titolo) {
  doc.impostaProprieta({
    'Title': titolo,
    'Creator': 'Codex',
    'Producer': 'Codex',
    'CreationDate': dataPdf(DateTime.now()),
  });
}
