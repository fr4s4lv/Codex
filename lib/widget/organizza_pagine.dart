import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../motore.dart';
import '../motore/copia.dart';
import '../motore/impaginatore.dart';
import '../servizi/biblioteca.dart';
import '../servizi/disegno.dart';
import '../servizi/immagini_app.dart';
import '../servizi/sessione.dart';
import 'decora.dart';
import 'dialoghi.dart';

/// Organizza pagine: miniature con selezione multipla, trascinamento per riordinare e tutte le operazioni sulle pagine.
class OrganizzaPagine extends StatefulWidget {
  const OrganizzaPagine({super.key, required this.doc, required this.disegnatore, required this.suApri});
  final DocumentoAperto doc;
  final Disegnatore disegnatore;
  final void Function(int pagina) suApri;

  @override
  State<OrganizzaPagine> createState() => _OrganizzaPagineState();
}

class _OrganizzaPagineState extends State<OrganizzaPagine> {
  final Set<int> _sel = {};
  int? _ancora;
  double _lato = 150;
  int? _bersaglio; // posizione di inserimento durante il trascinamento

  DocumentoAperto get doc => widget.doc;

  @override
  void initState() {
    super.initState();
    doc.addListener(_aggiorna);
    widget.disegnatore.addListener(_aggiorna);
  }

  @override
  void dispose() {
    doc.removeListener(_aggiorna);
    widget.disegnatore.removeListener(_aggiorna);
    super.dispose();
  }

  void _aggiorna() {
    if (!mounted) return;
    _sel.removeWhere((i) => i >= doc.misure.length);
    setState(() {});
  }

  List<int> get _scelte => _sel.isEmpty ? [for (var i = 0; i < doc.misure.length; i++) i] : (_sel.toList()..sort());

  void _tocca(int i) {
    final k = HardwareKeyboard.instance;
    setState(() {
      if (k.isShiftPressed && _ancora != null) {
        for (var j = math.min(_ancora!, i); j <= math.max(_ancora!, i); j++) {
          _sel.add(j);
        }
      } else if (k.isControlPressed || k.isMetaPressed || Platform.isIOS || Platform.isAndroid || _sel.isNotEmpty) {
        _sel.contains(i) ? _sel.remove(i) : _sel.add(i);
        _ancora = i;
      } else {
        _sel
          ..clear()
          ..add(i);
        _ancora = i;
      }
    });
  }

  Future<void> _sposta(List<int> pagine, int destinazione) async {
    final n = doc.misure.length;
    final resto = [for (var i = 0; i < n; i++) if (!pagine.contains(i)) i];
    final primaDest = [for (final i in pagine) if (i < destinazione) i].length;
    final pos = (destinazione - primaDest).clamp(0, resto.length);
    final ordine = [...resto.sublist(0, pos), ...pagine, ...resto.sublist(pos)];
    if (List.generate(n, (i) => i).join(',') == ordine.join(',')) return;
    await doc.modifica('Sposta pagine', () => doc.pdf.riordinaPagine(ordine));
    setState(() {
      _sel
        ..clear()
        ..addAll([for (var k = 0; k < pagine.length; k++) pos + k]);
    });
  }

  Future<void> _ruota(int gradi) async {
    await doc.modifica('Ruota pagine', () => doc.pdf.ruotaPagine(_scelte, gradi));
  }

  Future<void> _elimina() async {
    final s = _scelte;
    if (s.length >= doc.misure.length) {
      avviso(context, 'Un PDF deve avere almeno una pagina.');
      return;
    }
    if (!await conferma(context, 'Eliminare ${s.length == 1 ? 'la pagina' : '${s.length} pagine'}?', 'Si può annullare con Annulla.', conferma: 'Elimina', pericoloso: true)) return;
    await doc.modifica('Elimina pagine', () => doc.pdf.eliminaPagine(s));
    setState(_sel.clear);
  }

  Future<void> _duplica() async {
    await doc.modifica('Duplica pagine', () => doc.pdf.duplicaPagine(_scelte));
  }

  Future<void> _estrai() async {
    final s = _scelte;
    var elimina = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, agg) => AlertDialog(
          title: const Text('Estrai pagine'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${s.length == 1 ? 'Una pagina' : '${s.length} pagine'} in un nuovo PDF.'),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: elimina,
              onChanged: (v) => agg(() => elimina = v ?? false),
              title: const Text('Eliminarle da questo documento'),
              controlAffinity: ListTileControlAffinity.leading,
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Estrai')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final nome = '${p.basenameWithoutExtension(doc.percorso)} (pagine ${_descrivi(s)}).pdf';
    final dest = await sceltaSalvataggio(context, nome);
    if (dest == null) return;
    final nuovo = doc.pdf.estraiPagine(s);
    await File(dest).writeAsBytes(nuovo.salvaCompleto(), flush: true);
    Biblioteca.istanza.registra(dest, pagine: s.length);
    if (elimina && s.length < doc.misure.length) {
      await doc.modifica('Estrai pagine', () => doc.pdf.eliminaPagine(s));
      setState(_sel.clear);
    }
    if (mounted) avviso(context, 'Creato ${p.basename(dest)}');
  }

  String _descrivi(List<int> s) {
    final parti = <String>[];
    var i = 0;
    while (i < s.length) {
      var j = i;
      while (j + 1 < s.length && s[j + 1] == s[j] + 1) {
        j++;
      }
      parti.add(i == j ? '${s[i] + 1}' : '${s[i] + 1}-${s[j] + 1}');
      i = j + 1;
    }
    return parti.join(', ');
  }

  int get _dopoSelezione => _sel.isEmpty ? doc.misure.length : (_sel.reduce(math.max) + 1);

  Future<void> _inserisciVuota() async {
    final m = doc.misure.isEmpty ? const Size(595.28, 841.89) : doc.misure[_sel.isEmpty ? doc.misure.length - 1 : _sel.reduce(math.max)];
    final pos = _dopoSelezione;
    await doc.modifica('Pagina vuota', () => doc.pdf.inserisciPaginaVuota(pos, larghezza: m.width, altezza: m.height));
    setState(() => _sel
      ..clear()
      ..add(pos));
  }

  Future<PdfDocumento?> _scegliPdf(String titolo) async {
    final r = await FilePicker.platform.pickFiles(dialogTitle: titolo, type: FileType.custom, allowedExtensions: const ['pdf']);
    final f = r?.files.single.path;
    if (f == null || !mounted) return null;
    var password = '';
    while (true) {
      try {
        return PdfDocumento.apri(await File(f).readAsBytes(), password: password);
      } on PasswordRichiesta catch (e) {
        if (!mounted) return null;
        final pw = await chiediTesto(context, 'Documento protetto', 'Password', segreto: true, errore: e.errata ? 'Password errata' : null);
        if (pw == null) return null;
        password = pw;
      }
    }
  }

  Future<void> _inserisciDaPdf() async {
    final altro = await _scegliPdf('Inserisci pagine da un PDF');
    if (altro == null || !mounted) return;
    final n = altro.pagine().length;
    final intervallo = await chiediTesto(context, 'Pagine da inserire ($n in tutto)', 'Es. 1-3, 5 (vuoto = tutte)', conferma: 'Inserisci');
    if (intervallo == null) return;
    final indici = intervallo.trim().isEmpty ? [for (var i = 0; i < n; i++) i] : pagineDaTesto(intervallo, n);
    if (indici.isEmpty) return;
    final pos = _dopoSelezione;
    await doc.modifica('Inserisci pagine', () => doc.pdf.inserisciDa(altro, indici, pos));
    setState(() => _sel
      ..clear()
      ..addAll([for (var k = 0; k < indici.length; k++) pos + k]));
  }

  Future<void> _inserisciImmagini() async {
    final r = await FilePicker.platform.pickFiles(dialogTitle: 'Inserisci immagini', type: FileType.custom, allowedExtensions: estensioniImmagini, allowMultiple: true);
    if (r == null) return;
    final pronte = <ImmaginePronta>[];
    for (final f in r.files) {
      if (f.path == null) continue;
      final pi = await preparaImmagine(await File(f.path!).readAsBytes());
      if (pi != null) pronte.add(pi);
    }
    if (pronte.isEmpty) return;
    final m = doc.misure.isEmpty ? const Size(595.28, 841.89) : doc.misure[_sel.isEmpty ? doc.misure.length - 1 : _sel.reduce(math.max)];
    final pos = _dopoSelezione;
    await doc.modifica('Inserisci immagini', () {
      for (var k = 0; k < pronte.length; k++) {
        final im = pronte[k].nel(doc.pdf);
        if (im == null) continue;
        // orientamento della pagina come quello dell'immagine
        final orizzontale = im.larghezza > im.altezza;
        final w = orizzontale ? math.max(m.width, m.height) : math.min(m.width, m.height);
        final h = orizzontale ? math.min(m.width, m.height) : math.max(m.width, m.height);
        paginaImmagine(doc.pdf, im, larghezza: w, altezza: h, margine: 18);
        // la pagina creata in fondo va spostata nella posizione scelta
        final n = doc.pdf.pagine().length;
        final ordine = [for (var i = 0; i < n - 1; i++) i]..insert(pos + k, n - 1);
        doc.pdf.riordinaPagine(ordine);
      }
    });
  }

  Future<void> _sostituisci() async {
    final s = _scelte;
    final altro = await _scegliPdf('Sostituisci con le pagine di un PDF');
    if (altro == null || !mounted) return;
    final n = altro.pagine().length;
    final intervallo = await chiediTesto(context, 'Pagine da usare (${s.length} da sostituire, $n disponibili)', 'Es. 1-${s.length}', iniziale: '1-${math.min(n, s.length)}', conferma: 'Sostituisci');
    if (intervallo == null) return;
    final indici = pagineDaTesto(intervallo, n);
    if (indici.isEmpty) return;
    await doc.modifica('Sostituisci pagine', () {
      doc.pdf.eliminaPagine(s);
      doc.pdf.inserisciDa(altro, indici, s.first.clamp(0, doc.pdf.pagine().length));
    });
  }

  Future<void> _ritaglia() async {
    final c = [TextEditingController(text: '10'), TextEditingController(text: '10'), TextEditingController(text: '10'), TextEditingController(text: '10')];
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ritaglia pagine'),
        content: SizedBox(
          width: 360,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_sel.isEmpty ? 'Margini da togliere a tutte le pagine (mm).' : 'Margini da togliere alle pagine scelte (mm).'),
            const SizedBox(height: 12),
            for (final (i, n) in [(0, 'Sopra'), (1, 'Sotto'), (2, 'Sinistra'), (3, 'Destra')])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: TextField(controller: c[i], keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: n, suffixText: 'mm')),
              ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Ritaglia')),
        ],
      ),
    );
    if (ok != true) return;
    double mm(int i) => (double.tryParse(c[i].text.replaceAll(',', '.')) ?? 0) * 72 / 25.4;
    final su = mm(0), giu = mm(1), sx = mm(2), dx = mm(3);
    await doc.modifica('Ritaglia pagine', () => doc.pdf.ritagliaPagine(_scelte, (pg) {
          final r = pg.cropBox;
          // i margini si intendono sulla pagina come si vede (con la rotazione)
          final (a, b, l, d) = switch (pg.rotazione) { 90 => (sx, dx, giu, su), 180 => (giu, su, dx, sx), 270 => (dx, sx, su, giu), _ => (su, giu, sx, dx) };
          return Rettangolo(r.x0 + l, r.y0 + b, r.x1 - d, r.y1 - a);
        }));
  }

  Future<void> _dividi() async {
    final n = doc.misure.length;
    var modo = 'ogni';
    final campo = TextEditingController(text: '1');
    final segnalibri = doc.pdf.segnalibri().where((s) => s.destinazione != null).toList();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, agg) => AlertDialog(
          title: const Text('Dividi il documento'),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              RadioListTile(value: 'ogni', groupValue: modo, onChanged: (v) => agg(() => modo = v!), title: const Text('Ogni tot pagine'), contentPadding: EdgeInsets.zero),
              RadioListTile(value: 'intervalli', groupValue: modo, onChanged: (v) => agg(() => modo = v!), title: const Text('Intervalli personalizzati'), subtitle: const Text('Es. 1-3; 4-10; 11-'), contentPadding: EdgeInsets.zero),
              if (segnalibri.isNotEmpty)
                RadioListTile(value: 'segnalibri', groupValue: modo, onChanged: (v) => agg(() => modo = v!), title: Text('Ai segnalibri principali (${segnalibri.length})'), contentPadding: EdgeInsets.zero),
              if (modo != 'segnalibri')
                TextField(controller: campo, decoration: InputDecoration(labelText: modo == 'ogni' ? 'Pagine per file' : 'Intervalli (separati da ;)')),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Dividi')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    List<List<int>> gruppi;
    List<String>? nomi;
    switch (modo) {
      case 'ogni':
        gruppi = gruppiOgniN(n, math.max(1, int.tryParse(campo.text.trim()) ?? 1));
      case 'intervalli':
        gruppi = [for (final parte in campo.text.split(';')) pagineDaTesto(parte, n)].where((g) => g.isNotEmpty).toList();
      default:
        final inizi = [for (final s in segnalibri) s.destinazione!.pagina]..sort();
        gruppi = [];
        nomi = [];
        final ordinati = List.of(segnalibri)..sort((a, b) => a.destinazione!.pagina.compareTo(b.destinazione!.pagina));
        for (var k = 0; k < ordinati.length; k++) {
          final a = ordinati[k].destinazione!.pagina;
          final b = k + 1 < ordinati.length ? ordinati[k + 1].destinazione!.pagina : n;
          if (b > a) {
            gruppi.add([for (var i = a; i < b; i++) i]);
            nomi.add(ordinati[k].titolo.replaceAll(RegExp(r'[\\/:*?"<>|]'), '').trim());
          }
        }
        if (inizi.isNotEmpty && inizi.first > 0) {
          gruppi.insert(0, [for (var i = 0; i < inizi.first; i++) i]);
          nomi.insert(0, 'inizio');
        }
    }
    if (gruppi.length < 2) {
      avviso(context, 'Con queste impostazioni il documento resta in un solo file.');
      return;
    }
    String? cartella;
    if (Platform.isIOS || Platform.isAndroid) {
      cartella = Biblioteca.istanza.cartellaDocumenti.path;
    } else {
      cartella = await FilePicker.platform.getDirectoryPath(dialogTitle: 'Cartella in cui salvare le parti');
    }
    if (cartella == null) return;
    final base = p.basenameWithoutExtension(doc.percorso);
    for (var k = 0; k < gruppi.length; k++) {
      final parte = doc.pdf.estraiPagine(gruppi[k]);
      var nome = nomi != null && k < nomi.length && nomi[k].isNotEmpty ? '$base - ${nomi[k]}' : '$base (parte ${k + 1})';
      var dest = p.join(cartella, '$nome.pdf');
      var i = 2;
      while (File(dest).existsSync()) {
        dest = p.join(cartella, '$nome $i.pdf');
        i++;
      }
      await File(dest).writeAsBytes(parte.salvaCompleto(), flush: true);
      Biblioteca.istanza.registra(dest, pagine: gruppi[k].length);
    }
    if (mounted) avviso(context, 'Creati ${gruppi.length} file.');
  }

  Widget _azione(IconData i, String t, VoidCallback? f) => Tooltip(
        message: t,
        child: TextButton.icon(onPressed: f, icon: Icon(i, size: 20), label: Text(t)),
      );

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final n = doc.misure.length;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final barra = Material(
      color: tema.colorScheme.surface,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(children: [
          Text(_sel.isEmpty ? '$n pagine' : '${_sel.length} di $n', style: tema.textTheme.titleSmall),
          const SizedBox(width: 8),
          TextButton(onPressed: () => setState(() => _sel.length == n ? _sel.clear() : _sel.addAll(List.generate(n, (i) => i))), child: Text(_sel.length == n ? 'Nessuna' : 'Tutte')),
          const VerticalDivider(),
          _azione(Icons.rotate_left, 'Ruota a sinistra', () => _ruota(-90)),
          _azione(Icons.rotate_right, 'Ruota a destra', () => _ruota(90)),
          _azione(Icons.delete_outline, 'Elimina', _elimina),
          _azione(Icons.copy_all_outlined, 'Duplica', _duplica),
          _azione(Icons.file_upload_outlined, 'Estrai', _estrai),
          PopupMenuButton<String>(
            tooltip: 'Inserisci',
            onSelected: (v) => switch (v) { 'vuota' => _inserisciVuota(), 'pdf' => _inserisciDaPdf(), _ => _inserisciImmagini() },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'vuota', child: Text('Pagina vuota')),
              PopupMenuItem(value: 'pdf', child: Text('Pagine da un altro PDF…')),
              PopupMenuItem(value: 'immagini', child: Text('Immagini…')),
            ],
            child: const Padding(padding: EdgeInsets.symmetric(horizontal: 10, vertical: 8), child: Row(children: [Icon(Icons.add, size: 20), SizedBox(width: 6), Text('Inserisci'), Icon(Icons.arrow_drop_down)])),
          ),
          _azione(Icons.find_replace, 'Sostituisci', _sostituisci),
          _azione(Icons.crop, 'Ritaglia', _ritaglia),
          _azione(Icons.call_split, 'Dividi', _dividi),
          MenuDecora(doc: doc),
          const SizedBox(width: 12),
          const Icon(Icons.photo_size_select_small, size: 18),
          SizedBox(width: 120, child: Slider(value: _lato, min: 90, max: 320, onChanged: (v) => setState(() => _lato = v))),
        ]),
      ),
    );
    final griglia = GridView.builder(
      padding: const EdgeInsets.all(16),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: _lato + 28, mainAxisSpacing: 14, crossAxisSpacing: 14, childAspectRatio: 0.72),
      itemCount: n,
      itemBuilder: (context, i) {
        final m = doc.misure[i];
        final k = widget.disegnatore.chiaveMiniatura(i, _lato * dpr);
        widget.disegnatore.chiedi(k, utile: () => mounted, priorita: 2);
        final img = widget.disegnatore.immagine(k) ?? widget.disegnatore.immagineVecchia(i, k.livello, -1, -1);
        final scelta = _sel.contains(i);
        final miniatura = AspectRatio(
          aspectRatio: m.width / math.max(1, m.height),
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: scelta ? tema.colorScheme.primary : tema.colorScheme.outline, width: scelta ? 3 : 1),
              boxShadow: const [BoxShadow(color: Color(0x26000000), blurRadius: 6, offset: Offset(0, 2))],
            ),
            child: img == null ? null : RawImage(image: img, fit: BoxFit.fill),
          ),
        );
        final trascinate = scelta ? (_sel.toList()..sort()) : [i];
        final cella = DragTarget<List<int>>(
          onWillAcceptWithDetails: (d) {
            setState(() => _bersaglio = i);
            return true;
          },
          onLeave: (_) => setState(() => _bersaglio = null),
          onAcceptWithDetails: (d) {
            final box = context.findRenderObject() as RenderBox?;
            final locale = box?.globalToLocal(d.offset);
            final dopo = locale != null && box != null && locale.dx > box.size.width / 2;
            setState(() => _bersaglio = null);
            _sposta(d.data, dopo ? i + 1 : i);
          },
          builder: (context, candidati, _) => Stack(children: [
            Column(children: [
              Expanded(child: Center(child: miniatura)),
              const SizedBox(height: 6),
              Text(doc.etichette[i], style: tema.textTheme.bodySmall?.copyWith(fontWeight: scelta ? FontWeight.w700 : null)),
            ]),
            if (_bersaglio == i && candidati.isNotEmpty)
              Positioned(left: 0, top: 0, bottom: 20, child: Container(width: 4, color: tema.colorScheme.primary)),
          ]),
        );
        final trascinabile = (Platform.isIOS || Platform.isAndroid)
            ? LongPressDraggable<List<int>>(
                data: trascinate,
                feedback: _Trascinato(miniatura: SizedBox(width: _lato * 0.7, child: miniatura), numero: trascinate.length),
                childWhenDragging: Opacity(opacity: 0.35, child: cella),
                child: cella,
              )
            : Draggable<List<int>>(
                data: trascinate,
                feedback: _Trascinato(miniatura: SizedBox(width: _lato * 0.7, child: miniatura), numero: trascinate.length),
                childWhenDragging: Opacity(opacity: 0.35, child: cella),
                child: cella,
              );
        return GestureDetector(
          onTap: () => _tocca(i),
          onDoubleTap: () => widget.suApri(i),
          child: trascinabile,
        );
      },
    );
    return Column(children: [barra, const Divider(height: 1), Expanded(child: griglia)]);
  }
}

class _Trascinato extends StatelessWidget {
  const _Trascinato({required this.miniatura, required this.numero});
  final Widget miniatura;
  final int numero;
  @override
  Widget build(BuildContext context) => Material(
        color: Colors.transparent,
        child: Stack(clipBehavior: Clip.none, children: [
          Opacity(opacity: 0.85, child: miniatura),
          if (numero > 1)
            Positioned(
              right: -8,
              top: -8,
              child: CircleAvatar(radius: 13, backgroundColor: Theme.of(context).colorScheme.primary, child: Text('$numero', style: const TextStyle(color: Colors.white, fontSize: 12))),
            ),
        ]),
      );
}
