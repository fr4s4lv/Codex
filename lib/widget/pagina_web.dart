import 'dart:io';

import 'package:flutter/material.dart';
import 'package:pdf_nativo/pdf_nativo.dart';

import '../motore.dart';
import '../motore/pagine_web.dart';
import '../schermate/lettore_schermata.dart';
import '../servizi/biblioteca.dart';
import '../servizi/creazione.dart';
import '../servizi/sessione.dart';
import 'dialoghi.dart';
import 'sicurezza.dart' show conAttesa;

String _nomeFile(String t) {
  final n = t.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  return n.length > 80 ? n.substring(0, 80).trim() : n;
}

/// Crea un PDF da una pagina web: [url] già scelto (da «Condividi» di un browser) oppure da inserire.
Future<void> creaDaPaginaWeb(BuildContext context, {String? url, bool sostituisci = false}) async {
  final campo = TextEditingController(text: url ?? '');
  var modo = 'fogli';
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, agg) => AlertDialog(
        title: const Text('PDF da pagina web'),
        content: SizedBox(
          width: 460,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextField(
              controller: campo,
              autofocus: url == null,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(labelText: 'Indirizzo', hintText: 'https://…'),
            ),
            const SizedBox(height: 8),
            RadioGroup<String>(
              groupValue: modo,
              onChanged: (v) => agg(() => modo = v ?? modo),
              child: const Column(children: [
                RadioListTile(contentPadding: EdgeInsets.zero, value: 'fogli', title: Text('Fogli A4'), subtitle: Text('Per stampare e leggere: la pagina si divide senza tagliare le righe')),
                RadioListTile(contentPadding: EdgeInsets.zero, value: 'continua', title: Text('Pagina continua'), subtitle: Text('Tutta la pagina web di seguito, come sullo schermo')),
              ]),
            ),
            Text('Serve la connessione a Internet solo per scaricare la pagina.', style: Theme.of(ctx).textTheme.bodySmall),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Crea')),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return;
  var indirizzo = campo.text.trim();
  if (indirizzo.isEmpty) return;
  if (!indirizzo.startsWith(RegExp(r'https?://', caseSensitive: false))) indirizzo = 'https://$indirizzo';
  final uri = Uri.tryParse(indirizzo);
  if (uri == null || uri.host.isEmpty) {
    avviso(context, 'Indirizzo non valido');
    return;
  }
  try {
    final aperto = await conAttesa(context, 'Caricamento di ${uri.host}…', () async {
      final (dati, titoloPagina) = await DocumentoNativo.paginaWeb(indirizzo);
      final d = PdfDocumento.apri(dati);
      if (modo == 'fogli') {
        d.dividiInFogli();
      } else {
        d.uniscInPagineContinue();
      }
      var titolo = _nomeFile(titoloPagina.isNotEmpty ? titoloPagina : uri.host.replaceFirst(RegExp(r'^www\.'), ''));
      if (titolo.isEmpty) titolo = 'Pagina web';
      final r = PdfDocumento.apri(d.salvaCompleto());
      proprietaNuovo(r, titolo);
      r.impostaProprieta({'Subject': indirizzo});
      final dest = await Biblioteca.istanza.percorsoLibero('$titolo.pdf');
      await File(dest).writeAsBytes(r.salvaCompleto(), flush: true);
      final doc = await DocumentoAperto.apri(dest);
      Biblioteca.istanza.registra(dest, titolo: titolo, pagine: doc.misure.length);
      return doc;
    });
    if (!context.mounted) return;
    final rotta = MaterialPageRoute(builder: (_) => LettoreSchermata(doc: aperto));
    if (sostituisci) {
      await Navigator.of(context).pushReplacement(rotta);
    } else {
      await Navigator.of(context).push(rotta);
    }
  } on ErrorePdfNativo catch (e) {
    if (context.mounted) avviso(context, 'Pagina non salvata: ${e.messaggio}');
  } catch (e) {
    if (context.mounted) avviso(context, 'Pagina non salvata: $e');
  }
}

/// Su Mac: «Codex» nel menu PDF della finestra di stampa di tutte le app (Safari, Chrome, Pages…).
/// Basta un collegamento all'app nella cartella ~/Library/PDF Services.
Future<void> installaServizioPdfMac() async {
  if (!Platform.isMacOS) return;
  try {
    final casa = Platform.environment['HOME'];
    if (casa == null) return;
    final eseguibile = Platform.resolvedExecutable; // …/Codex.app/Contents/MacOS/Codex
    final app = File(eseguibile).parent.parent.parent.path;
    if (!app.endsWith('.app')) return;
    final cartella = Directory('$casa/Library/PDF Services');
    await cartella.create(recursive: true);
    final l = Link('${cartella.path}/Apri in Codex');
    if (await l.exists()) {
      if (await l.target() == app) return;
      await l.delete();
    }
    await l.create(app);
  } catch (_) {}
}
