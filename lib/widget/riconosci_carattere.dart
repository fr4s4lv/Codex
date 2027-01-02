import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:pdf_nativo/pdf_nativo.dart';
import 'package:url_launcher/url_launcher.dart';

import '../motore.dart';
import '../motore/annotazioni.dart' show Colore;
import '../motore/modifica_testo.dart';
import '../servizi/caratteri.dart';
import '../servizi/google_fonts.dart';
import '../servizi/riconosci_caratteri.dart';
import '../servizi/sessione.dart';
import 'dialoghi.dart';

/// Immagine di una zona della pagina (RGBA), a [pxPerPt] pixel per punto.
Future<(int, int, Uint8List, ui.Image)?> immagineZona(DocumentoAperto doc, int pagina, Rettangolo r, {double pxPerPt = 6}) async {
  final m = doc.pagine[pagina].matriceVista;
  final misura = doc.misure[pagina];
  final angoli = [m.applica(r.x0, r.y0), m.applica(r.x1, r.y0), m.applica(r.x0, r.y1), m.applica(r.x1, r.y1)];
  final vx0 = math.max(0.0, angoli.map((e) => e.$1).reduce(math.min)), vx1 = math.min(misura.width, angoli.map((e) => e.$1).reduce(math.max));
  final vy0 = math.max(0.0, angoli.map((e) => e.$2).reduce(math.min)), vy1 = math.min(misura.height, angoli.map((e) => e.$2).reduce(math.max));
  final lw = vx1 - vx0, lh = vy1 - vy0;
  if (lw <= 1 || lh <= 1) return null;
  final s = math.min(pxPerPt, 3600 / math.max(lw, lh));
  final w = math.max(1, (lw * s).round()), h = math.max(1, (lh * s).round());
  final img = await doc.nativo.disegna(pagina, w, h, area: [vx0 / misura.width, vy0 / misura.height, lw / misura.width, lh / misura.height]);
  final rgba = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
  return (w, h, rgba, img);
}

Colore _colore(List<int> r, List<int> g, List<int> b) {
  if (r.isEmpty) return Colore.nero;
  double media(List<int> l) => l.reduce((a, b) => a + b) / l.length / 255;
  return Colore(media(r), media(g), media(b));
}

/// Colori della carta e dell'inchiostro di un blocco di una scansione, e il carattere installato più simile.
Future<(Colore, Colore, String?)?> preparaScansione(DocumentoAperto doc, BloccoTesto b) async {
  final z = await immagineZona(doc, b.pagina, b.riquadro.allarga(2), pxPerPt: 5);
  if (z == null) return null;
  final (w, h, px, img) = z;
  // luminanza di ogni pixel: i più chiari sono la carta, i più scuri l'inchiostro
  final lum = List<int>.generate(w * h, (i) => (0.299 * px[i * 4] + 0.587 * px[i * 4 + 1] + 0.114 * px[i * 4 + 2]).round());
  final ordinati = List<int>.generate(w * h, (i) => i)..sort((a, c) => lum[a].compareTo(lum[c]));
  final scuri = ordinati.take(math.max(1, ordinati.length ~/ 14)).toList();
  final chiari = ordinati.skip((ordinati.length * 0.45).round()).toList();
  Colore da(List<int> idx) => _colore([for (final i in idx) px[i * 4]], [for (final i in idx) px[i * 4 + 1]], [for (final i in idx) px[i * 4 + 2]]);
  final carta = da(chiari), inchiostro = da(scuri);
  String? famiglia;
  try {
    if (await RiconosciCaratteri.istanza.carica()) {
      final b0 = await img.toByteData(format: ui.ImageByteFormat.png);
      final parole = await DocumentoNativo.riconosciTesto(b0!.buffer.asUint8List());
      final r = RiconosciCaratteri.istanza.riconosci(w, h, px, parole, quanti: 8);
      await RaccoltaCaratteri.istanza.avvia();
      for (final x in r) {
        if (RaccoltaCaratteri.istanza.haFamiglia(x.impronta.famiglia)) {
          famiglia = x.impronta.famiglia;
          break;
        }
      }
    }
  } catch (_) {}
  img.dispose();
  return (carta, inchiostro, famiglia);
}

/// Cosa si sa di un carattere per nome: installato, libero (scaricabile) o commerciale con alternative.
class _InfoCarattere extends StatefulWidget {
  const _InfoCarattere({required this.famiglia, this.stile = '', this.dettaglio, this.punteggio});
  final String famiglia, stile;
  final String? dettaglio;
  final double? punteggio;

  @override
  State<_InfoCarattere> createState() => _InfoCarattereState();
}

class _InfoCarattereState extends State<_InfoCarattere> {
  FamigliaLibera? _libera;
  bool _cercato = false, _scaricando = false, _errore = false;
  List<String> _file = [];

  @override
  void initState() {
    super.initState();
    _cerca();
  }

  Future<void> _cerca() async {
    try {
      _libera = await CaratteriLiberi.istanza.cerca(widget.famiglia);
    } catch (_) {
      _errore = true;
    }
    if (mounted) setState(() => _cercato = true);
  }

  Future<void> _scarica(FamigliaLibera f) async {
    setState(() => _scaricando = true);
    try {
      _file = await CaratteriLiberi.istanza.scarica(f);
      if (mounted) avviso(context, '«${f.nome}» scaricato: si può usare nella modifica del testo');
    } catch (e) {
      if (mounted) avviso(context, 'Scaricamento non riuscito: $e');
    }
    if (mounted) setState(() => _scaricando = false);
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final installato = RaccoltaCaratteri.istanza.haFamiglia(widget.famiglia) || (_libera != null && RaccoltaCaratteri.istanza.haFamiglia(_libera!.nome));
    final esatta = _libera != null && widget.famiglia.toLowerCase().replaceAll(' ', '') == _libera!.nome.toLowerCase().replaceAll(' ', '');
    final alternative = alternativePer(widget.famiglia);
    final azioni = <Widget>[];
    if (installato) {
      azioni.add(const Chip(avatar: Icon(Icons.check_circle, size: 18, color: Color(0xFF0F8A4F)), label: Text('Disponibile')));
      if (_file.isNotEmpty && !(Theme.of(context).platform == TargetPlatform.iOS || Theme.of(context).platform == TargetPlatform.android)) {
        azioni.add(TextButton.icon(
          onPressed: () async {
            try {
              await CaratteriLiberi.istanza.installaNelSistema(_file);
              if (context.mounted) avviso(context, 'Installato anche nel sistema');
            } catch (e) {
              if (context.mounted) avviso(context, '$e');
            }
          },
          icon: const Icon(Icons.install_desktop, size: 18),
          label: const Text('Installa nel sistema'),
        ));
      }
    } else if (!_cercato) {
      azioni.add(const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)));
    } else if (_libera != null && esatta) {
      azioni.add(FilledButton.tonalIcon(
        onPressed: _scaricando ? null : () => _scarica(_libera!),
        icon: _scaricando ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.download, size: 18),
        label: const Text('Gratuito: scarica'),
      ));
    } else {
      azioni.add(Text(_errore ? 'Senza connessione: impossibile cercarlo' : 'Carattere commerciale o non libero', style: tema.textTheme.bodySmall));
    }
    final liberi = [if (_libera != null && !esatta) _libera!.nome, ...alternative].toSet().toList();
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text([widget.famiglia, if (widget.stile.isNotEmpty) widget.stile].join(' · '), style: tema.textTheme.titleMedium)),
            if (widget.punteggio != null) Text('${widget.punteggio!.round()}%', style: tema.textTheme.titleMedium?.copyWith(color: tema.colorScheme.primary)),
          ]),
          if (widget.dettaglio != null) Text(widget.dettaglio!, style: tema.textTheme.bodySmall),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: azioni),
          if (!installato && liberi.isNotEmpty && !(esatta && _libera != null)) ...[
            const SizedBox(height: 6),
            Text('Alternative libere simili:', style: tema.textTheme.bodySmall),
            Wrap(spacing: 6, children: [
              for (final a in liberi)
                ActionChip(
                  avatar: RaccoltaCaratteri.istanza.haFamiglia(a) ? const Icon(Icons.check, size: 16) : const Icon(Icons.download, size: 16),
                  label: Text(a),
                  onPressed: RaccoltaCaratteri.istanza.haFamiglia(a)
                      ? null
                      : () async {
                          final f = await CaratteriLiberi.istanza.cerca(a);
                          if (f != null) await _scarica(f);
                        },
                ),
            ]),
          ],
          if (!installato && !(esatta && _libera != null))
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => launchUrl(Uri.parse('https://www.myfonts.com/search?query=${Uri.encodeComponent(widget.famiglia)}'), mode: LaunchMode.externalApplication),
                icon: const Icon(Icons.open_in_new, size: 16),
                label: const Text('Cerca il carattere originale in rete'),
              ),
            ),
        ]),
      ),
    );
  }
}

/// Riconoscimento del carattere in una zona della pagina: i font del testo del PDF (con il nome esatto)
/// e, dalla forma delle lettere, i caratteri più simili (anche nelle scansioni e nelle immagini).
Future<void> riconosciCarattere(BuildContext context, DocumentoAperto doc, int pagina, Rettangolo r) async {
  // font del testo nella zona
  final t = doc.testo(pagina);
  final nelTesto = <String, (String, String, PdfFont)>{};
  for (final g in t.glifi) {
    if (g.invisibile) continue;
    final q = g.riquadro;
    if (!q.sovrapposto(r)) continue;
    final (f, s) = nomePulito(g.font.nomeBase);
    nelTesto.putIfAbsent('$f|$s', () => (f, s, g.font));
  }
  List<Somiglianza> simili = const [];
  ui.Image? anteprima;
  String? problema;
  await conAttesaSemplice(context, 'Riconoscimento del carattere…', () async {
    await RaccoltaCaratteri.istanza.avvia();
    final z = await immagineZona(doc, pagina, r, pxPerPt: 6);
    if (z == null) return;
    final (w, h, px, img) = z;
    anteprima = img;
    if (!await RiconosciCaratteri.istanza.carica()) {
      problema = 'L\'archivio per il riconoscimento dalla forma delle lettere non è disponibile in questa versione.';
      return;
    }
    try {
      final png = (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      final parole = await DocumentoNativo.riconosciTesto(png);
      simili = RiconosciCaratteri.istanza.riconosci(w, h, px, parole);
      if (simili.isEmpty) problema = 'Nessuna lettera riconosciuta: scegliere una zona con qualche parola intera, non troppo piccola.';
    } on ErrorePdfNativo catch (e) {
      problema = e.messaggio;
    }
  });
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Riconosci il carattere'),
      content: SizedBox(
        width: 560,
        height: math.min(640, MediaQuery.sizeOf(ctx).height * 0.75),
        child: ListView(children: [
          if (anteprima != null)
            Container(
              height: 90,
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8), border: Border.all(color: Colors.black12)),
              padding: const EdgeInsets.all(6),
              child: RawImage(image: anteprima, fit: BoxFit.contain),
            ),
          if (nelTesto.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('Nel testo del documento', style: Theme.of(ctx).textTheme.titleSmall),
            for (final (f, s, font) in nelTesto.values)
              _InfoCarattere(
                famiglia: f,
                stile: s,
                dettaglio: '${font.nomeBase} · ${_incorporazione(font)}',
              ),
          ],
          const SizedBox(height: 12),
          Text('Dalla forma delle lettere', style: Theme.of(ctx).textTheme.titleSmall),
          if (problema != null) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(problema!)),
          for (final x in simili)
            _InfoCarattere(
              famiglia: x.impronta.famiglia,
              stile: x.impronta.stile,
              punteggio: x.punteggio,
              dettaglio: '${x.impronta.categoriaLeggibile} · ${x.lettere} lettere confrontate',
            ),
        ]),
      ),
      actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Chiudi'))],
    ),
  );
  anteprima?.dispose();
}

String _incorporazione(PdfFont f) {
  final d = f.doc;
  var desc = d.dizionario(f.diz['FontDescriptor']);
  if (desc == null) {
    final df = d.array(f.diz['DescendantFonts']);
    desc = df == null || df.length == 0 ? null : d.dizionario(d.dizionario(df[0])?['FontDescriptor']);
  }
  final incorporato = desc != null && (desc['FontFile'] != null || desc['FontFile2'] != null || desc['FontFile3'] != null);
  if (!incorporato) return 'non incorporato';
  return RegExp(r'^[A-Z]{6}\+').hasMatch(f.diz.nome('BaseFont') ?? '') ? 'incorporato in parte (solo le lettere usate)' : 'incorporato';
}

/// Tutti i caratteri usati nel documento, con le pagine in cui compaiono.
Future<void> caratteriDelDocumento(BuildContext context, DocumentoAperto doc) async {
  final trovati = <String, (String, String, PdfFont, Set<int>)>{};
  await conAttesaSemplice(context, 'Lettura dei caratteri…', () async {
    for (var p = 0; p < doc.pagine.length; p++) {
      for (final g in doc.testo(p).glifi) {
        if (g.invisibile) continue;
        final k = g.font.nomeBase;
        final (f, s) = nomePulito(k);
        trovati.putIfAbsent(k, () => (f, s, g.font, <int>{})).$4.add(p + 1);
      }
      if (p % 20 == 19) await Future<void>.delayed(Duration.zero);
    }
    await RaccoltaCaratteri.istanza.avvia();
  });
  if (!context.mounted) return;
  String pagine(Set<int> s) {
    final l = s.toList()..sort();
    return l.length > 8 ? 'pagine ${l.first}–${l.last} (${l.length})' : (l.length == 1 ? 'pagina ${l.first}' : 'pagine ${l.join(', ')}');
  }

  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Caratteri del documento'),
      content: SizedBox(
        width: 560,
        height: math.min(640, MediaQuery.sizeOf(ctx).height * 0.75),
        child: trovati.isEmpty
            ? const Center(child: Text('Il documento non contiene testo (forse è una scansione: riconoscere prima il testo).'))
            : ListView(children: [
                for (final (f, s, font, pp) in trovati.values) _InfoCarattere(famiglia: f, stile: s, dettaglio: '${font.nomeBase} · ${_incorporazione(font)} · ${pagine(pp)}'),
              ]),
      ),
      actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Chiudi'))],
    ),
  );
}

Future<void> conAttesaSemplice(BuildContext context, String testo, Future<void> Function() lavoro) async {
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(content: Row(children: [const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3)), const SizedBox(width: 20), Expanded(child: Text(testo))])),
    ),
  );
  try {
    await lavoro();
  } finally {
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
  }
}
