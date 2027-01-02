import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:pdf_nativo/pdf_nativo.dart';
import 'package:share_plus/share_plus.dart';

import '../widget/riquadri.dart';
import 'confronta_schermata.dart';
import '../widget/impostazioni_dialogo.dart';
import '../widget/pagina_web.dart';
import 'flussi_schermata.dart';
import '../motore.dart';
import '../servizi/biblioteca.dart';
import '../servizi/creazione.dart';
import '../servizi/sessione.dart';
import '../servizi/sincronia.dart';
import '../tema.dart';
import '../widget/dialoghi.dart';
import 'crea_schermata.dart';
import 'lettore_schermata.dart';

class BibliotecaSchermata extends StatefulWidget {
  const BibliotecaSchermata({super.key});

  @override
  State<BibliotecaSchermata> createState() => _BibliotecaSchermataState();
}

/// Apre uno o più file (dal selettore, dal trascinamento o dal sistema).
Future<void> apriPercorsi(BuildContext context, List<String> percorsi, {Modalita modalita = Modalita.lettura, StrumentoIniziale? avvia}) async {
  for (final origine in percorsi) {
    // pagina web condivisa da un browser («Crea PDF con Codex»)
    if (origine.startsWith(RegExp(r'https?://'))) {
      await creaDaPaginaWeb(context, url: origine);
      if (!context.mounted) return;
      continue;
    }
    final est = p.extension(origine).toLowerCase().replaceFirst('.', '');
    if (est != 'pdf') {
      if (!estensioniConvertibili.contains(est)) {
        avviso(context, '${p.basename(origine)}: formato non supportato.');
        continue;
      }
      // immagini e documenti si convertono in PDF
      try {
        final d = PdfDocumento.nuovo();
        await aggiungiFile(d, origine);
        final titolo = p.basenameWithoutExtension(origine);
        proprietaNuovo(d, titolo);
        final dest = await Biblioteca.istanza.percorsoLibero('$titolo.pdf');
        await File(dest).writeAsBytes(d.salvaCompleto(), flush: true);
        final doc = await DocumentoAperto.apri(dest);
        Biblioteca.istanza.registra(dest, titolo: titolo, pagine: doc.misure.length);
        if (!context.mounted) return;
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => LettoreSchermata(doc: doc, modalita: modalita, avvia: avvia)));
      } catch (e) {
        if (context.mounted) avviso(context, 'Impossibile convertire ${p.basename(origine)}: $e');
      }
      continue;
    }
    try {
      final percorso = await Biblioteca.istanza.importa(origine);
      if (!context.mounted) return;
      final doc = await apriConPassword(context, percorso);
      if (doc == null || !context.mounted) continue;
      Biblioteca.istanza.registra(percorso, titolo: doc.titolo, pagine: doc.misure.length);
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => LettoreSchermata(doc: doc, modalita: modalita, avvia: avvia)));
    } catch (e) {
      if (context.mounted) avviso(context, 'Impossibile aprire ${p.basename(origine)}: $e');
    }
  }
}

class _BibliotecaSchermataState extends State<BibliotecaSchermata> {
  final _b = Biblioteca.istanza;
  String _filtro = '';
  bool _soloPreferiti = false;
  bool _trascinando = false;

  @override
  void initState() {
    super.initState();
    _b.addListener(_aggiorna);
    _b.miniatureAggiornate.addListener(_aggiorna);
    _b.aggiornaCartella();
  }

  @override
  void dispose() {
    _b.removeListener(_aggiorna);
    _b.miniatureAggiornate.removeListener(_aggiorna);
    super.dispose();
  }

  void _aggiorna() {
    if (mounted) setState(() {});
  }

  Future<void> _scegli({String titolo = 'Apri PDF', bool soloPdf = false, Modalita modalita = Modalita.lettura, StrumentoIniziale? avvia}) async {
    final r = await FilePicker.platform.pickFiles(
      dialogTitle: titolo,
      type: FileType.custom,
      allowedExtensions: soloPdf ? const ['pdf'] : estensioniConvertibili,
      allowMultiple: !soloPdf && avvia == null && modalita == Modalita.lettura,
    );
    if (r == null || !mounted) return;
    final percorsi = r.files.map((f) => f.path).whereType<String>().toList();
    if (avvia == StrumentoIniziale.converti && percorsi.length == 1 && p.extension(percorsi.first).toLowerCase() != '.pdf') {
      // da un altro formato a PDF: la conversione avviene all'apertura
      await apriPercorsi(context, percorsi);
    } else {
      await apriPercorsi(context, percorsi, modalita: modalita, avvia: avvia);
    }
    _aggiorna();
  }

  Future<void> _azione(VoceBiblioteca v, String a) async {
    switch (a) {
      case 'apri':
        await apriPercorsi(context, [v.percorso]);
      case 'preferito':
        _b.preferito(v, !v.preferito);
      case 'rinomina':
        final n = await chiediTesto(context, 'Rinomina', 'Nuovo nome', iniziale: p.basenameWithoutExtension(v.percorso), conferma: 'Rinomina');
        if (n != null && n.trim().isNotEmpty) {
          try {
            await _b.rinomina(v, n.trim());
          } catch (e) {
            if (mounted) avviso(context, 'Impossibile rinominare: $e');
          }
        }
      case 'condividi':
        await SharePlus.instance.share(ShareParams(files: [XFile(v.percorso, mimeType: 'application/pdf')]));
      case 'sincronizza':
        try {
          await _b.tieniSincronizzato(v);
          if (mounted) avviso(context, Sincronia.istanza.collegata ? 'Copiato nella cartella di Codex: si sincronizzerà con gli altri dispositivi' : 'Copiato nella cartella di Codex. Per sincronizzarlo, scegliere la cartella condivisa nelle Impostazioni');
        } catch (e) {
          if (mounted) avviso(context, 'Copia non riuscita: $e');
        }
      case 'togli':
        await _b.rimuovi(v);
      case 'elimina':
        if (await conferma(context, 'Eliminare il file?', '«${v.nomeFile}» verrà eliminato definitivamente.', conferma: 'Elimina', pericoloso: true)) {
          await _b.rimuovi(v, elimina: true);
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final voci = _b.voci
        .where((v) => (!_soloPreferiti || v.preferito) && (_filtro.isEmpty || v.titolo.toLowerCase().contains(_filtro) || v.nomeFile.toLowerCase().contains(_filtro)))
        .toList();
    final largo = MediaQuery.sizeOf(context).width >= 700;
    final scuro = tema.brightness == Brightness.dark;
    final lato = largo ? 32.0 : 16.0;
    Future<void> crea([String? avvia]) async {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => CreaSchermata(avvia: avvia)));
      _b.aggiornaCartella();
    }

    final mobile = Platform.isIOS || Platform.isAndroid;
    final azioni = <(IconData, String, String, Color, VoidCallback)>[
      (Icons.folder_open, 'Apri un PDF', 'Dal dispositivo, da iCloud o da un\'altra app', ColoriStrumenti.rosso, _scegli),
      (Icons.edit_document, 'Modifica PDF', 'Testo, immagini, forme e pagine', ColoriStrumenti.porpora, () => _scegli(titolo: 'Modifica PDF', soloPdf: true, modalita: Modalita.modifica)),
      (Icons.note_add_outlined, 'Crea PDF', 'Da pagine vuote, documenti, appunti', ColoriStrumenti.blu, () => crea()),
      if (mobile) (Icons.document_scanner_outlined, 'Scansiona', 'Con la fotocamera, ritagliata e raddrizzata', ColoriStrumenti.verde, () => crea('scansione'))
      else (Icons.photo_library_outlined, 'Da immagini', 'Foto e immagini, una per pagina', ColoriStrumenti.verde, () => crea('immagini')),
      (Icons.language, 'Da pagina web', 'Un sito salvato in PDF, come nel browser', ColoriStrumenti.azzurro, () => creaDaPaginaWeb(context)),
      (Icons.merge_type, 'Unisci file', 'PDF, immagini e documenti in un solo PDF', ColoriStrumenti.arancio, () => crea('file')),
      (Icons.compare_outlined, 'Confronta', 'Le differenze tra due versioni', ColoriStrumenti.viola, () => confrontaDueFile(context)),
      (Icons.playlist_play, 'Azioni guidate', 'Più operazioni, anche su tanti file', ColoriStrumenti.oro, () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const FlussiSchermata()))),
      (Icons.document_scanner, 'Riconosci testo', 'Scansioni ricercabili e modificabili (OCR)', ColoriStrumenti.smeraldo, () => _scegli(titolo: 'Riconosci testo', soloPdf: true, avvia: StrumentoIniziale.ocr)),
      (Icons.compress, 'Comprimi', 'PDF più leggeri, qualità a scelta', ColoriStrumenti.mattone, () => _scegli(titolo: 'Comprimi', soloPdf: true, avvia: StrumentoIniziale.comprimi)),
      (Icons.swap_horiz, 'Converti', 'Da PDF a Word, immagini, testo e viceversa', ColoriStrumenti.indaco, () => _scegli(titolo: 'Converti', avvia: StrumentoIniziale.converti)),
      (Icons.badge_outlined, 'Firme e ID digitali', 'Firme disegnate, certificati, sincronizzazione', ColoriStrumenti.grigio, () => mostraImpostazioni(context)),
    ];
    final recenti = _b.voci.where((v) => v.esiste).take(largo ? 4 : 3).toList();
    final intestazione = Padding(
      padding: EdgeInsets.fromLTRB(lato, largo ? 24 : 10, lato, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // riquadro principale
        Container(
          width: double.infinity,
          padding: EdgeInsets.fromLTRB(largo ? 28 : 18, largo ? 22 : 16, largo ? 20 : 10, largo ? 24 : 18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: scuro ? const [Color(0xFF3A1F2A), Color(0xFF1B2740)] : const [Color(0xFF9E2A22), Color(0xFF2E4A7D)],
            ),
            boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 24, offset: Offset(0, 10))],
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Text('Codex', style: tema.textTheme.displayMedium?.copyWith(color: Colors.white)),
              const Spacer(),
              Theme(
                data: tema.copyWith(iconTheme: const IconThemeData(color: Colors.white)),
                child: IconButtonTheme(
                  data: IconButtonThemeData(style: IconButton.styleFrom(foregroundColor: Colors.white)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(tooltip: 'Impostazioni', icon: const Icon(Icons.settings_outlined), onPressed: () => mostraImpostazioni(context)),
                    _MenuTema(),
                  ]),
                ),
              ),
            ]),
            Text('Leggere, modificare, firmare e creare PDF', style: tema.textTheme.bodyMedium?.copyWith(color: Colors.white.withValues(alpha: 0.85))),
            const SizedBox(height: 16),
            SizedBox(
              width: largo ? 420 : double.infinity,
              child: TextField(
                style: const TextStyle(color: Colori.inchiostro),
                decoration: InputDecoration(
                  hintText: 'Cerca tra i documenti',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  fillColor: Colors.white,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                ),
                onChanged: (t) => setState(() => _filtro = t.toLowerCase().trim()),
              ),
            ),
          ]),
        ),
        if (_filtro.isEmpty) ...[
          const TitoloSezione('Strumenti'),
          LayoutBuilder(builder: (context, v) {
            final colonne = (v.maxWidth / (largo ? 250 : 165)).floor().clamp(2, 4);
            final l = (v.maxWidth - (colonne - 1) * 12) / colonne;
            return Wrap(spacing: 12, runSpacing: 12, children: [
              for (final (icona, titolo, descrizione, colore, azione) in azioni)
                Riquadro(icona: icona, titolo: titolo, descrizione: largo ? descrizione : null, colore: colore, larghezza: l, altezza: largo ? 112 : 118, compatto: !largo, suTocco: azione),
            ]);
          }),
          if (recenti.isNotEmpty && !_soloPreferiti) ...[
            const TitoloSezione('Continua a leggere'),
            SizedBox(
              height: largo ? 150 : 132,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: recenti.length,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (_, i) => _Continua(voce: recenti[i], larghezza: largo ? 320 : 270, suApri: () => _azione(recenti[i], 'apri')),
              ),
            ),
          ],
        ],
        TitoloSezione(_filtro.isNotEmpty ? 'Risultati' : (_soloPreferiti ? 'Preferiti' : 'Tutti i documenti'), azioni: [
          const SizedBox(width: 8),
          FilterChip(
            label: const Text('Preferiti'),
            avatar: Icon(_soloPreferiti ? Icons.star : Icons.star_border, size: 18),
            selected: _soloPreferiti,
            showCheckmark: false,
            onSelected: (v) => setState(() => _soloPreferiti = v),
          ),
        ]),
      ]),
    );
    final griglia = voci.isEmpty
        ? SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.picture_as_pdf_outlined, size: 64, color: tema.colorScheme.onSurfaceVariant.withValues(alpha: 0.5)),
                  const SizedBox(height: 12),
                  Text(
                    _b.voci.isEmpty
                        ? (Platform.isMacOS || Platform.isWindows ? 'Aprire un PDF o trascinarlo qui.' : 'Aprire un PDF per cominciare.')
                        : 'Nessun documento corrisponde.',
                    style: tema.textTheme.bodyMedium?.copyWith(color: tema.colorScheme.onSurfaceVariant),
                    textAlign: TextAlign.center,
                  ),
                ]),
              ),
            ),
          )
        : SliverPadding(
            padding: EdgeInsets.fromLTRB(largo ? 32 : 18, 4, largo ? 32 : 18, 32),
            sliver: SliverGrid(
              gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: largo ? 190 : 160,
                mainAxisSpacing: 18,
                crossAxisSpacing: 18,
                childAspectRatio: 0.62,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, i) => _Scheda(voce: voci[i], suAzione: (a) => _azione(voci[i], a)),
                childCount: voci.length,
              ),
            ),
          );
    Widget corpo = SfondoCodex(
      child: SafeArea(
        child: CustomScrollView(slivers: [SliverToBoxAdapter(child: intestazione), griglia]),
      ),
    );
    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      corpo = DropTarget(
        onDragEntered: (_) => setState(() => _trascinando = true),
        onDragExited: (_) => setState(() => _trascinando = false),
        onDragDone: (d) {
          setState(() => _trascinando = false);
          apriPercorsi(context, d.files.map((f) => f.path).toList());
        },
        child: Stack(children: [
          corpo,
          if (_trascinando)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  margin: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: tema.colorScheme.primary.withValues(alpha: 0.08),
                    border: Border.all(color: tema.colorScheme.primary, width: 2),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Center(child: Text('Rilasciare per aprire', style: tema.textTheme.titleLarge)),
                ),
              ),
            ),
        ]),
      );
    }
    return Scaffold(body: corpo);
  }
}

class _MenuTema extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final imp = Impostazioni.istanza;
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: imp.tema,
      builder: (context, modo, _) => PopupMenuButton<ThemeMode>(
        tooltip: 'Aspetto',
        icon: Icon(switch (modo) { ThemeMode.dark => Icons.dark_mode_outlined, ThemeMode.light => Icons.light_mode_outlined, _ => Icons.brightness_auto_outlined }),
        onSelected: (m) => imp.tema.value = m,
        itemBuilder: (_) => [
          CheckedPopupMenuItem(value: ThemeMode.system, checked: modo == ThemeMode.system, child: const Text('Come il sistema')),
          CheckedPopupMenuItem(value: ThemeMode.light, checked: modo == ThemeMode.light, child: const Text('Chiaro')),
          CheckedPopupMenuItem(value: ThemeMode.dark, checked: modo == ThemeMode.dark, child: const Text('Scuro')),
        ],
      ),
    );
  }
}

/// Riquadro «Continua a leggere»: miniatura, titolo e avanzamento della lettura.
class _Continua extends StatelessWidget {
  const _Continua({required this.voce, required this.larghezza, required this.suApri});
  final VoceBiblioteca voce;
  final double larghezza;
  final VoidCallback suApri;

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final scuro = tema.brightness == Brightness.dark;
    final mini = File(Biblioteca.istanza.miniatura(voce.percorso));
    final avanzamento = voce.pagine > 1 ? (voce.pagina + 1) / voce.pagine : 0.0;
    return SizedBox(
      width: larghezza,
      child: Material(
        color: scuro ? const Color(0xFF1C2433) : Colors.white,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        elevation: 2,
        shadowColor: Colors.black26,
        child: InkWell(
          onTap: suApri,
          child: Row(children: [
            SizedBox(
              width: larghezza * 0.32,
              height: double.infinity,
              child: ColoredBox(
                color: Colors.white,
                child: mini.existsSync()
                    ? Image.file(mini, fit: BoxFit.cover, alignment: Alignment.topCenter)
                    : Icon(Icons.picture_as_pdf, size: 36, color: tema.colorScheme.primary.withValues(alpha: 0.6)),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(voce.titolo, maxLines: 2, overflow: TextOverflow.ellipsis, style: tema.textTheme.titleMedium),
                  const Spacer(),
                  if (voce.pagine > 0) Text('Pagina ${voce.pagina + 1} di ${voce.pagine}', style: tema.textTheme.bodySmall),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(value: avanzamento, minHeight: 5, backgroundColor: tema.colorScheme.outlineVariant),
                  ),
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Scheda di un documento con la miniatura della prima pagina.
class _Scheda extends StatefulWidget {
  const _Scheda({required this.voce, required this.suAzione});
  final VoceBiblioteca voce;
  final void Function(String) suAzione;

  @override
  State<_Scheda> createState() => _SchedaState();
}

class _SchedaState extends State<_Scheda> {
  static Future<void> _catena = Future.value();

  @override
  void initState() {
    super.initState();
    _preparaMiniatura();
  }

  @override
  void didUpdateWidget(covariant _Scheda old) {
    super.didUpdateWidget(old);
    if (old.voce.percorso != widget.voce.percorso) _preparaMiniatura();
  }

  /// Le miniature si creano una alla volta, la prima volta che il documento compare.
  void _preparaMiniatura() {
    final dest = Biblioteca.istanza.miniatura(widget.voce.percorso);
    if (File(dest).existsSync()) return;
    final percorso = widget.voce.percorso;
    _catena = _catena.then((_) async {
      if (!mounted || File(dest).existsSync()) return;
      try {
        final dati = await File(percorso).readAsBytes();
        var byte = dati;
        final pdf = PdfDocumento.apri(dati);
        if (pdf.sicurezza != null || pdf.ricostruito) byte = pdf.salvaCompleto(senzaCifratura: true);
        final pg = pdf.pagine();
        if (pg.isEmpty) return;
        if (widget.voce.pagine == 0) widget.voce.pagine = pg.length;
        final n = await DocumentoNativo.apri(byte);
        final w = 320, h = (320 * pg.first.altezza / pg.first.larghezza).round().clamp(1, 900);
        final img = await n.disegna(0, w, h);
        await n.chiudi();
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        img.dispose();
        if (png != null) {
          await File(dest).writeAsBytes(png.buffer.asUint8List());
          Biblioteca.istanza.miniaturaCambiata();
        }
      } catch (_) {
        // documento protetto da password o non leggibile: resta l'icona
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.voce;
    final tema = Theme.of(context);
    final mini = File(Biblioteca.istanza.miniatura(v.percorso));
    final haMini = mini.existsSync();
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => widget.suAzione('apri'),
        onSecondaryTapDown: (d) => _menu(d.globalPosition),
        onLongPress: () {
          final box = context.findRenderObject() as RenderBox;
          _menu(box.localToGlobal(box.size.center(Offset.zero)));
        },
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Stack(children: [
                Positioned.fill(
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(4),
                      boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 8, offset: Offset(0, 3))],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: haMini
                        ? Image.file(mini, key: ValueKey('${mini.path}${Biblioteca.istanza.miniatureAggiornate.value}'), fit: BoxFit.cover, alignment: Alignment.topCenter)
                        : Center(child: Icon(Icons.picture_as_pdf, size: 40, color: tema.colorScheme.primary.withValues(alpha: 0.6))),
                  ),
                ),
                if (v.preferito) const Positioned(right: 6, top: 6, child: Icon(Icons.star, color: Color(0xFFE0A800), size: 20)),
              ]),
            ),
            const SizedBox(height: 8),
            Text(v.titolo, maxLines: 2, overflow: TextOverflow.ellipsis, style: tema.textTheme.titleSmall),
            Text(
              [if (v.pagine > 0) '${v.pagine} pag.', _quando(v.aperto)].join(' · '),
              style: tema.textTheme.bodySmall,
              maxLines: 1,
            ),
          ]),
        ),
      ),
    );
  }

  String _quando(DateTime d) {
    final ora = DateTime.now();
    final diff = ora.difference(d);
    if (diff.inMinutes < 1) return 'ora';
    if (diff.inHours < 1) return '${diff.inMinutes} min fa';
    if (diff.inDays < 1 && ora.day == d.day) return 'oggi';
    if (diff.inDays < 2) return 'ieri';
    if (diff.inDays < 7) return '${diff.inDays} giorni fa';
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  }

  Future<void> _menu(Offset pos) async {
    final v = widget.voce;
    final r = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(pos.dx, pos.dy, pos.dx, pos.dy),
      items: [
        const PopupMenuItem(value: 'apri', child: Text('Apri')),
        PopupMenuItem(value: 'preferito', child: Text(v.preferito ? 'Togli dai preferiti' : 'Aggiungi ai preferiti')),
        const PopupMenuItem(value: 'rinomina', child: Text('Rinomina…')),
        const PopupMenuItem(value: 'condividi', child: Text('Condividi…')),
        if (!Biblioteca.istanza.nellaCartella(v)) const PopupMenuItem(value: 'sincronizza', child: Text('Tieni sincronizzato')),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'togli', child: Text('Togli dall\'elenco')),
        const PopupMenuItem(value: 'elimina', child: Text('Elimina il file…')),
      ],
    );
    if (r != null) widget.suAzione(r);
  }
}
