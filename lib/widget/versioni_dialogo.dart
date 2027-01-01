import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../schermate/confronta_schermata.dart';
import '../servizi/sessione.dart';
import '../servizi/versioni.dart';
import 'dialoghi.dart';

String _quando(DateTime d) {
  String d2(int v) => v.toString().padLeft(2, '0');
  final oggi = DateTime.now();
  final stessoGiorno = d.year == oggi.year && d.month == oggi.month && d.day == oggi.day;
  final ora = '${d2(d.hour)}:${d2(d.minute)}';
  return stessoGiorno ? 'Oggi alle $ora' : '${d2(d.day)}/${d2(d.month)}/${d.year} alle $ora';
}

Future<DocumentoAperto?> _apriVersione(BuildContext context, Versione v, DocumentoAperto doc) async {
  final dir = Directory.systemTemp.createTempSync('codex-versione');
  final copia = await v.file.copy(p.join(dir.path, '${p.basenameWithoutExtension(doc.nomeFile)} (${_quando(v.data).replaceAll(':', '.').replaceAll('/', '-')}).pdf'));
  try {
    return await DocumentoAperto.apri(copia.path, password: doc.password);
  } catch (_) {
    if (!context.mounted) return null;
    return apriConPassword(context, copia.path);
  }
}

/// Cronologia delle versioni del documento: aprire, confrontare o ripristinare una versione precedente.
Future<void> mostraVersioni(BuildContext context, DocumentoAperto doc, {required Future<void> Function(DocumentoAperto copia) apriCopia}) async {
  var elenco = await Versioni.istanza.elenco(doc.percorso);
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, agg) => AlertDialog(
        title: const Text('Cronologia delle versioni'),
        content: SizedBox(
          width: 520,
          height: 420,
          child: elenco.isEmpty
              ? const Center(child: Text('Nessuna versione precedente. Codex conserva una copia del documento ogni volta che lo si salva.', textAlign: TextAlign.center))
              : ListView(children: [
                  for (final v in elenco)
                    ListTile(
                      leading: const Icon(Icons.history),
                      title: Text(_quando(v.data)),
                      subtitle: Text('${v.descrizione.isEmpty ? 'Versione precedente' : v.descrizione} · ${misuraFile(v.dimensione)}', maxLines: 2, overflow: TextOverflow.ellipsis),
                      trailing: PopupMenuButton<String>(
                        onSelected: (s) async {
                          switch (s) {
                            case 'apri':
                              final copia = await _apriVersione(ctx, v, doc);
                              if (copia == null || !ctx.mounted) return;
                              Navigator.pop(ctx);
                              await apriCopia(copia);
                            case 'confronta':
                              final copia = await _apriVersione(ctx, v, doc);
                              if (copia == null || !ctx.mounted) return;
                              Navigator.pop(ctx);
                              if (!context.mounted) return;
                              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ConfrontaSchermata(vecchio: copia, nuovo: doc, chiudiVecchio: true)));
                            case 'ripristina':
                              final ok = await conferma(ctx, 'Ripristinare questa versione?', 'Il documento tornerà com\'era ${_quando(v.data).toLowerCase()}. La versione attuale resta nella cronologia.', conferma: 'Ripristina');
                              if (!ok || !ctx.mounted) return;
                              try {
                                final dati = await v.file.readAsBytes();
                                await doc.sostituisci(dati, password: doc.password);
                                await doc.salva();
                                if (ctx.mounted) Navigator.pop(ctx);
                                if (context.mounted) avviso(context, 'Versione ripristinata');
                              } catch (e) {
                                if (ctx.mounted) avviso(ctx, 'Ripristino non riuscito: $e');
                              }
                            case 'elimina':
                              await Versioni.istanza.elimina(v);
                              elenco = await Versioni.istanza.elenco(doc.percorso);
                              agg(() {});
                          }
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'apri', child: Text('Apri una copia')),
                          PopupMenuItem(value: 'confronta', child: Text('Confronta con il documento attuale')),
                          PopupMenuItem(value: 'ripristina', child: Text('Ripristina')),
                          PopupMenuItem(value: 'elimina', child: Text('Elimina dalla cronologia')),
                        ],
                      ),
                    ),
                ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Chiudi'))],
      ),
    ),
  );
}
