import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../schermate/flussi_schermata.dart';
import '../servizi/biblioteca.dart';
import '../servizi/sincronia.dart';
import '../servizi/sincronizzazione.dart';
import 'dialoghi.dart';
import 'sicurezza.dart' show scegliIdDigitale;
import 'strumenti_documento.dart' show salvaOCondividi;

Future<void> mostraImpostazioni(BuildContext context) async {
  final imp = Impostazioni.istanza;
  final s = Sincronia.istanza;
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, agg) {
        return AlertDialog(
          title: const Text('Impostazioni'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.person_outline),
                  title: const Text('Nome dell\'autore dei commenti'),
                  subtitle: Text(imp.autore.value.isEmpty ? '—' : imp.autore.value),
                  onTap: () async {
                    final t = await chiediTesto(ctx, 'Nome dell\'autore', 'Compare nei commenti', iniziale: imp.autore.value, conferma: 'Salva');
                    if (t != null) agg(() => imp.autore.value = t.trim());
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const Icon(Icons.edit),
                  title: const Text('Disegnare solo con la penna'),
                  subtitle: const Text('Con Apple Pencil o un\'altra penna: il dito scorre e ingrandisce la pagina'),
                  value: imp.soloPenna.value,
                  onChanged: (v) => agg(() => imp.soloPenna.value = v),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.badge_outlined),
                  title: const Text('ID digitali'),
                  subtitle: const Text('Per firmare con certificato'),
                  onTap: () => scegliIdDigitale(ctx, perFirmare: false),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.playlist_play),
                  title: const Text('Azioni guidate'),
                  subtitle: const Text('Sequenze di operazioni, anche su più file'),
                  onTap: () {
                    Navigator.pop(ctx);
                    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const FlussiSchermata()));
                  },
                ),
                const Divider(),
                Text('Sincronizzazione', style: Theme.of(ctx).textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(
                  'Documenti (con la pagina di lettura e i preferiti), firme, iniziali, ID digitali e azioni guidate restano uguali su tutti i dispositivi '
                  'attraverso una cartella del proprio servizio cloud (iCloud Drive, OneDrive, Google Drive, Dropbox…), senza account in Codex. '
                  'Scegliere la stessa cartella su ogni dispositivo.',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                AnimatedBuilder(
                  animation: Listenable.merge([s.nomeCartella, s.inCorso, s.ultima, s.errore]),
                  builder: (_, __) {
                    final nome = s.nomeCartella.value;
                    final u = s.ultima.value;
                    String ora(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
                    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: s.inCorso.value ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5)) : const Icon(Icons.cloud_sync_outlined),
                        title: Text(nome == null ? 'Scegliere la cartella condivisa…' : nome),
                        subtitle: Text(nome == null
                            ? 'Nessuna'
                            : s.errore.value != null
                                ? 'Errore: ${s.errore.value}'
                                : s.inCorso.value
                                    ? 'Sincronizzazione in corso…'
                                    : (u == null ? 'Non ancora sincronizzato' : 'Ultima sincronizzazione: ${ora(u)}')),
                        trailing: nome == null
                            ? null
                            : IconButton(
                                tooltip: 'Smetti di sincronizzare',
                                icon: const Icon(Icons.link_off),
                                onPressed: () async {
                                  if (await conferma(ctx, 'Smettere di sincronizzare?', 'I documenti restano sia qui sia nella cartella condivisa.', conferma: 'Smetti')) await s.scollega();
                                },
                              ),
                        onTap: () async {
                          try {
                            await s.scegli();
                          } catch (e) {
                            if (ctx.mounted) avviso(ctx, 'Cartella non disponibile: $e');
                          }
                        },
                      ),
                      if (nome != null)
                        OutlinedButton.icon(onPressed: s.inCorso.value ? null : s.sincronizza, icon: const Icon(Icons.sync), label: const Text('Sincronizza ora')),
                    ]);
                  },
                ),
                const SizedBox(height: 12),
                Text('Pacchetto di firme e impostazioni', style: Theme.of(ctx).textTheme.titleSmall),
                const SizedBox(height: 6),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  OutlinedButton.icon(
                    onPressed: () async {
                      final dati = Uint8List.fromList(utf8.encode(const JsonEncoder.withIndent(' ').convert(await Sincronizzazione.istanza.pacchetto())));
                      if (ctx.mounted) await salvaOCondividi(ctx, Sincronizzazione.nomeFile, 'json', dati, mime: 'application/json');
                    },
                    icon: const Icon(Icons.upload_file),
                    label: const Text('Esporta il pacchetto'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final r = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: const ['json'], withData: true);
                      final f = r?.files.firstOrNull;
                      if (f == null) return;
                      try {
                        final testo = f.bytes != null ? utf8.decode(f.bytes!) : await File(f.path!).readAsString();
                        final n = await Sincronizzazione.istanza.unisci(jsonDecode(testo) as Map<String, dynamic>);
                        if (ctx.mounted) avviso(ctx, n == 0 ? 'Niente di nuovo nel pacchetto' : 'Importate $n voci');
                      } catch (e) {
                        if (ctx.mounted) avviso(ctx, 'Pacchetto non valido: $e');
                      }
                    },
                    icon: const Icon(Icons.download),
                    label: const Text('Importa un pacchetto'),
                  ),
                ]),
              ]),
            ),
          ),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Chiudi'))],
        );
      },
    ),
  );
}
