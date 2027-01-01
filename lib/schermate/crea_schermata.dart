import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:pdf_nativo/pdf_nativo.dart';

import '../motore.dart';
import '../servizi/biblioteca.dart';
import '../servizi/creazione.dart';
import '../servizi/immagini_app.dart';
import '../servizi/sessione.dart';
import '../tema.dart';
import '../widget/dialoghi.dart';
import '../widget/pagina_web.dart';
import 'lettore_schermata.dart';

/// Crea PDF: pagina vuota, immagini, scansione, documenti di testo e Word, appunti, unione di file diversi.
class CreaSchermata extends StatefulWidget {
  const CreaSchermata({super.key, this.avvia});

  /// Azione da avviare subito: 'scansione', 'immagini', 'file'.
  final String? avvia;

  @override
  State<CreaSchermata> createState() => _CreaSchermataState();
}

class _CreaSchermataState extends State<CreaSchermata> {
  bool _lavoro = false;
  String _stato = '';

  bool get _mobile => Platform.isIOS || Platform.isAndroid;

  @override
  void initState() {
    super.initState();
    final a = widget.avvia;
    if (a != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        switch (a) {
          case 'scansione':
            _scansione();
          case 'immagini':
            _immagini();
          case 'file':
            _daFile();
        }
      });
    }
  }

  Future<void> _completa(PdfDocumento doc, String titolo) async {
    proprietaNuovo(doc, titolo);
    final dest = await Biblioteca.istanza.percorsoLibero('$titolo.pdf');
    await File(dest).writeAsBytes(doc.salvaCompleto(), flush: true);
    final aperto = await DocumentoAperto.apri(dest);
    Biblioteca.istanza.registra(dest, titolo: titolo, pagine: aperto.misure.length);
    if (!mounted) return;
    await Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => LettoreSchermata(doc: aperto)));
  }

  Future<void> _esegui(String stato, Future<void> Function() f) async {
    setState(() {
      _lavoro = true;
      _stato = stato;
    });
    try {
      await f();
    } catch (e) {
      if (mounted) avviso(context, 'Non è stato possibile creare il PDF: $e');
    } finally {
      if (mounted) setState(() => _lavoro = false);
    }
  }

  Future<void> _vuoto() async {
    var formato = 'A4';
    var orizzontale = false;
    final numero = TextEditingController(text: '1');
    final largh = TextEditingController(text: '210'), alt = TextEditingController(text: '297');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, agg) => AlertDialog(
          title: const Text('Documento vuoto'),
          content: SizedBox(
            width: 380,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final f in [...formatiPagina.keys, 'Personalizzato']) ChoiceChip(label: Text(f), selected: formato == f, onSelected: (_) => agg(() => formato = f)),
              ]),
              if (formato == 'Personalizzato')
                Row(children: [
                  Expanded(child: TextField(controller: largh, decoration: const InputDecoration(labelText: 'Larghezza', suffixText: 'mm'), keyboardType: TextInputType.number)),
                  const SizedBox(width: 10),
                  Expanded(child: TextField(controller: alt, decoration: const InputDecoration(labelText: 'Altezza', suffixText: 'mm'), keyboardType: TextInputType.number)),
                ])
              else
                SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Orizzontale'), value: orizzontale, onChanged: (v) => agg(() => orizzontale = v)),
              TextField(controller: numero, decoration: const InputDecoration(labelText: 'Numero di pagine'), keyboardType: TextInputType.number),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Crea')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    double w, h;
    if (formato == 'Personalizzato') {
      w = (double.tryParse(largh.text.replaceAll(',', '.')) ?? 210) * 72 / 25.4;
      h = (double.tryParse(alt.text.replaceAll(',', '.')) ?? 297) * 72 / 25.4;
    } else {
      (w, h) = formatiPagina[formato]!;
      if (orizzontale) (w, h) = (h, w);
    }
    final n = (int.tryParse(numero.text) ?? 1).clamp(1, 2000);
    await _esegui('Creazione…', () async {
      final d = PdfDocumento.nuovo();
      aggiungiPagineVuote(d, n, w, h);
      await _completa(d, 'Documento vuoto');
    });
  }

  Future<OpzioniImmagini?> _opzioniImmagini() async {
    var formato = 'A4';
    var margine = 'piccolo';
    return showDialog<OpzioniImmagini>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, agg) => AlertDialog(
          title: const Text('Pagine per le immagini'),
          content: SizedBox(
            width: 380,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Formato'),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final f in ['A4', 'Letter', 'A5', 'Come l\'immagine']) ChoiceChip(label: Text(f), selected: formato == f, onSelected: (_) => agg(() => formato = f)),
              ]),
              const SizedBox(height: 14),
              const Text('Margini'),
              const SizedBox(height: 6),
              Wrap(spacing: 6, children: [
                for (final m in ['nessuno', 'piccolo', 'normale']) ChoiceChip(label: Text(m), selected: margine == m, onSelected: (_) => agg(() => margine = m)),
              ]),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
            FilledButton(
              onPressed: () => Navigator.pop(
                  ctx,
                  OpzioniImmagini(
                    formato: formato == 'Come l\'immagine' ? null : formatiPagina[formato],
                    margine: switch (margine) { 'nessuno' => 0, 'normale' => 42, _ => 18 },
                  )),
              child: const Text('Crea'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _immagini() async {
    final r = await FilePicker.platform.pickFiles(dialogTitle: 'Scegliere le immagini', type: FileType.custom, allowedExtensions: estensioniImmagini, allowMultiple: true);
    if (r == null || !mounted) return;
    final percorsi = r.files.map((f) => f.path).whereType<String>().toList();
    if (percorsi.isEmpty) return;
    final o = await _opzioniImmagini();
    if (o == null) return;
    await _esegui('Creazione del PDF dalle immagini…', () async {
      final d = PdfDocumento.nuovo();
      for (final f in percorsi) {
        await aggiungiFile(d, f, immagini: o);
      }
      await _completa(d, percorsi.length == 1 ? p.basenameWithoutExtension(percorsi.first) : 'Immagini');
    });
  }

  Future<void> _scansione() async {
    List<Uint8List> pagine;
    if (Platform.isIOS) {
      try {
        pagine = await DocumentoNativo.scansione();
      } on ErrorePdfNativo catch (e) {
        if (mounted) avviso(context, e.messaggio);
        return;
      }
    } else {
      // Android: una foto per pagina, finché si vuole continuare
      pagine = [];
      final picker = ImagePicker();
      while (true) {
        final foto = await picker.pickImage(source: ImageSource.camera, imageQuality: 88, maxWidth: 3000, maxHeight: 3000);
        if (foto == null) break;
        pagine.add(await foto.readAsBytes());
        if (!mounted) return;
        final altra = await conferma(context, 'Pagina ${pagine.length} acquisita', 'Fotografare un\'altra pagina?', conferma: 'Altra pagina');
        if (!altra) break;
      }
    }
    if (pagine.isEmpty) return;
    await _esegui('Creazione del PDF dalla scansione…', () async {
      final d = PdfDocumento.nuovo();
      for (final b in pagine) {
        await aggiungiDati(d, b, 'jpg', immagini: const OpzioniImmagini(formato: null, margine: 0));
      }
      final t = DateTime.now();
      String d2(int v) => v.toString().padLeft(2, '0');
      await _completa(d, 'Scansione ${t.year}-${d2(t.month)}-${d2(t.day)} ${d2(t.hour)}.${d2(t.minute)}');
    });
  }

  Future<void> _daFile() async {
    final r = await FilePicker.platform.pickFiles(
      dialogTitle: 'Scegliere i file da convertire',
      type: FileType.custom,
      allowedExtensions: estensioniConvertibili,
      allowMultiple: true,
    );
    if (r == null || !mounted) return;
    var percorsi = r.files.map((f) => f.path).whereType<String>().toList();
    if (percorsi.isEmpty) return;
    if (percorsi.length > 1) {
      final ordinati = await _ordina(percorsi);
      if (ordinati == null) return;
      percorsi = ordinati;
    }
    await _esegui('Conversione…', () async {
      final d = PdfDocumento.nuovo();
      for (var i = 0; i < percorsi.length; i++) {
        if (mounted) setState(() => _stato = 'Conversione di ${p.basename(percorsi[i])} (${i + 1} di ${percorsi.length})…');
        await _aggiungiConPassword(d, percorsi[i]);
      }
      await _completa(d, percorsi.length == 1 ? p.basenameWithoutExtension(percorsi.first) : 'Documenti uniti');
    });
  }

  Future<void> _aggiungiConPassword(PdfDocumento d, String f) async {
    var password = '';
    while (true) {
      try {
        await aggiungiFile(d, f, password: password);
        return;
      } on PasswordRichiesta catch (e) {
        if (!mounted) return;
        final pw = await chiediTesto(context, p.basename(f), 'Password', segreto: true, errore: e.errata ? 'Password errata' : null);
        if (pw == null) return;
        password = pw;
      }
    }
  }

  Future<List<String>?> _ordina(List<String> percorsi) {
    final l = List.of(percorsi);
    return showDialog<List<String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, agg) => AlertDialog(
          title: const Text('Ordine dei file'),
          content: SizedBox(
            width: 420,
            height: 360,
            child: ReorderableListView(
              buildDefaultDragHandles: true,
              onReorder: (a, b) => agg(() {
                final x = l.removeAt(a);
                l.insert(b > a ? b - 1 : b, x);
              }),
              children: [
                for (var i = 0; i < l.length; i++)
                  ListTile(key: ValueKey(l[i]), leading: Text('${i + 1}'), title: Text(p.basename(l[i])), trailing: const Icon(Icons.drag_handle)),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
            FilledButton(onPressed: () => Navigator.pop(ctx, l), child: const Text('Unisci')),
          ],
        ),
      ),
    );
  }

  Future<void> _appunti() async {
    final img = await DocumentoNativo.appunti();
    if (img != null) {
      await _esegui('Creazione dagli appunti…', () async {
        final d = PdfDocumento.nuovo();
        if (img.$1 == 'pdf') {
          await aggiungiDati(d, img.$2, 'pdf');
        } else {
          await aggiungiDati(d, img.$2, 'png', immagini: const OpzioniImmagini(formato: null, margine: 0));
        }
        await _completa(d, 'Dagli appunti');
      });
      return;
    }
    final t = await Clipboard.getData(Clipboard.kTextPlain);
    final testo = t?.text;
    if (testo == null || testo.trim().isEmpty) {
      if (mounted) avviso(context, 'Negli appunti non c\'è né testo né un\'immagine.');
      return;
    }
    await _esegui('Creazione dagli appunti…', () async {
      final d = PdfDocumento.nuovo();
      await aggiungiDati(d, Uint8List.fromList(utf8.encode(testo)), 'txt');
      await _completa(d, 'Dagli appunti');
    });
  }

  Widget _scheda(IconData icona, String titolo, String descrizione, VoidCallback azione) {
    final tema = Theme.of(context);
    return SizedBox(
      width: 300,
      child: Card(
        elevation: 0,
        color: tema.colorScheme.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: tema.colorScheme.outlineVariant)),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: _lavoro ? null : azione,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: tema.colorScheme.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
                child: Icon(icona, color: tema.colorScheme.primary),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(titolo, style: tema.textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(descrizione, style: tema.textTheme.bodySmall),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Crea PDF')),
      body: SfondoCodex(
        child: Stack(children: [
          ListView(padding: const EdgeInsets.all(20), children: [
            Wrap(spacing: 14, runSpacing: 14, children: [
              _scheda(Icons.note_add_outlined, 'Documento vuoto', 'A4, A3, A5, Letter, Legal o un formato a scelta, con il numero di pagine voluto.', _vuoto),
              _scheda(Icons.photo_library_outlined, 'Da immagini', 'Foto e immagini (JPEG, PNG, HEIC, WebP, GIF, BMP, TIFF), una per pagina.', _immagini),
              if (_mobile) _scheda(Icons.document_scanner_outlined, 'Scansione', Platform.isIOS ? 'Fotocamera con ritaglio e raddrizzamento automatici.' : 'Una foto per pagina con la fotocamera.', _scansione),
              _scheda(Icons.description_outlined, 'Da documenti', 'Word (.docx), RTF, HTML, Markdown, testo, CSV; più file insieme diventano un solo PDF.', _daFile),
              _scheda(Icons.merge_type, 'Unisci file', 'PDF, immagini e documenti di tipo diverso, nell\'ordine scelto.', _daFile),
              _scheda(Icons.content_paste, 'Dagli appunti', 'Il testo o l\'immagine copiati.', _appunti),
              _scheda(Icons.language, 'Da pagina web', 'Un indirizzo Internet, con grafica e impaginazione come nel browser: fogli A4 o pagina continua.', () => creaDaPaginaWeb(context, sostituisci: true)),
            ]),
          ]),
          if (_lavoro)
            Positioned.fill(
              child: ColoredBox(
                color: Colors.black26,
                child: Center(
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [const CircularProgressIndicator(), const SizedBox(height: 16), Text(_stato)]),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}
