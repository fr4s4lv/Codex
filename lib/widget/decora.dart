import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../motore/annotazioni.dart' show Colore;
import '../motore/decorazioni.dart';
import '../servizi/immagini_app.dart';
import '../servizi/sessione.dart';
import 'dialoghi.dart';
import 'tavolozza.dart';

/// Menu «Decora» delle pagine: intestazioni, numeri, Bates, filigrana, sfondo.
class MenuDecora extends StatelessWidget {
  const MenuDecora({super.key, required this.doc});
  final DocumentoAperto doc;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: 'Intestazioni, numeri, filigrane',
      onSelected: (v) => switch (v) {
        'intestazione' => _intestazione(context, numeri: false),
        'numeri' => _intestazione(context, numeri: true),
        'bates' => _bates(context),
        'filigrana' => _filigrana(context),
        'sfondo' => _sfondo(context),
        _ => _togli(context, v.substring(6)),
      },
      itemBuilder: (_) => [
        const PopupMenuItem(value: 'intestazione', child: Text('Intestazione e piè di pagina…')),
        const PopupMenuItem(value: 'numeri', child: Text('Numeri di pagina…')),
        const PopupMenuItem(value: 'bates', child: Text('Numerazione Bates…')),
        const PopupMenuItem(value: 'filigrana', child: Text('Filigrana…')),
        const PopupMenuItem(value: 'sfondo', child: Text('Sfondo…')),
        const PopupMenuDivider(),
        for (final (k, n) in const [('Intestazione', 'intestazioni'), ('Numeri', 'numeri di pagina'), ('Bates', 'numeri Bates'), ('Filigrana', 'filigrane'), ('Sfondo', 'sfondi')])
          if (doc.pdf.haDecorazioni(k)) PopupMenuItem(value: 'togli:$k', child: Text('Togli $n')),
      ],
      child: const Padding(padding: EdgeInsets.symmetric(horizontal: 10, vertical: 8), child: Row(children: [Icon(Icons.format_paint_outlined, size: 20), SizedBox(width: 6), Text('Decora'), Icon(Icons.arrow_drop_down)])),
    );
  }

  Future<void> _togli(BuildContext context, String tipo) => doc.modifica('Togli', () => doc.pdf.togliDecorazioni(tipo));

  Future<void> _intestazione(BuildContext context, {required bool numeri}) async {
    final c = {
      for (final k in ['ss', 'sc', 'sd', 'gs', 'gc', 'gd']) k: TextEditingController(),
    };
    if (numeri) c['gc']!.text = 'Pagina <<n>> di <<N>>';
    var dimensione = 9.0;
    var colore = 0xFF000000;
    final da = TextEditingController(text: '1'), a = TextEditingController(text: '${doc.misure.length}'), inizio = TextEditingController(text: '1');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, agg) => AlertDialog(
          title: Text(numeri ? 'Numeri di pagina' : 'Intestazione e piè di pagina'),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Segnaposto: <<n>> numero di pagina, <<N>> totale, <<data>>, <<file>>, <<titolo>>', style: Theme.of(ctx).textTheme.bodySmall),
                const SizedBox(height: 10),
                if (!numeri) ...[
                  const Text('In alto'),
                  Row(children: [
                    for (final (k, n) in const [('ss', 'Sinistra'), ('sc', 'Centro'), ('sd', 'Destra')])
                      Expanded(child: Padding(padding: const EdgeInsets.all(4), child: TextField(controller: c[k], decoration: InputDecoration(labelText: n)))),
                  ]),
                  const SizedBox(height: 8),
                  const Text('In basso'),
                ],
                Row(children: [
                  for (final (k, n) in const [('gs', 'Sinistra'), ('gc', 'Centro'), ('gd', 'Destra')])
                    Expanded(child: Padding(padding: const EdgeInsets.all(4), child: TextField(controller: c[k], decoration: InputDecoration(labelText: n)))),
                ]),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(child: TextField(controller: da, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Dalla pagina'))),
                  const SizedBox(width: 8),
                  Expanded(child: TextField(controller: a, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Alla pagina'))),
                  const SizedBox(width: 8),
                  Expanded(child: TextField(controller: inizio, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Primo numero'))),
                ]),
                const SizedBox(height: 8),
                Row(children: [
                  Text('Dimensione ${dimensione.round()} pt'),
                  Expanded(child: Slider(value: dimensione, min: 6, max: 24, divisions: 18, onChanged: (v) => agg(() => dimensione = v))),
                  for (final col in const [0xFF000000, 0xFF555555, 0xFFB8342A, 0xFF1E6FD9])
                    InkWell(
                      onTap: () => agg(() => colore = col),
                      child: Container(margin: const EdgeInsets.all(3), width: 22, height: 22, decoration: BoxDecoration(color: Color(col), shape: BoxShape.circle, border: Border.all(color: col == colore ? Colors.amber : Colors.transparent, width: 3))),
                    ),
                ]),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Applica')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final h = Intestazione(
      sopraSinistra: c['ss']!.text,
      sopraCentro: c['sc']!.text,
      sopraDestra: c['sd']!.text,
      sottoSinistra: c['gs']!.text,
      sottoCentro: c['gc']!.text,
      sottoDestra: c['gd']!.text,
      dimensione: dimensione,
      colore: Colore.argb(colore),
      daPagina: int.tryParse(da.text) ?? 1,
      aPagina: int.tryParse(a.text) ?? 0,
      numeroIniziale: int.tryParse(inizio.text) ?? 1,
    );
    await doc.modifica(numeri ? 'Numeri di pagina' : 'Intestazione', () => doc.pdf.aggiungiIntestazioni(h, nomeFile: p.basename(doc.percorso), tipo: numeri ? 'Numeri' : 'Intestazione'));
  }

  Future<void> _bates(BuildContext context) async {
    final pre = TextEditingController(), suf = TextEditingController(), inizio = TextEditingController(text: '1'), cifre = TextEditingController(text: '6');
    var pos = PosizioneTesto.destra;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, agg) => AlertDialog(
          title: const Text('Numerazione Bates'),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Expanded(child: TextField(controller: pre, decoration: const InputDecoration(labelText: 'Prefisso'))),
                const SizedBox(width: 8),
                Expanded(child: TextField(controller: suf, decoration: const InputDecoration(labelText: 'Suffisso'))),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: TextField(controller: inizio, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Numero iniziale'))),
                const SizedBox(width: 8),
                Expanded(child: TextField(controller: cifre, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Cifre'))),
              ]),
              const SizedBox(height: 12),
              SegmentedButton<PosizioneTesto>(
                segments: const [
                  ButtonSegment(value: PosizioneTesto.sinistra, label: Text('Sinistra')),
                  ButtonSegment(value: PosizioneTesto.centro, label: Text('Centro')),
                  ButtonSegment(value: PosizioneTesto.destra, label: Text('Destra')),
                ],
                selected: {pos},
                onSelectionChanged: (s) => agg(() => pos = s.first),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Applica')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await doc.modifica('Bates', () => doc.pdf.aggiungiBates(prefisso: pre.text, suffisso: suf.text, inizio: int.tryParse(inizio.text) ?? 1, cifre: (int.tryParse(cifre.text) ?? 6).clamp(1, 12), posizione: pos));
  }

  Future<void> _filigrana(BuildContext context) async {
    final testo = TextEditingController(text: 'RISERVATO');
    var opacita = 0.25, rotazione = 45.0, sotto = false, colore = 0xFFB8342A;
    String? immagine;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, agg) => AlertDialog(
          title: const Text('Filigrana'),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(controller: testo, enabled: immagine == null, decoration: const InputDecoration(labelText: 'Testo')),
              const SizedBox(height: 8),
              Row(children: [
                TextButton.icon(
                  icon: const Icon(Icons.image_outlined),
                  label: Text(immagine == null ? 'Usa un\'immagine…' : p.basename(immagine!)),
                  onPressed: () async {
                    final r = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: estensioniImmagini);
                    agg(() => immagine = r?.files.single.path);
                  },
                ),
                if (immagine != null) IconButton(icon: const Icon(Icons.close), onPressed: () => agg(() => immagine = null)),
              ]),
              Text('Opacità ${(opacita * 100).round()}%'),
              Slider(value: opacita, min: 0.05, max: 1, onChanged: (v) => agg(() => opacita = v)),
              Text('Rotazione ${rotazione.round()}°'),
              Slider(value: rotazione, min: -90, max: 90, divisions: 36, onChanged: (v) => agg(() => rotazione = v)),
              Wrap(spacing: 6, children: [
                for (final c in coloriTavolozza.sublist(8))
                  InkWell(
                    onTap: () => agg(() => colore = c),
                    child: Container(width: 22, height: 22, decoration: BoxDecoration(color: Color(c), shape: BoxShape.circle, border: Border.all(color: c == colore ? Colors.amber : Colors.transparent, width: 3))),
                  ),
              ]),
              SwitchListTile(contentPadding: EdgeInsets.zero, value: sotto, onChanged: (v) => agg(() => sotto = v), title: const Text('Dietro il contenuto')),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Applica')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    ImmaginePronta? pi;
    if (immagine != null) {
      pi = await preparaImmagine(await File(immagine!).readAsBytes());
      if (pi == null) {
        if (context.mounted) avviso(context, 'Immagine non leggibile');
        return;
      }
    }
    await doc.modifica('Filigrana', () {
      final im = pi?.nel(doc.pdf);
      doc.pdf.aggiungiFiligrana(Filigrana(
        testo: im == null ? testo.text : null,
        immagine: im?.rif,
        proporzioneImmagine: im?.proporzione ?? 1,
        opacita: opacita,
        rotazione: rotazione,
        sotto: sotto,
        colore: Colore.argb(colore),
      ));
    });
  }

  Future<void> _sfondo(BuildContext context) async {
    var colore = 0xFFFFF8E1;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, agg) => AlertDialog(
          title: const Text('Sfondo delle pagine'),
          content: Wrap(spacing: 8, runSpacing: 8, children: [
            for (final c in const [0xFFFFF8E1, 0xFFFFF3E0, 0xFFE8F5E9, 0xFFE3F2FD, 0xFFF3E5F5, 0xFFFCE4EC, 0xFFF5F5F5, 0xFFFFFDE7, ...coloriTavolozza])
              InkWell(
                onTap: () => agg(() => colore = c),
                child: Container(width: 30, height: 30, decoration: BoxDecoration(color: Color(c), shape: BoxShape.circle, border: Border.all(color: c == colore ? Colors.black : Colors.black12, width: c == colore ? 2.5 : 1))),
              ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Applica')),
          ],
        ),
      ),
    );
    if (ok == true) await doc.modifica('Sfondo', () => doc.pdf.aggiungiSfondo(Colore.argb(colore)));
  }
}
