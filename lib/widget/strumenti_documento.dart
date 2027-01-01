import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:pdf_nativo/pdf_nativo.dart';
import 'package:share_plus/share_plus.dart';

import '../motore.dart';
import '../motore/esporta.dart';
import '../motore/jpeg.dart';
import '../motore/ocr.dart';
import '../motore/opuscolo.dart';
import '../motore/ottimizza.dart';
import '../servizi/biblioteca.dart';
import '../servizi/font_app.dart';
import '../servizi/immagini_app.dart';
import '../servizi/sessione.dart';
import 'dialoghi.dart';

/// Salva un file non PDF: sul computer con la finestra del sistema, su telefono e tablet con la condivisione
/// (da cui si può scegliere «Salva in File» o un'altra app).
Future<bool> salvaOCondividi(BuildContext context, String nome, String estensione, Uint8List dati, {String mime = 'application/octet-stream'}) async {
  if (Platform.isIOS || Platform.isAndroid) {
    final dir = Directory.systemTemp.createTempSync('codex');
    final f = File(p.join(dir.path, nome));
    await f.writeAsBytes(dati);
    if (!context.mounted) return false;
    final box = context.findRenderObject() as RenderBox?;
    final r = await SharePlus.instance.share(ShareParams(
      files: [XFile(f.path, mimeType: mime)],
      sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
    ));
    return r.status == ShareResultStatus.success;
  }
  final dest = await FilePicker.platform.saveFile(dialogTitle: 'Esporta', fileName: nome, type: FileType.custom, allowedExtensions: [estensione]);
  if (dest == null) return false;
  await File(dest.toLowerCase().endsWith('.$estensione') ? dest : '$dest.$estensione').writeAsBytes(dati, flush: true);
  return true;
}

class _Avanzamento {
  final fatto = ValueNotifier<double>(0);
  final testo = ValueNotifier<String>('');
  bool annullato = false;
}

Future<T?> conAvanzamento<T>(BuildContext context, String titolo, Future<T> Function(_Avanzamento a) lavoro) async {
  final a = _Avanzamento();
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(titolo),
        content: SizedBox(
          width: 380,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ValueListenableBuilder<double>(valueListenable: a.fatto, builder: (_, v, __) => LinearProgressIndicator(value: v <= 0 ? null : v)),
            const SizedBox(height: 12),
            ValueListenableBuilder<String>(valueListenable: a.testo, builder: (_, v, __) => Text(v)),
          ]),
        ),
        actions: [TextButton(onPressed: () => a.annullato = true, child: const Text('Annulla'))],
      ),
    ),
  );
  try {
    return await lavoro(a);
  } finally {
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
  }
}

Future<Uint8List> _pngPagina(DocumentoAperto doc, int pagina, double scala, {int latoMassimo = 4000}) async {
  final m = doc.misure[pagina];
  var s = scala;
  final lato = math.max(m.width, m.height) * s;
  if (lato > latoMassimo) s = s * latoMassimo / lato;
  final w = math.max(1, (m.width * s).round()), h = math.max(1, (m.height * s).round());
  final img = await doc.nativo.disegna(pagina, w, h, annotazioni: false);
  final b = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return b!.buffer.asUint8List();
}

// -----------------------------------------------------------------------------
// Riconoscimento del testo

const _lingueOcr = {
  'it-IT': 'Italiano',
  'en-US': 'Inglese',
  'fr-FR': 'Francese',
  'de-DE': 'Tedesco',
  'es-ES': 'Spagnolo',
  'pt-BR': 'Portoghese',
  'la': 'Latino (come italiano)',
};

Future<void> riconosciTesto(BuildContext context, DocumentoAperto doc, {int? paginaCorrente}) async {
  // quali pagine sono senza testo
  final senza = <int>[];
  for (var i = 0; i < doc.pagine.length; i++) {
    if (doc.pdf.paginaSenzaTesto(doc.testo(i)) || doc.pdf.haStratoOcr(i)) senza.add(i);
  }
  var scelta = senza.isNotEmpty ? 'senza' : 'tutte';
  final lingue = <String>{'it-IT', 'en-US'};
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, agg) => AlertDialog(
        title: const Text('Riconosci il testo'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Le pagine scansionate diventano ricercabili e il testo si può selezionare e copiare. L\'aspetto delle pagine non cambia. Il riconoscimento avviene sul dispositivo, senza connessione.'),
              const SizedBox(height: 8),
              RadioGroup<String>(
                groupValue: scelta,
                onChanged: (v) => agg(() => scelta = v ?? scelta),
                child: Column(children: [
                  if (senza.isNotEmpty) RadioListTile(contentPadding: EdgeInsets.zero, value: 'senza', title: Text('Pagine senza testo (${senza.length})')),
                  RadioListTile(contentPadding: EdgeInsets.zero, value: 'tutte', title: Text('Tutte le pagine (${doc.pagine.length})')),
                  if (paginaCorrente != null) RadioListTile(contentPadding: EdgeInsets.zero, value: 'corrente', title: Text('Solo la pagina ${paginaCorrente + 1}')),
                ]),
              ),
              const SizedBox(height: 8),
              Text('Lingue del documento', style: Theme.of(ctx).textTheme.titleSmall),
              Wrap(spacing: 6, runSpacing: 4, children: [
                for (final e in _lingueOcr.entries.where((e) => e.key != 'la'))
                  FilterChip(label: Text(e.value), selected: lingue.contains(e.key), onSelected: (v) => agg(() => v ? lingue.add(e.key) : lingue.remove(e.key))),
              ]),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          FilledButton(onPressed: lingue.isEmpty ? null : () => Navigator.pop(ctx, true), child: const Text('Riconosci')),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return;
  final pagine = switch (scelta) { 'senza' => senza, 'corrente' => [paginaCorrente!], _ => [for (var i = 0; i < doc.pagine.length; i++) i] };
  String? errore;
  var esito = (0, 0);
  await conAvanzamento(context, 'Riconoscimento del testo', (a) async {
    try {
      esito = await eseguiOcr(doc, pagine, lingue.toList(), annullato: () => a.annullato, avanzamento: (k, i) {
        a.testo.value = 'Pagina ${i + 1} (${k + 1} di ${pagine.length})';
        a.fatto.value = k / pagine.length;
      });
    } on ErrorePdfNativo catch (e) {
      errore = e.messaggio;
    }
  });
  if (!context.mounted) return;
  if (errore != null) {
    avviso(context, 'Riconoscimento non riuscito: $errore');
    return;
  }
  final (np, parole) = esito;
  avviso(context, parole == 0 ? 'Nessun testo riconosciuto' : 'Testo riconosciuto in $np ${np == 1 ? 'pagina' : 'pagine'} ($parole parole)');
}

/// Riconoscimento del testo senza finestre (anche per l'elaborazione in serie): (pagine, parole).
Future<(int, int)> eseguiOcr(DocumentoAperto doc, List<int> pagine, List<String> lingue, {bool Function()? annullato, void Function(int k, int pagina)? avanzamento}) async {
  await FontApp.carica();
  final risultati = <int, List<ParolaOcr>>{};
  for (var k = 0; k < pagine.length && !(annullato?.call() ?? false); k++) {
    final i = pagine[k];
    avanzamento?.call(k, i);
    // circa 300 punti per pollice: buona precisione anche per il testo piccolo
    final png = await _pngPagina(doc, i, 300 / 72, latoMassimo: Platform.isWindows ? 2600 : 4200);
    final parole = await DocumentoNativo.riconosciTesto(png, lingue: lingue);
    final m = doc.misure[i];
    risultati[i] = [for (final (t, x0, y0, x1, y1) in parole) ParolaOcr(t, x0 * m.width, y0 * m.height, x1 * m.width, y1 * m.height)];
  }
  final font = FontApp.senzaGrazie?.dati;
  var parole = 0;
  if (risultati.values.any((l) => l.isNotEmpty)) {
    await doc.modifica('Riconosci il testo', () {
      for (final e in risultati.entries) {
        doc.pdf.aggiungiStratoOcr(e.key, e.value, fontTrueType: font);
        parole += e.value.length;
      }
    });
  }
  return (risultati.values.where((l) => l.isNotEmpty).length, parole);
}

/// Pagine senza testo (scansioni) o con uno strato di testo già aggiunto da Codex.
List<int> pagineDaRiconoscere(DocumentoAperto doc) => [
      for (var i = 0; i < doc.pagine.length; i++)
        if (doc.pdf.paginaSenzaTesto(doc.testo(i)) || doc.pdf.haStratoOcr(i)) i,
    ];

// -----------------------------------------------------------------------------
// Esportazione

enum FormatoEsportazione { word, excel, rtf, html, markdown, testo, png, jpeg }

const nomiFormati = {
  FormatoEsportazione.word: ('Word (.docx)', Icons.description_outlined),
  FormatoEsportazione.excel: ('Excel (.xlsx)', Icons.table_chart_outlined),
  FormatoEsportazione.rtf: ('Rich Text (.rtf)', Icons.text_snippet_outlined),
  FormatoEsportazione.html: ('Pagina web (.html)', Icons.language),
  FormatoEsportazione.markdown: ('Markdown (.md)', Icons.code),
  FormatoEsportazione.testo: ('Testo semplice (.txt)', Icons.notes),
  FormatoEsportazione.png: ('Immagini PNG', Icons.image_outlined),
  FormatoEsportazione.jpeg: ('Immagini JPEG', Icons.photo_outlined),
};

Future<void> esportaDocumento(BuildContext context, DocumentoAperto doc) async {
  final f = await showDialog<FormatoEsportazione>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: const Text('Esporta come'),
      children: [
        for (final e in nomiFormati.entries)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, e.key),
            child: Row(children: [Icon(e.value.$2), const SizedBox(width: 14), Text(e.value.$1)]),
          ),
      ],
    ),
  );
  if (f == null || !context.mounted) return;
  final base = p.basenameWithoutExtension(doc.nomeFile);
  // senza testo non c'è molto da esportare in un formato di testo: si propone il riconoscimento
  if (f != FormatoEsportazione.png && f != FormatoEsportazione.jpeg) {
    var vuote = 0;
    for (var i = 0; i < doc.pagine.length; i++) {
      if (doc.pdf.paginaSenzaTesto(doc.testo(i))) vuote++;
    }
    if (vuote == doc.pagine.length && context.mounted) {
      final si = await conferma(context, 'Documento senza testo', 'Le pagine sembrano scansioni. Riconoscere prima il testo?', conferma: 'Riconosci');
      if (si && context.mounted) await riconosciTesto(context, doc);
      if (!context.mounted) return;
    }
  }
  try {
    switch (f) {
      case FormatoEsportazione.png:
      case FormatoEsportazione.jpeg:
        await _esportaImmagini(context, doc, f == FormatoEsportazione.jpeg);
        return;
      default:
    }
    final testi = [for (var i = 0; i < doc.pagine.length; i++) doc.testo(i)];
    late Uint8List dati;
    late String est, mime;
    if (f == FormatoEsportazione.excel) {
      dati = comeXlsx([for (var i = 0; i < testi.length; i++) ('Pagina ${i + 1}', tabellaDaPagina(testi[i]))]);
      est = 'xlsx';
      mime = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
    } else {
      final s = strutturaDocumento(doc.pdf, testi, immagini: f != FormatoEsportazione.testo, interruzioni: true);
      switch (f) {
        case FormatoEsportazione.word:
          dati = comeDocx(s);
          est = 'docx';
          mime = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
        case FormatoEsportazione.rtf:
          dati = Uint8List.fromList(comeRtf(s).codeUnits);
          est = 'rtf';
          mime = 'application/rtf';
        case FormatoEsportazione.html:
          dati = Uint8List.fromList(utf8.encode(comeHtml(s)));
          est = 'html';
          mime = 'text/html';
        case FormatoEsportazione.markdown:
          dati = Uint8List.fromList(utf8.encode(comeMarkdown(s)));
          est = 'md';
          mime = 'text/markdown';
        default:
          dati = Uint8List.fromList(utf8.encode(comeTesto(s)));
          est = 'txt';
          mime = 'text/plain';
      }
    }
    if (!context.mounted) return;
    final fatto = await salvaOCondividi(context, '$base.$est', est, dati, mime: mime);
    if (fatto && context.mounted && !(Platform.isIOS || Platform.isAndroid)) avviso(context, 'Esportato');
  } catch (e) {
    if (context.mounted) avviso(context, 'Esportazione non riuscita: $e');
  }
}

Future<void> _esportaImmagini(BuildContext context, DocumentoAperto doc, bool jpeg) async {
  var dpi = 150;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, agg) => AlertDialog(
        title: Text(jpeg ? 'Esporta in JPEG' : 'Esporta in PNG'),
        content: DropdownButtonFormField<int>(
          initialValue: dpi,
          decoration: const InputDecoration(labelText: 'Risoluzione'),
          items: const [
            DropdownMenuItem(value: 72, child: Text('72 ppi (schermo)')),
            DropdownMenuItem(value: 150, child: Text('150 ppi')),
            DropdownMenuItem(value: 300, child: Text('300 ppi (stampa)')),
            DropdownMenuItem(value: 600, child: Text('600 ppi')),
          ],
          onChanged: (v) => agg(() => dpi = v ?? 150),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Esporta')),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return;
  final base = p.basenameWithoutExtension(doc.nomeFile);
  final est = jpeg ? 'jpg' : 'png';
  String? cartella;
  final mobile = Platform.isIOS || Platform.isAndroid;
  if (!mobile && doc.pagine.length > 1) {
    cartella = await FilePicker.platform.getDirectoryPath(dialogTitle: 'Cartella in cui salvare le immagini');
    if (cartella == null || !context.mounted) return;
  }
  final file = <(String, Uint8List)>[];
  await conAvanzamento(context, 'Esportazione delle pagine', (a) async {
    final cifre = doc.pagine.length.toString().length;
    for (var i = 0; i < doc.pagine.length && !a.annullato; i++) {
      a.testo.value = 'Pagina ${i + 1} di ${doc.pagine.length}';
      a.fatto.value = i / doc.pagine.length;
      final m = doc.misure[i];
      final s = dpi / 72;
      final w = math.max(1, (m.width * s).round()), h = math.max(1, (m.height * s).round());
      final img = await doc.nativo.disegna(i, w, h);
      Uint8List dati;
      if (jpeg) {
        final rgba = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
        final rgb = Uint8List(w * h * 3);
        for (var k = 0; k < w * h; k++) {
          rgb[k * 3] = rgba[k * 4];
          rgb[k * 3 + 1] = rgba[k * 4 + 1];
          rgb[k * 3 + 2] = rgba[k * 4 + 2];
        }
        dati = codificaJpeg(w, h, rgb, 3, qualita: 88);
      } else {
        dati = (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      }
      img.dispose();
      final nome = doc.pagine.length == 1 ? '$base.$est' : '$base ${(i + 1).toString().padLeft(cifre, '0')}.$est';
      if (cartella != null) {
        await File(p.join(cartella, nome)).writeAsBytes(dati);
      } else {
        file.add((nome, dati));
      }
    }
  });
  if (!context.mounted) return;
  if (cartella != null) {
    avviso(context, 'Immagini salvate');
    return;
  }
  if (file.isEmpty) return;
  if (file.length == 1) {
    await salvaOCondividi(context, file.first.$1, est, file.first.$2, mime: jpeg ? 'image/jpeg' : 'image/png');
    return;
  }
  final z = Archive();
  for (final (n, d) in file) {
    z.addFile(ArchiveFile(n, d.length, d));
  }
  await salvaOCondividi(context, '$base (immagini).zip', 'zip', Uint8List.fromList(ZipEncoder().encode(z)!), mime: 'application/zip');
}

// -----------------------------------------------------------------------------
// Riduzione delle dimensioni

Future<void> riduciDimensioni(BuildContext context, DocumentoAperto doc) async {
  final prima = doc.byteAttuali().length;
  var preset = 'equilibrata';
  var dpi = 150.0, qualita = 75.0;
  var metadati = false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, agg) => AlertDialog(
        title: const Text('Riduci le dimensioni del file'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Dimensione attuale: ${misuraFile(prima)}'),
              const SizedBox(height: 8),
              RadioGroup<String>(
                groupValue: preset,
                onChanged: (v) => agg(() {
                  preset = v ?? preset;
                  switch (preset) {
                    case 'schermo':
                      dpi = 110;
                      qualita = 60;
                    case 'equilibrata':
                      dpi = 150;
                      qualita = 75;
                    case 'stampa':
                      dpi = 300;
                      qualita = 85;
                  }
                }),
                child: const Column(children: [
                  RadioListTile(contentPadding: EdgeInsets.zero, value: 'schermo', title: Text('Minima'), subtitle: Text('Per la posta e la lettura sullo schermo')),
                  RadioListTile(contentPadding: EdgeInsets.zero, value: 'equilibrata', title: Text('Equilibrata'), subtitle: Text('Buona qualità, file molto più leggero')),
                  RadioListTile(contentPadding: EdgeInsets.zero, value: 'stampa', title: Text('Per la stampa'), subtitle: Text('Riduzione leggera, qualità alta')),
                  RadioListTile(contentPadding: EdgeInsets.zero, value: 'personale', title: Text('Personalizzata')),
                ]),
              ),
              if (preset == 'personale') ...[
                Text('Risoluzione massima delle immagini: ${dpi.round()} ppi'),
                Slider(value: dpi, min: 72, max: 600, divisions: 88, onChanged: (v) => agg(() => dpi = v)),
                Text('Qualità JPEG: ${qualita.round()}'),
                Slider(value: qualita, min: 20, max: 100, divisions: 80, onChanged: (v) => agg(() => qualita = v)),
              ],
              CheckboxListTile(contentPadding: EdgeInsets.zero, title: const Text('Togliere anche i metadati XMP'), value: metadati, onChanged: (v) => agg(() => metadati = v!)),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Riduci')),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return;
  final o = OpzioniOttimizza(dpi: dpi.round(), qualita: qualita.round(), togliMetadati: metadati);
  final stato = doc.pdf.fotografa();
  RapportoOttimizza? rap;
  int dopo = prima;
  try {
    await conAvanzamento(context, 'Riduzione in corso', (a) async {
      a.testo.value = 'Ricompressione delle immagini…';
      rap = await doc.pdf.ottimizza(o, decodificaJpeg: (d) => rgbaDa(d, latoMassimo: 1 << 20));
      a.testo.value = 'Calcolo della nuova dimensione…';
      dopo = doc.pdf.salvaCompleto().length;
    });
  } catch (e) {
    doc.pdf.ripristina(stato);
    if (context.mounted) avviso(context, 'Riduzione non riuscita: $e');
    return;
  }
  // la modifica si registra come annullabile
  final dopoStato = doc.pdf.fotografa();
  doc.pdf.ripristina(stato);
  await doc.modifica('Riduci le dimensioni', () => doc.pdf.ripristina(dopoStato), testoCambiato: false);
  doc.salvaPerIntero = true;
  if (!context.mounted) return;
  final r = rap!;
  final risparmio = prima <= 0 ? 0 : ((prima - dopo) * 100 / prima).round();
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Dimensioni ridotte'),
      content: Text([
        'Prima: ${misuraFile(prima)}',
        'Dopo: ${misuraFile(dopo)}${risparmio > 0 ? ' (−$risparmio%)' : ''}',
        if (r.immaginiRidotte > 0) 'Immagini ricompresse: ${r.immaginiRidotte}',
        if (r.streamCompressi > 0) 'Contenuti compressi: ${r.streamCompressi}',
        '',
        'Il file sul disco cambia quando si salva.',
      ].join('\n')),
      actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
    ),
  );
}

// -----------------------------------------------------------------------------
// Opuscolo

Future<void> creaOpuscoloDialogo(BuildContext context, DocumentoAperto doc, {required Future<void> Function(String percorso) apri}) async {
  var foglio = 'A4';
  var destra = false;
  var fascicoli = 0;
  var piega = false;
  var commenti = true;
  final n = doc.pagine.length;
  final fogli = ((n + 3) ~/ 4);
  final scelta = await showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, agg) => AlertDialog(
        title: const Text('Opuscolo da stampare'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Le pagine si dispongono due per facciata: stampando fronte/retro (capovolgendo sul lato corto), piegando a metà e pinzando al centro si ottiene un libretto. '
                  '$n pagine → $fogli ${fogli == 1 ? 'foglio' : 'fogli'}${n % 4 == 0 ? '' : ' (con ${fogli * 4 - n} pagine bianche in fondo)'}.'),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: foglio,
                decoration: const InputDecoration(labelText: 'Foglio della stampante'),
                items: const [
                  DropdownMenuItem(value: 'A4', child: Text('A4 (libretto A5)')),
                  DropdownMenuItem(value: 'A3', child: Text('A3 (libretto A4)')),
                  DropdownMenuItem(value: 'Letter', child: Text('Letter')),
                  DropdownMenuItem(value: 'Legal', child: Text('Legal')),
                ],
                onChanged: (v) => agg(() => foglio = v ?? 'A4'),
              ),
              DropdownButtonFormField<bool>(
                initialValue: destra,
                decoration: const InputDecoration(labelText: 'Rilegatura'),
                items: const [
                  DropdownMenuItem(value: false, child: Text('A sinistra')),
                  DropdownMenuItem(value: true, child: Text('A destra (lettura da destra a sinistra)')),
                ],
                onChanged: (v) => agg(() => destra = v ?? false),
              ),
              DropdownButtonFormField<int>(
                initialValue: fascicoli,
                decoration: InputDecoration(labelText: 'Fascicoli', helperText: fogli > 10 ? 'Con molte pagine conviene dividere in fascicoli da cucire o incollare insieme' : null),
                items: [
                  const DropdownMenuItem(value: 0, child: Text('Uno solo')),
                  for (final f in const [2, 3, 4, 5, 6, 8, 10])
                    if (f < fogli) DropdownMenuItem(value: f, child: Text('Da $f fogli (${f * 4} pagine)')),
                ],
                onChanged: (v) => agg(() => fascicoli = v ?? 0),
              ),
              CheckboxListTile(contentPadding: EdgeInsets.zero, title: const Text('Segni di piegatura'), value: piega, onChanged: (v) => agg(() => piega = v!)),
              CheckboxListTile(contentPadding: EdgeInsets.zero, title: const Text('Stampare anche i commenti'), value: commenti, onChanged: (v) => agg(() => commenti = v!)),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          OutlinedButton(onPressed: () => Navigator.pop(ctx, 'salva'), child: const Text('Salva come PDF')),
          FilledButton.icon(onPressed: () => Navigator.pop(ctx, 'stampa'), icon: const Icon(Icons.print_outlined, size: 18), label: const Text('Stampa')),
        ],
      ),
    ),
  );
  if (scelta == null || !context.mounted) return;
  final (w, h) = switch (foglio) { 'A3' => (1190.55, 841.89), 'Letter' => (792.0, 612.0), 'Legal' => (1008.0, 612.0), _ => (841.89, 595.28) };
  try {
    final op = creaOpuscolo(doc.pdf, OpzioniOpuscolo(larghezzaFoglio: w, altezzaFoglio: h, rilegaturaDestra: destra, fogliPerFascicolo: fascicoli, segniPiega: piega, conCommenti: commenti));
    final dati = op.salvaCompleto();
    if (scelta == 'stampa') {
      await DocumentoNativo.stampa(dati, nome: '${p.basenameWithoutExtension(doc.nomeFile)} (opuscolo)', pagine: op.pagine().length);
    } else {
      final dest = await Biblioteca.istanza.percorsoLibero('${p.basenameWithoutExtension(doc.nomeFile)} (opuscolo).pdf');
      await File(dest).writeAsBytes(dati, flush: true);
      Biblioteca.istanza.registra(dest, titolo: '${doc.titolo} (opuscolo)', pagine: op.pagine().length);
      await apri(dest);
    }
  } catch (e) {
    if (context.mounted) avviso(context, 'Opuscolo non riuscito: $e');
  }
}
