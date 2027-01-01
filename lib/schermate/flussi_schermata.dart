import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../motore.dart';
import '../motore/redazione.dart';
import '../servizi/biblioteca.dart';
import '../servizi/flussi.dart';
import '../servizi/sessione.dart';
import '../widget/dialoghi.dart';
import '../widget/strumenti_documento.dart' show salvaOCondividi;

bool get _mobile => Platform.isIOS || Platform.isAndroid;

Future<String?> _chiediPassword(BuildContext context) async {
  final a = TextEditingController(), b = TextEditingController();
  String? errore;
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, agg) => AlertDialog(
        title: const Text('Password per proteggere'),
        content: SizedBox(
          width: 380,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: a, obscureText: true, autofocus: true, decoration: const InputDecoration(labelText: 'Password di apertura')),
            TextField(controller: b, obscureText: true, decoration: const InputDecoration(labelText: 'Ripetere la password')),
            if (errore != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(errore!, style: TextStyle(color: Theme.of(ctx).colorScheme.error))),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          FilledButton(
            onPressed: () {
              if (a.text.isEmpty) return agg(() => errore = 'Inserire la password.');
              if (a.text != b.text) return agg(() => errore = 'Le password non coincidono.');
              Navigator.pop(ctx, a.text);
            },
            child: const Text('OK'),
          ),
        ],
      ),
    ),
  );
}

/// Esegue l'azione guidata sul documento aperto.
Future<void> eseguiSulDocumento(BuildContext context, DocumentoAperto doc, Flusso f) async {
  String? pw;
  if (f.passi.any((x) => x.tipo == 'proteggi')) {
    pw = await _chiediPassword(context);
    if (pw == null || !context.mounted) return;
  }
  EsitoPassi? esito;
  try {
    await conAvanzamentoSemplice(context, f.nome, (stato) async {
      esito = await applicaPassi(doc, f.passi, passwordProteggi: pw, stato: stato);
      if (esito!.perIntero) doc.salvaPerIntero = true;
      if (esito!.password != null) await doc.sostituisci(byteFinali(doc, esito!), password: esito!.password!);
    });
  } catch (e) {
    if (context.mounted) avviso(context, 'Azione non riuscita: $e');
    return;
  }
  if (!context.mounted) return;
  for (final x in esito!.file) {
    if (!context.mounted) return;
    await salvaOCondividi(context, x.nome, x.estensione, x.dati, mime: x.mime);
  }
  if (!context.mounted) return;
  avviso(context, esito!.messaggi.isEmpty ? '«${f.nome}» completata' : esito!.messaggi.join(' · '));
}

Future<void> conAvanzamentoSemplice(BuildContext context, String titolo, Future<void> Function(void Function(String) stato) lavoro) async {
  final testo = ValueNotifier<String>('');
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(titolo),
        content: SizedBox(
          width: 380,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const LinearProgressIndicator(),
            const SizedBox(height: 12),
            ValueListenableBuilder<String>(valueListenable: testo, builder: (_, v, __) => Text(v)),
          ]),
        ),
      ),
    ),
  );
  try {
    await lavoro((s) => testo.value = s);
  } finally {
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
  }
}

/// Esegue l'azione guidata su più file, uno dopo l'altro.
Future<void> eseguiInSerie(BuildContext context, Flusso f) async {
  final r = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: const ['pdf'], allowMultiple: true, dialogTitle: 'File da elaborare');
  final percorsi = r?.files.map((x) => x.path).whereType<String>().toList() ?? const [];
  if (percorsi.isEmpty || !context.mounted) return;
  String? pw;
  if (f.passi.any((x) => x.tipo == 'proteggi')) {
    pw = await _chiediPassword(context);
    if (pw == null || !context.mounted) return;
  }
  String? cartella;
  if (!_mobile) {
    cartella = await FilePicker.platform.getDirectoryPath(dialogTitle: 'Cartella in cui salvare i risultati', initialDirectory: p.dirname(percorsi.first));
    if (cartella == null || !context.mounted) return;
  }
  final rapporto = <(String, bool, String)>[];
  final prodotti = <String>[];
  var annullato = false;
  final stato = ValueNotifier<String>('');
  final fatto = ValueNotifier<double>(0);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text('${f.nome}: ${percorsi.length} file'),
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ValueListenableBuilder<double>(valueListenable: fatto, builder: (_, v, __) => LinearProgressIndicator(value: v)),
            const SizedBox(height: 12),
            ValueListenableBuilder<String>(valueListenable: stato, builder: (_, v, __) => Text(v, maxLines: 3)),
          ]),
        ),
        actions: [TextButton(onPressed: () => annullato = true, child: const Text('Interrompi'))],
      ),
    ),
  );
  final suffisso = ' - ${f.nome}';
  for (var i = 0; i < percorsi.length && !annullato; i++) {
    final sorgente = percorsi[i];
    final nome = p.basename(sorgente);
    fatto.value = i / percorsi.length;
    stato.value = nome;
    DocumentoAperto? doc;
    try {
      doc = await DocumentoAperto.apri(sorgente);
      final e = await applicaPassi(doc, f.passi, passwordProteggi: pw, annullato: () => annullato, stato: (s) => stato.value = '$nome\n$s');
      final base = p.basenameWithoutExtension(sorgente);
      if (f.producePdf) {
        final dati = byteFinali(doc, e);
        final dest = cartella != null ? _libero(p.join(cartella, '$base$suffisso.pdf')) : await Biblioteca.istanza.percorsoLibero('$base$suffisso.pdf');
        await File(dest).writeAsBytes(dati, flush: true);
        if (cartella == null) Biblioteca.istanza.registra(dest, titolo: '$base$suffisso', pagine: doc.pagine.length);
        prodotti.add(dest);
      }
      for (final x in e.file) {
        final dest = cartella != null ? _libero(p.join(cartella, x.nome)) : p.join(Directory.systemTemp.createTempSync('codex').path, x.nome);
        await File(dest).writeAsBytes(x.dati, flush: true);
        prodotti.add(dest);
      }
      rapporto.add((nome, true, e.messaggi.isEmpty ? 'Fatto' : e.messaggi.join(' · ')));
    } on PasswordRichiesta {
      rapporto.add((nome, false, 'Protetto da password: saltato'));
    } catch (err) {
      rapporto.add((nome, false, '$err'));
    } finally {
      await doc?.chiudi();
    }
  }
  if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(annullato ? 'Elaborazione interrotta' : 'Elaborazione completata'),
      content: SizedBox(
        width: 480,
        child: ListView(shrinkWrap: true, children: [
          for (final (n, ok, m) in rapporto)
            ListTile(
              dense: true,
              leading: Icon(ok ? Icons.check_circle_outline : Icons.error_outline, color: ok ? const Color(0xFF0F8A4F) : Theme.of(ctx).colorScheme.error),
              title: Text(n),
              subtitle: Text(m),
            ),
        ]),
      ),
      actions: [
        if (_mobile && prodotti.isNotEmpty)
          TextButton(
            onPressed: () => SharePlus.instance.share(ShareParams(files: [for (final x in prodotti) XFile(x)])),
            child: const Text('Condividi i risultati'),
          ),
        FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
      ],
    ),
  );
}

String _libero(String percorso) {
  if (!File(percorso).existsSync()) return percorso;
  final base = p.withoutExtension(percorso), est = p.extension(percorso);
  for (var k = 2;; k++) {
    final c = '$base ($k)$est';
    if (!File(c).existsSync()) return c;
  }
}

/// Sceglie un'azione guidata e la esegue sul documento aperto.
Future<void> scegliEdEseguiFlusso(BuildContext context, DocumentoAperto doc) async {
  final tutti = await Flussi.istanza.tutti();
  if (!context.mounted) return;
  final f = await showDialog<Flusso>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: const Text('Azioni guidate'),
      children: [
        for (final f in tutti)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, f),
            child: ListTile(contentPadding: EdgeInsets.zero, title: Text(f.nome), subtitle: Text(f.passi.map((x) => x.descrizione).join(' → '))),
          ),
        SimpleDialogOption(
          onPressed: () {
            Navigator.pop(ctx);
            Navigator.of(context).push(MaterialPageRoute(builder: (_) => const FlussiSchermata()));
          },
          child: const ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.tune), title: Text('Gestisci le azioni…')),
        ),
      ],
    ),
  );
  if (f == null || !context.mounted) return;
  await eseguiSulDocumento(context, doc, f);
}

class FlussiSchermata extends StatefulWidget {
  const FlussiSchermata({super.key});

  @override
  State<FlussiSchermata> createState() => _FlussiSchermataState();
}

class _FlussiSchermataState extends State<FlussiSchermata> {
  List<Flusso>? _tutti;

  @override
  void initState() {
    super.initState();
    _carica();
  }

  Future<void> _carica() async {
    final t = await Flussi.istanza.tutti();
    if (mounted) setState(() => _tutti = t);
  }

  Future<void> _modifica(Flusso? f, {bool copia = false}) async {
    final lavoro = f == null ? Flusso('Nuova azione', []) : (copia || f.predefinito ? f.copia(nome: copia || f.predefinito ? '${f.nome} (copia)' : f.nome) : f.copia());
    final r = await Navigator.of(context).push<Flusso>(MaterialPageRoute(builder: (_) => _EditorFlusso(flusso: lavoro)));
    if (r == null) return;
    final l = Flussi.istanza.personali;
    final i = (f != null && !f.predefinito && !copia) ? l.indexOf(f) : -1;
    if (i >= 0) {
      l[i] = r;
    } else {
      l.insert(0, r);
    }
    await Flussi.istanza.salva();
    await _carica();
  }

  @override
  Widget build(BuildContext context) {
    final t = _tutti;
    return Scaffold(
      appBar: AppBar(title: const Text('Azioni guidate')),
      floatingActionButton: FloatingActionButton.extended(onPressed: () => _modifica(null), icon: const Icon(Icons.add), label: const Text('Nuova azione')),
      body: t == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.only(bottom: 88), children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text('Sequenze di operazioni da eseguire in un colpo solo sul documento aperto o su tanti file insieme.'),
              ),
              for (final f in t)
                Card(
                  margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: ListTile(
                    leading: Icon(f.predefinito ? Icons.auto_awesome_outlined : Icons.playlist_play),
                    title: Text(f.nome),
                    subtitle: Text(f.passi.isEmpty ? 'Nessun passo' : f.passi.map((x) => x.descrizione).join(' → ')),
                    onTap: () => _modifica(f),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      FilledButton.tonalIcon(onPressed: f.passi.isEmpty ? null : () => eseguiInSerie(context, f), icon: const Icon(Icons.dynamic_feed, size: 18), label: const Text('Su più file…')),
                      PopupMenuButton<String>(
                        onSelected: (s) async {
                          if (s == 'modifica') await _modifica(f);
                          if (s == 'duplica') await _modifica(f, copia: true);
                          if (s == 'elimina') {
                            Flussi.istanza.personali.remove(f);
                            await Flussi.istanza.salva();
                            await _carica();
                          }
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(value: 'modifica', child: Text(f.predefinito ? 'Personalizza…' : 'Modifica…')),
                          const PopupMenuItem(value: 'duplica', child: Text('Duplica')),
                          if (!f.predefinito) const PopupMenuItem(value: 'elimina', child: Text('Elimina')),
                        ],
                      ),
                    ]),
                  ),
                ),
            ]),
    );
  }
}

class _EditorFlusso extends StatefulWidget {
  const _EditorFlusso({required this.flusso});
  final Flusso flusso;

  @override
  State<_EditorFlusso> createState() => _EditorFlussoState();
}

class _EditorFlussoState extends State<_EditorFlusso> {
  late final _nome = TextEditingController(text: widget.flusso.nome);
  late final List<Passo> _passi = widget.flusso.passi;

  Widget _parametri(Passo x) {
    final q = x.parametri;
    void agg(VoidCallback f) => setState(f);
    switch (x.tipo) {
      case 'ocr':
        final lingue = Set<String>.from((q['lingue'] as List? ?? const ['it-IT', 'en-US']).cast<String>());
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Tutte le pagine (anche quelle con testo)'), value: q['tutte'] == true, onChanged: (v) => agg(() => q['tutte'] = v)),
          Wrap(spacing: 6, children: [
            for (final e in const {'it-IT': 'Italiano', 'en-US': 'Inglese', 'fr-FR': 'Francese', 'de-DE': 'Tedesco', 'es-ES': 'Spagnolo'}.entries)
              FilterChip(
                label: Text(e.value),
                selected: lingue.contains(e.key),
                onSelected: (v) => agg(() {
                  v ? lingue.add(e.key) : lingue.remove(e.key);
                  q['lingue'] = lingue.toList();
                }),
              ),
          ]),
        ]);
      case 'riduci':
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Risoluzione massima: ${(q['dpi'] as num? ?? 150).round()} ppi'),
          Slider(value: (q['dpi'] as num? ?? 150).toDouble(), min: 72, max: 600, divisions: 88, onChanged: (v) => agg(() => q['dpi'] = v.round())),
          Text('Qualità: ${(q['qualita'] as num? ?? 75).round()}'),
          Slider(value: (q['qualita'] as num? ?? 75).toDouble(), min: 20, max: 100, divisions: 80, onChanged: (v) => agg(() => q['qualita'] = v.round())),
        ]);
      case 'appiattisci':
        return Row(children: [
          Expanded(child: CheckboxListTile(contentPadding: EdgeInsets.zero, title: const Text('Moduli'), value: q['moduli'] != false, onChanged: (v) => agg(() => q['moduli'] = v))),
          Expanded(child: CheckboxListTile(contentPadding: EdgeInsets.zero, title: const Text('Commenti'), value: q['commenti'] != false, onChanged: (v) => agg(() => q['commenti'] = v))),
        ]);
      case 'filigrana':
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextFormField(initialValue: q['testo'] as String? ?? '', decoration: const InputDecoration(labelText: 'Testo'), onChanged: (v) => q['testo'] = v),
          Text('Opacità: ${((q['opacita'] as num? ?? 0.2) * 100).round()}%'),
          Slider(value: (q['opacita'] as num? ?? 0.2).toDouble(), min: 0.05, max: 1, onChanged: (v) => agg(() => q['opacita'] = v)),
        ]);
      case 'numeri':
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextFormField(
            initialValue: q['formato'] as String? ?? '',
            decoration: const InputDecoration(labelText: 'Formato', helperText: '<<n>> = numero della pagina, <<N>> = totale, <<data>>, <<file>>'),
            onChanged: (v) => q['formato'] = v,
          ),
          DropdownButtonFormField<String>(
            initialValue: q['posizione'] as String? ?? 'sottoCentro',
            decoration: const InputDecoration(labelText: 'Posizione'),
            items: const [
              DropdownMenuItem(value: 'sottoCentro', child: Text('In basso al centro')),
              DropdownMenuItem(value: 'sottoDestra', child: Text('In basso a destra')),
              DropdownMenuItem(value: 'sottoSinistra', child: Text('In basso a sinistra')),
              DropdownMenuItem(value: 'sopraDestra', child: Text('In alto a destra')),
            ],
            onChanged: (v) => q['posizione'] = v,
          ),
        ]);
      case 'bates':
        return Row(children: [
          Expanded(child: TextFormField(initialValue: q['prefisso'] as String? ?? '', decoration: const InputDecoration(labelText: 'Prefisso'), onChanged: (v) => q['prefisso'] = v)),
          const SizedBox(width: 12),
          SizedBox(width: 90, child: TextFormField(initialValue: '${q['inizio'] ?? 1}', keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Inizio'), onChanged: (v) => q['inizio'] = int.tryParse(v) ?? 1)),
          const SizedBox(width: 12),
          SizedBox(width: 90, child: TextFormField(initialValue: '${q['cifre'] ?? 6}', keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Cifre'), onChanged: (v) => q['cifre'] = int.tryParse(v) ?? 6)),
        ]);
      case 'ruota':
        return DropdownButtonFormField<int>(
          initialValue: (q['gradi'] as num? ?? 90).round(),
          decoration: const InputDecoration(labelText: 'Rotazione'),
          items: const [
            DropdownMenuItem(value: 90, child: Text('90° a destra')),
            DropdownMenuItem(value: 180, child: Text('180°')),
            DropdownMenuItem(value: 270, child: Text('90° a sinistra')),
          ],
          onChanged: (v) => q['gradi'] = v,
        );
      case 'redigi':
        final modelli = Set<String>.from((q['modelli'] as List? ?? const []).cast<String>());
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 6, runSpacing: 4, children: [
            for (final k in modelliRedazione.keys)
              FilterChip(
                label: Text(k),
                selected: modelli.contains(k),
                onSelected: (v) => agg(() {
                  v ? modelli.add(k) : modelli.remove(k);
                  q['modelli'] = modelli.toList();
                }),
              ),
          ]),
          TextFormField(
            initialValue: (q['testi'] as List? ?? const []).join('\n'),
            minLines: 1,
            maxLines: 4,
            decoration: const InputDecoration(labelText: 'Altre parole o frasi (una per riga)'),
            onChanged: (v) => q['testi'] = v.split('\n').map((e) => e.trim()).where((e) => e.isNotEmpty).toList(),
          ),
        ]);
      case 'proteggi':
        return const Text('La password si chiede ogni volta che si esegue l\'azione (non viene conservata).');
      case 'proprieta':
        return TextFormField(initialValue: q['autore'] as String? ?? '', decoration: const InputDecoration(labelText: 'Autore'), onChanged: (v) => q['autore'] = v);
      case 'esporta':
        return DropdownButtonFormField<String>(
          initialValue: q['formato'] as String? ?? 'word',
          decoration: const InputDecoration(labelText: 'Formato'),
          items: const [
            DropdownMenuItem(value: 'word', child: Text('Word (.docx)')),
            DropdownMenuItem(value: 'excel', child: Text('Excel (.xlsx)')),
            DropdownMenuItem(value: 'rtf', child: Text('RTF')),
            DropdownMenuItem(value: 'html', child: Text('HTML')),
            DropdownMenuItem(value: 'markdown', child: Text('Markdown')),
            DropdownMenuItem(value: 'testo', child: Text('Testo semplice')),
          ],
          onChanged: (v) => q['formato'] = v,
        );
    }
    return const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Azione guidata'),
        actions: [
          TextButton(
            onPressed: () {
              widget.flusso.nome = _nome.text.trim().isEmpty ? 'Azione' : _nome.text.trim();
              Navigator.pop(context, Flusso(widget.flusso.nome, _passi));
            },
            child: const Text('Salva'),
          ),
        ],
      ),
      body: Column(children: [
        Padding(padding: const EdgeInsets.all(16), child: TextField(controller: _nome, decoration: const InputDecoration(labelText: 'Nome'))),
        Expanded(
          child: ReorderableListView(
            padding: const EdgeInsets.only(bottom: 80),
            onReorder: (a, b) => setState(() {
              if (b > a) b--;
              _passi.insert(b, _passi.removeAt(a));
            }),
            children: [
              for (var i = 0; i < _passi.length; i++)
                Card(
                  key: ObjectKey(_passi[i]),
                  margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 8, 12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        CircleAvatar(radius: 12, child: Text('${i + 1}', style: const TextStyle(fontSize: 12))),
                        const SizedBox(width: 12),
                        Expanded(child: Text(tipiPasso[_passi[i].tipo] ?? _passi[i].tipo, style: Theme.of(context).textTheme.titleSmall)),
                        IconButton(tooltip: 'Togli', icon: const Icon(Icons.close), onPressed: () => setState(() => _passi.removeAt(i))),
                        const SizedBox(width: 28),
                      ]),
                      _parametri(_passi[i]),
                    ]),
                  ),
                ),
            ],
          ),
        ),
      ]),
      floatingActionButton: PopupMenuButton<String>(
        tooltip: 'Aggiungi un passo',
        onSelected: (t) => setState(() => _passi.add(passoPredefinito(t))),
        itemBuilder: (_) => [for (final e in tipiPasso.entries) PopupMenuItem(value: e.key, child: Text(e.value))],
        child: IgnorePointer(child: FloatingActionButton.extended(heroTag: 'passo', onPressed: () {}, icon: const Icon(Icons.add), label: const Text('Aggiungi un passo'))),
      ),
    );
  }
}
