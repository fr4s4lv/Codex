import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../motore/esporta.dart' show codificaPng;
import '../servizi/biblioteca.dart';
import '../servizi/immagini_app.dart';
import 'dialoghi.dart';

// -----------------------------------------------------------------------------
// Archivio delle firme: quante se ne vuole, con nome, ordine e una predefinita per tipo.
// Ogni firma è una mappa: id, tipo (firma/iniziali), nome, predefinita, modificato, colore, spessore,
// proporzione e il disegno: «tratti» (disegnata) oppure «png» (scritta con un carattere o da una foto).

String _nuovoId() => '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${math.Random().nextInt(1 << 20).toRadixString(36)}';

/// Firme di un tipo, nell'ordine scelto, con la predefinita per prima.
List<Map<String, dynamic>> firmeDi(String tipo) {
  final imp = Impostazioni.istanza;
  var cambiato = false;
  final tutte = [
    for (final f in imp.firme.value)
      if (f['id'] == null) () {
        cambiato = true;
        return {...f, 'id': _nuovoId()};
      }() else f,
  ];
  if (cambiato) imp.firme.value = tutte;
  final l = tutte.where((f) => f['tipo'] == tipo).toList();
  final p = l.indexWhere((f) => f['predefinita'] == true);
  if (p > 0) l.insert(0, l.removeAt(p));
  return l;
}

void _aggiorna(Map<String, dynamic> f) {
  final imp = Impostazioni.istanza;
  imp.firme.value = [for (final x in imp.firme.value) x['id'] == f['id'] ? {...f, 'modificato': DateTime.now().toUtc().toIso8601String()} : x];
}

void _elimina(Map<String, dynamic> f) {
  final imp = Impostazioni.istanza;
  imp.firme.value = imp.firme.value.where((x) => x['id'] != f['id']).toList();
  // si ricorda l'eliminazione, così la sincronizzazione non la fa ricomparire dagli altri dispositivi
  final id = f['id'];
  if (id is String) imp.firmeEliminate.value = {...imp.firmeEliminate.value, id}.toList();
}

void _predefinita(Map<String, dynamic> f) {
  final imp = Impostazioni.istanza;
  final ora = DateTime.now().toUtc().toIso8601String();
  imp.firme.value = [
    for (final x in imp.firme.value)
      if (x['tipo'] == f['tipo']) {...x, 'predefinita': x['id'] == f['id'], 'modificato': ora} else x,
  ];
}

/// Nuovo ordine delle firme di un tipo (le altre restano dove sono).
void _riordina(String tipo, List<Map<String, dynamic>> ordine) {
  final imp = Impostazioni.istanza;
  final altre = imp.firme.value.where((f) => f['tipo'] != tipo).toList();
  imp.firme.value = [...ordine, ...altre];
}

Map<String, dynamic> _salvaNuova(Map<String, dynamic> f) {
  final n = {...f, 'id': _nuovoId(), 'modificato': DateTime.now().toUtc().toIso8601String()};
  final imp = Impostazioni.istanza;
  final prima = !imp.firme.value.any((x) => x['tipo'] == f['tipo']);
  if (prima) n['predefinita'] = true;
  imp.firme.value = [...imp.firme.value, n];
  return n;
}

String _nomePredefinito(String tipo) {
  final n = Impostazioni.istanza.firme.value.where((f) => f['tipo'] == tipo).length + 1;
  return tipo == 'firma' ? (n == 1 ? 'Firma' : 'Firma $n') : (n == 1 ? 'Iniziali' : 'Iniziali $n');
}

const coloriFirma = [0xFF10204A, 0xFF000000, 0xFF1565C0, 0xFF0B5D3B, 0xFFB71C1C, 0xFF5B2C83];

// -----------------------------------------------------------------------------
// Anteprima

/// Anteprima di una firma salvata (disegnata o in immagine).
class AnteprimaFirma extends StatelessWidget {
  const AnteprimaFirma(this.firma, {super.key, this.colore});
  final Map<String, dynamic> firma;
  final int? colore;

  @override
  Widget build(BuildContext context) {
    final col = Color(colore ?? (firma['colore'] as int?) ?? 0xFF10204A);
    final png = firma['png'] as String?;
    if (png != null) {
      final img = Image.memory(base64Decode(png), fit: BoxFit.contain, gaplessPlayback: true);
      return firma['ricolora'] == false ? img : ColorFiltered(colorFilter: ColorFilter.mode(col, BlendMode.srcIn), child: img);
    }
    return CustomPaint(
      painter: _PitturaFirma(_tratti(firma), col, proporzione: ((firma['proporzione'] as num?) ?? 3).toDouble(), spessore: ((firma['spessore'] as num?) ?? 1.6).toDouble()),
      size: Size.infinite,
    );
  }
}

List<List<Offset>> _tratti(Map<String, dynamic> f) => [
      for (final t in (f['tratti'] as List? ?? const [])) [for (final p in (t as List)) Offset(((p as List)[0] as num).toDouble(), (p[1] as num).toDouble())]
    ];

// -----------------------------------------------------------------------------
// Scelta

/// Sceglie una firma (o le iniziali) salvata, oppure ne crea una nuova. Colore e spessore si possono
/// cambiare per questa volta senza toccare la firma salvata.
Future<Map<String, dynamic>?> scegliFirma(BuildContext context, String tipo) async {
  if (firmeDi(tipo).isEmpty) return creaFirma(context, tipo);
  var filtro = '';
  int? colore;
  double? spessore;
  Map<String, dynamic> conScelte(Map<String, dynamic> f) => {
        ...f,
        if (colore != null) 'colore': colore,
        if (spessore != null) 'spessore': spessore,
      };
  return showDialog<Map<String, dynamic>>(
    context: context,
    builder: (ctx) => StatefulBuilder(builder: (ctx, agg) {
      final tutte = firmeDi(tipo);
      final elenco = filtro.isEmpty ? tutte : tutte.where((f) => (f['nome'] as String? ?? '').toLowerCase().contains(filtro)).toList();
      final larga = MediaQuery.sizeOf(ctx).width >= 700;
      Widget scheda(Map<String, dynamic> f, int i) {
        final predefinita = f['predefinita'] == true;
        return Card(
          key: ValueKey(f['id']),
          clipBehavior: Clip.antiAlias,
          margin: const EdgeInsets.symmetric(vertical: 5),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: predefinita ? Theme.of(ctx).colorScheme.primary : Theme.of(ctx).colorScheme.outlineVariant, width: predefinita ? 2 : 1),
          ),
          child: InkWell(
            onTap: () => Navigator.pop(ctx, conScelte(f)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    SizedBox(height: larga ? 96 : 76, width: double.infinity, child: ColoredBox(color: Colors.white, child: AnteprimaFirma(f, colore: colore))),
                    const SizedBox(height: 4),
                    Row(children: [
                      if (predefinita) Icon(Icons.star, size: 16, color: Theme.of(ctx).colorScheme.primary),
                      if (predefinita) const SizedBox(width: 4),
                      Expanded(child: Text(f['nome'] as String? ?? '', style: Theme.of(ctx).textTheme.labelLarge, overflow: TextOverflow.ellipsis)),
                    ]),
                  ]),
                ),
                PopupMenuButton<String>(
                  onSelected: (a) async {
                    switch (a) {
                      case 'rinomina':
                        final n = await chiediTesto(ctx, 'Nome della firma', 'Per riconoscerla nell\'elenco', iniziale: f['nome'] as String? ?? '', conferma: 'Salva');
                        if (n != null && n.trim().isNotEmpty) _aggiorna({...f, 'nome': n.trim()});
                      case 'predefinita':
                        _predefinita(f);
                      case 'colore':
                        if (colore != null) _aggiorna({...f, 'colore': colore});
                      case 'elimina':
                        if (ctx.mounted && await conferma(ctx, 'Eliminare la firma?', '«${f['nome'] ?? ''}» sarà eliminata da tutti i dispositivi sincronizzati.', conferma: 'Elimina', pericoloso: true)) _elimina(f);
                    }
                    agg(() {});
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'rinomina', child: Text('Rinomina…')),
                    if (!predefinita) const PopupMenuItem(value: 'predefinita', child: Text('Usa come predefinita')),
                    if (colore != null) const PopupMenuItem(value: 'colore', child: Text('Salva con il colore scelto')),
                    const PopupMenuItem(value: 'elimina', child: Text('Elimina')),
                  ],
                ),
                if (filtro.isEmpty) ReorderableDragStartListener(index: i, child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.drag_handle))),
              ]),
            ),
          ),
        );
      }

      return AlertDialog(
        title: Text(tipo == 'firma' ? 'Firme' : 'Iniziali'),
        content: SizedBox(
          width: larga ? 560 : 420,
          height: math.min(560, MediaQuery.sizeOf(ctx).height * 0.62),
          child: Column(children: [
            if (tutte.length > 5)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: TextField(decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Cerca per nome'), onChanged: (t) => agg(() => filtro = t.toLowerCase().trim())),
              ),
            Expanded(
              child: filtro.isEmpty
                  ? ReorderableListView.builder(
                      buildDefaultDragHandles: false,
                      itemCount: elenco.length,
                      onReorder: (a, b) {
                        if (b > a) b--;
                        final l = [...elenco];
                        l.insert(b, l.removeAt(a));
                        _riordina(tipo, l);
                        agg(() {});
                      },
                      itemBuilder: (_, i) => scheda(elenco[i], i),
                    )
                  : ListView(children: [for (var i = 0; i < elenco.length; i++) scheda(elenco[i], i)]),
            ),
            const Divider(),
            Row(children: [
              const Text('Colore'),
              const SizedBox(width: 8),
              for (final c in coloriFirma)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: InkWell(
                    onTap: () => agg(() => colore = colore == c ? null : c),
                    customBorder: const CircleBorder(),
                    child: Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(color: Color(c), shape: BoxShape.circle, border: Border.all(color: colore == c ? Colors.amber : Colors.transparent, width: 3)),
                    ),
                  ),
                ),
            ]),
            Row(children: [
              const Text('Spessore'),
              Expanded(child: Slider(value: spessore ?? 1.6, min: 0.6, max: 4, onChanged: (v) => agg(() => spessore = v))),
            ]),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          FilledButton.icon(
            icon: const Icon(Icons.add),
            onPressed: () async {
              final n = await creaFirma(ctx, tipo);
              if (n != null && ctx.mounted) Navigator.pop(ctx, conScelte(n));
            },
            label: Text(tipo == 'firma' ? 'Nuova firma' : 'Nuove iniziali'),
          ),
        ],
      );
    }),
  );
}

// -----------------------------------------------------------------------------
// Creazione

/// Nuova firma: disegnata, scritta con un carattere calligrafico o presa da una foto.
Future<Map<String, dynamic>?> creaFirma(BuildContext context, String tipo) async {
  final modo = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.gesture), title: const Text('Disegnare'), subtitle: const Text('Con il dito, la penna o il mouse'), onTap: () => Navigator.pop(ctx, 'disegna')),
        ListTile(leading: const Icon(Icons.keyboard_outlined), title: const Text('Scrivere'), subtitle: const Text('Con la tastiera, in un carattere calligrafico'), onTap: () => Navigator.pop(ctx, 'scrivi')),
        ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('Da foto o scansione'), subtitle: const Text('La firma su carta, con lo sfondo tolto'), onTap: () => Navigator.pop(ctx, 'foto')),
        const SizedBox(height: 8),
      ]),
    ),
  );
  if (modo == null || !context.mounted) return null;
  return switch (modo) { 'scrivi' => _scriviFirma(context, tipo), 'foto' => _fotoFirma(context, tipo), _ => _disegnaFirma(context, tipo) };
}

Widget _opzioniComuni(BuildContext ctx, TextEditingController nome, int colore, void Function(int) suColore, bool salva, void Function(bool) suSalva) => Column(children: [
      const SizedBox(height: 12),
      Row(children: [
        for (final c in coloriFirma)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: InkWell(
              onTap: () => suColore(c),
              customBorder: const CircleBorder(),
              child: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(color: Color(c), shape: BoxShape.circle, border: Border.all(color: c == colore ? Colors.amber : Colors.transparent, width: 3)),
              ),
            ),
          ),
      ]),
      CheckboxListTile(
        value: salva,
        onChanged: (v) => suSalva(v ?? true),
        title: const Text('Salvare per riutilizzarla'),
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
      ),
      if (salva) TextField(controller: nome, decoration: const InputDecoration(labelText: 'Nome')),
    ]);

Future<Map<String, dynamic>?> _disegnaFirma(BuildContext context, String tipo) {
  final tratti = <List<Offset>>[];
  var colore = 0xFF10204A;
  var spessore = 1.6;
  var salva = true;
  final nome = TextEditingController(text: _nomePredefinito(tipo));
  return showDialog<Map<String, dynamic>>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(builder: (ctx, aggiorna) {
      const proporzione = 3.0;
      return AlertDialog(
        title: Text(tipo == 'firma' ? 'Disegnare la firma' : 'Disegnare le iniziali'),
        content: SizedBox(
          width: 540,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              AspectRatio(
                aspectRatio: proporzione,
                child: LayoutBuilder(builder: (ctx, v) {
                  Offset norm(Offset p) => Offset((p.dx / v.maxWidth).clamp(0, 1), (p.dy / v.maxHeight).clamp(0, 1));
                  return Container(
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8), border: Border.all(color: Colors.black26)),
                    child: GestureDetector(
                      onPanStart: (d) => aggiorna(() => tratti.add([norm(d.localPosition)])),
                      onPanUpdate: (d) => aggiorna(() => tratti.last.add(norm(d.localPosition))),
                      child: CustomPaint(painter: _PitturaFirma(tratti, Color(colore), proporzione: proporzione, guida: true, spessore: spessore), size: Size.infinite),
                    ),
                  );
                }),
              ),
              Row(children: [
                const Text('Spessore'),
                Expanded(child: Slider(value: spessore, min: 0.6, max: 4, onChanged: (v) => aggiorna(() => spessore = v))),
                TextButton.icon(onPressed: () => aggiorna(tratti.clear), icon: const Icon(Icons.refresh), label: const Text('Cancella')),
              ]),
              _opzioniComuni(ctx, nome, colore, (c) => aggiorna(() => colore = c), salva, (s) => aggiorna(() => salva = s)),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          FilledButton(
            onPressed: tratti.isEmpty
                ? null
                : () {
                    // si ritaglia la firma attorno ai tratti
                    var x0 = 1.0, y0 = 1.0, x1 = 0.0, y1 = 0.0;
                    for (final t in tratti) {
                      for (final p in t) {
                        x0 = math.min(x0, p.dx);
                        y0 = math.min(y0, p.dy);
                        x1 = math.max(x1, p.dx);
                        y1 = math.max(y1, p.dy);
                      }
                    }
                    final w = math.max(0.02, x1 - x0) * proporzione, h = math.max(0.02, y1 - y0);
                    const m = 0.04;
                    var f = <String, dynamic>{
                      'tipo': tipo,
                      'nome': nome.text.trim().isEmpty ? _nomePredefinito(tipo) : nome.text.trim(),
                      'colore': colore,
                      'spessore': spessore,
                      'proporzione': (w + 2 * m) / (h + 2 * m),
                      'tratti': [
                        for (final t in tratti)
                          [for (final p in t) [((p.dx - x0) * proporzione + m) / (w + 2 * m), ((p.dy - y0) + m) / (h + 2 * m)]]
                      ],
                    };
                    if (salva) f = _salvaNuova(f);
                    Navigator.pop(ctx, f);
                  },
            child: const Text('Usa'),
          ),
        ],
      );
    }),
  );
}

// ---- firma scritta

final Map<String, String> _caratteriFirma = {}; // famiglia registrata → nome da mostrare
bool _caratteriCaricati = false;

/// Carica i caratteri calligrafici inclusi nell'app (cartella assets/caratteri_firma).
Future<Map<String, String>> caratteriFirma() async {
  if (_caratteriCaricati) return _caratteriFirma;
  _caratteriCaricati = true;
  try {
    final manifesto = await AssetManifest.loadFromAssetBundle(rootBundle);
    final file = manifesto.listAssets().where((a) => a.startsWith('assets/caratteri_firma/') && (a.endsWith('.ttf') || a.endsWith('.otf'))).toList()..sort();
    for (final a in file) {
      final base = a.split('/').last.split('.').first.split('[').first.replaceAll('-Regular', '');
      final mostrato = base.replaceAllMapped(RegExp(r'(?<=[a-z])(?=[A-Z])'), (_) => ' ');
      final famiglia = 'Firma_$base';
      final l = FontLoader(famiglia)..addFont(rootBundle.load(a));
      await l.load();
      _caratteriFirma[famiglia] = mostrato;
    }
  } catch (_) {}
  return _caratteriFirma;
}

/// Disegna [testo] nel carattere [famiglia] e restituisce un PNG con lo sfondo trasparente.
Future<(Uint8List, double)> _pngDaTesto(String testo, String famiglia, {bool inclinato = false}) async {
  final tp = TextPainter(
    text: TextSpan(text: testo, style: TextStyle(fontFamily: famiglia, fontSize: 180, color: Colors.black, fontStyle: inclinato ? FontStyle.italic : FontStyle.normal)),
    textDirection: TextDirection.ltr,
  )..layout();
  const m = 24.0;
  final w = (tp.width + 2 * m).ceil(), h = (tp.height + 2 * m).ceil();
  final reg = ui.PictureRecorder();
  tp.paint(Canvas(reg), const Offset(m, m));
  final img = await reg.endRecording().toImage(w, h);
  final rgba = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
  img.dispose();
  return _ritaglia(w, h, rgba);
}

/// Ritaglia attorno all'inchiostro e codifica in PNG (con l'alfa): (byte, proporzione).
(Uint8List, double) _ritaglia(int w, int h, Uint8List rgba) {
  var x0 = w, y0 = h, x1 = -1, y1 = -1;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      if (rgba[(y * w + x) * 4 + 3] > 16) {
        if (x < x0) x0 = x;
        if (x > x1) x1 = x;
        if (y < y0) y0 = y;
        if (y > y1) y1 = y;
      }
    }
  }
  if (x1 < 0) return (codificaPng(1, 1, Uint8List(4), 4), 1.0);
  const m = 8;
  x0 = math.max(0, x0 - m);
  y0 = math.max(0, y0 - m);
  x1 = math.min(w - 1, x1 + m);
  y1 = math.min(h - 1, y1 + m);
  final nw = x1 - x0 + 1, nh = y1 - y0 + 1;
  final out = Uint8List(nw * nh * 4);
  for (var y = 0; y < nh; y++) {
    out.setRange(y * nw * 4, (y + 1) * nw * 4, rgba, ((y + y0) * w + x0) * 4);
  }
  return (codificaPng(nw, nh, out, 4), nw / nh);
}

Future<Map<String, dynamic>?> _scriviFirma(BuildContext context, String tipo) async {
  final caratteri = await caratteriFirma();
  if (!context.mounted) return null;
  final testo = TextEditingController(text: tipo == 'firma' ? Impostazioni.istanza.autore.value : '');
  final nome = TextEditingController(text: _nomePredefinito(tipo));
  var famiglia = caratteri.keys.isEmpty ? '' : caratteri.keys.first;
  var colore = 0xFF10204A;
  var salva = true;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, agg) => AlertDialog(
        title: Text(tipo == 'firma' ? 'Scrivere la firma' : 'Scrivere le iniziali'),
        content: SizedBox(
          width: 540,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(controller: testo, autofocus: true, decoration: InputDecoration(labelText: tipo == 'firma' ? 'Nome e cognome' : 'Iniziali'), onChanged: (_) => agg(() {})),
              const SizedBox(height: 10),
              if (caratteri.isEmpty) const Text('Nessun carattere calligrafico disponibile: si usa il corsivo di sistema.'),
              for (final e in (caratteri.isEmpty ? {'': 'Corsivo'} : caratteri).entries)
                Card(
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: famiglia == e.key ? Theme.of(ctx).colorScheme.primary : Theme.of(ctx).colorScheme.outlineVariant, width: famiglia == e.key ? 2 : 1),
                  ),
                  color: Colors.white,
                  child: InkWell(
                    onTap: () => agg(() => famiglia = e.key),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      child: Row(children: [
                        Expanded(
                          child: Text(
                            testo.text.isEmpty ? 'Mario Rossi' : testo.text,
                            maxLines: 1,
                            overflow: TextOverflow.fade,
                            softWrap: false,
                            style: TextStyle(fontFamily: e.key.isEmpty ? null : e.key, fontSize: 34, color: Color(colore), fontStyle: e.key.isEmpty ? FontStyle.italic : null),
                          ),
                        ),
                        Text(e.value, style: Theme.of(ctx).textTheme.bodySmall?.copyWith(color: Colors.black54)),
                      ]),
                    ),
                  ),
                ),
              _opzioniComuni(ctx, nome, colore, (c) => agg(() => colore = c), salva, (s) => agg(() => salva = s)),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          FilledButton(onPressed: () => testo.text.trim().isEmpty ? null : Navigator.pop(ctx, true), child: const Text('Usa')),
        ],
      ),
    ),
  );
  if (ok != true) return null;
  final (png, proporzione) = await _pngDaTesto(testo.text.trim(), famiglia, inclinato: famiglia.isEmpty);
  var f = <String, dynamic>{
    'tipo': tipo,
    'nome': nome.text.trim().isEmpty ? _nomePredefinito(tipo) : nome.text.trim(),
    'colore': colore,
    'proporzione': proporzione,
    'png': base64Encode(png),
    'ricolora': true,
  };
  if (salva) f = _salvaNuova(f);
  return f;
}

// ---- firma da foto

/// Inchiostro separato dalla carta: la soglia si calcola sull'immagine (metodo di Otsu) e i bordi restano morbidi.
(Uint8List, double) _inchiostro(int w, int h, Uint8List rgba) {
  final lum = Uint8List(w * h);
  final istogramma = List<int>.filled(256, 0);
  for (var i = 0; i < w * h; i++) {
    final l = (0.299 * rgba[i * 4] + 0.587 * rgba[i * 4 + 1] + 0.114 * rgba[i * 4 + 2]).round();
    lum[i] = l;
    istogramma[l]++;
  }
  // soglia di Otsu
  final totale = w * h;
  var somma = 0.0;
  for (var t = 0; t < 256; t++) {
    somma += t * istogramma[t];
  }
  var sommaB = 0.0, pesoB = 0, migliore = 0.0, soglia = 128;
  for (var t = 0; t < 256; t++) {
    pesoB += istogramma[t];
    if (pesoB == 0) continue;
    final pesoF = totale - pesoB;
    if (pesoF == 0) break;
    sommaB += t * istogramma[t];
    final mB = sommaB / pesoB, mF = (somma - sommaB) / pesoF;
    final v = pesoB * pesoF * (mB - mF) * (mB - mF);
    if (v > migliore) {
      migliore = v;
      soglia = t;
    }
  }
  final out = Uint8List(w * h * 4);
  final basso = math.max(0, soglia - 40), alto = math.min(255, soglia + 12);
  for (var i = 0; i < w * h; i++) {
    final l = lum[i];
    final a = l <= basso ? 255 : (l >= alto ? 0 : (255 * (alto - l) / (alto - basso)).round());
    out[i * 4] = rgba[i * 4];
    out[i * 4 + 1] = rgba[i * 4 + 1];
    out[i * 4 + 2] = rgba[i * 4 + 2];
    out[i * 4 + 3] = a;
  }
  return _ritaglia(w, h, out);
}

Future<Map<String, dynamic>?> _fotoFirma(BuildContext context, String tipo) async {
  final r = await FilePicker.platform.pickFiles(type: FileType.image, withData: true, dialogTitle: 'Foto della firma');
  final f0 = r?.files.firstOrNull;
  if (f0 == null || !context.mounted) return null;
  final dati = f0.bytes;
  if (dati == null) return null;
  final dec = await rgbaDa(dati, latoMassimo: 1800);
  if (dec == null) {
    if (context.mounted) avviso(context, 'Immagine non leggibile');
    return null;
  }
  final (png, proporzione) = _inchiostro(dec.$1, dec.$2, dec.$3);
  if (!context.mounted) return null;
  final nome = TextEditingController(text: _nomePredefinito(tipo));
  var colore = 0xFF10204A;
  var ricolora = true;
  var salva = true;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, agg) {
        final anteprima = {'png': base64Encode(png), 'ricolora': ricolora, 'colore': colore};
        return AlertDialog(
          title: const Text('Firma dalla foto'),
          content: SizedBox(
            width: 540,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  height: 150,
                  width: double.infinity,
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8), border: Border.all(color: Colors.black26)),
                  padding: const EdgeInsets.all(8),
                  child: AnteprimaFirma(anteprima),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Colore uniforme'),
                  subtitle: const Text('Altrimenti resta il colore dell\'inchiostro della foto'),
                  value: ricolora,
                  onChanged: (v) => agg(() => ricolora = v),
                ),
                _opzioniComuni(ctx, nome, colore, (c) => agg(() => colore = c), salva, (s) => agg(() => salva = s)),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Usa')),
          ],
        );
      },
    ),
  );
  if (ok != true) return null;
  var f = <String, dynamic>{
    'tipo': tipo,
    'nome': nome.text.trim().isEmpty ? _nomePredefinito(tipo) : nome.text.trim(),
    'colore': colore,
    'proporzione': proporzione,
    'png': base64Encode(png),
    'ricolora': ricolora,
  };
  if (salva) f = _salvaNuova(f);
  return f;
}

/// Pixel della firma in immagine, già con il colore scelto (se va ricolorata): PNG pronto per il PDF.
Future<Uint8List> pngFirmaColorata(Map<String, dynamic> f) async {
  final dati = base64Decode(f['png'] as String);
  if (f['ricolora'] == false) return dati;
  final dec = await rgbaDa(dati, latoMassimo: 1 << 14);
  if (dec == null) return dati;
  final (w, h, px) = dec;
  final c = (f['colore'] as int?) ?? 0xFF10204A;
  final r = (c >> 16) & 0xFF, g = (c >> 8) & 0xFF, b = c & 0xFF;
  for (var i = 0; i < w * h; i++) {
    px[i * 4] = r;
    px[i * 4 + 1] = g;
    px[i * 4 + 2] = b;
  }
  return codificaPng(w, h, px, 4);
}

class _PitturaFirma extends CustomPainter {
  _PitturaFirma(this.tratti, this.colore, {required this.proporzione, this.guida = false, this.spessore = 1.6});
  final List<List<Offset>> tratti;
  final Color colore;
  final double proporzione;
  final bool guida;
  final double spessore;

  @override
  void paint(Canvas canvas, Size size) {
    if (guida) {
      final y = size.height * 0.75;
      canvas.drawLine(Offset(size.width * 0.06, y), Offset(size.width * 0.94, y), Paint()
        ..color = Colors.black26
        ..strokeWidth = 1);
    }
    // si mantengono le proporzioni della firma dentro il riquadro
    var w = size.width, h = size.width / proporzione;
    if (h > size.height) {
      h = size.height;
      w = h * proporzione;
    }
    final ox = (size.width - w) / 2, oy = (size.height - h) / 2;
    final p = Paint()
      ..color = colore
      ..style = PaintingStyle.stroke
      ..strokeWidth = spessore * (guida ? 1.6 : 1.25)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final t in tratti) {
      if (t.isEmpty) continue;
      final path = Path()..moveTo(ox + t.first.dx * w, oy + t.first.dy * h);
      for (final q in t.skip(1)) {
        path.lineTo(ox + q.dx * w, oy + q.dy * h);
      }
      if (t.length == 1) path.lineTo(ox + t.first.dx * w + 0.1, oy + t.first.dy * h);
      canvas.drawPath(path, p);
    }
  }

  @override
  bool shouldRepaint(covariant _PitturaFirma o) => true;
}
