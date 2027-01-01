import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../motore.dart';
import '../servizi/biblioteca.dart';
import '../servizi/disegno.dart';
import '../servizi/sessione.dart';
import '../widget/dialoghi.dart';
import '../widget/pannello_laterale.dart';
import '../widget/vista_pagine.dart';

enum _Pannello { nessuno, miniature, segnalibri, ricerca }

class LettoreSchermata extends StatefulWidget {
  const LettoreSchermata({super.key, required this.doc});
  final DocumentoAperto doc;

  @override
  State<LettoreSchermata> createState() => _LettoreSchermataState();
}

class _LettoreSchermataState extends State<LettoreSchermata> {
  late final Disegnatore _disegnatore = Disegnatore(widget.doc);
  final _controllo = ControlloVista();
  final _chiaveRicerca = GlobalKey<PannelloRicercaState>();
  final _fuocoRicerca = FocusNode();
  _Pannello _pannello = _Pannello.nessuno;
  bool _pannelloScelto = false;
  final _campoPagina = TextEditingController();
  final _fuocoPagina = FocusNode();

  DocumentoAperto get doc => widget.doc;

  @override
  void initState() {
    super.initState();
    final imp = Impostazioni.istanza;
    _controllo.notte = imp.modalitaNotte.value;
    _controllo.disposizione = imp.disposizione.value;
    final v = Biblioteca.istanza.voce(doc.percorso);
    if (v != null && v.zoom > 0) {
      _controllo.zoom = v.zoom;
      _controllo.adattamento = Adattamento.libero;
    }
    _controllo.addListener(_aggiorna);
    if (v != null && v.pagina > 0 && v.pagina < doc.misure.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _controllo.vaiA(v.pagina));
    }
  }

  @override
  void dispose() {
    Biblioteca.istanza.aggiornaPosizione(
        doc.percorso, _controllo.paginaCorrente, _controllo.adattamento == Adattamento.libero ? _controllo.zoom : 0);
    _controllo.removeListener(_aggiorna);
    _disegnatore.dispose();
    _campoPagina.dispose();
    _fuocoPagina.dispose();
    _fuocoRicerca.dispose();
    doc.chiudi();
    super.dispose();
  }

  void _aggiorna() {
    if (!_fuocoPagina.hasFocus) _campoPagina.text = doc.etichette.isEmpty ? '' : doc.etichette[_controllo.paginaCorrente];
    if (mounted) setState(() {});
  }

  bool _largo(BuildContext context) => MediaQuery.sizeOf(context).width >= 760;

  void _mostra(_Pannello p) {
    setState(() {
      _pannelloScelto = true;
      _pannello = _pannello == p ? _Pannello.nessuno : p;
    });
    if (_pannello == _Pannello.ricerca) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _fuocoRicerca.requestFocus());
    }
  }

  Future<void> _apriIndirizzo(String uri) async {
    final u = Uri.tryParse(uri);
    if (u == null) return;
    final ok = await conferma(context, 'Aprire il collegamento?', uri, conferma: 'Apri');
    if (ok) await launchUrl(u, mode: LaunchMode.externalApplication);
  }

  void _vaiAPagina(String testo) {
    final t = testo.trim();
    var i = doc.etichette.indexOf(t);
    if (i < 0) i = (int.tryParse(t) ?? 0) - 1;
    if (i >= 0 && i < doc.misure.length) _controllo.vaiA(i);
    _fuocoPagina.unfocus();
    _aggiorna();
  }

  Future<void> _condividi() async {
    final dir = Directory.systemTemp.createTempSync('codex');
    final f = File(p.join(dir.path, doc.nomeFile));
    await f.writeAsBytes(doc.byteAttuali());
    if (!mounted) return;
    final box = context.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(ShareParams(
      files: [XFile(f.path, mimeType: 'application/pdf')],
      sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
    ));
  }

  Future<void> _copiaNelPercorso() async {
    final dest = await sceltaSalvataggio(context, doc.nomeFile);
    if (dest == null) return;
    await File(dest).writeAsBytes(doc.byteAttuali(), flush: true);
    if (mounted) avviso(context, 'Copia salvata: ${p.basename(dest)}');
  }

  Widget _pannelloLaterale() {
    switch (_pannello) {
      case _Pannello.miniature:
        return PannelloMiniature(doc: doc, disegnatore: _disegnatore, controllo: _controllo);
      case _Pannello.segnalibri:
        return PannelloSegnalibri(doc: doc, controllo: _controllo, suIndirizzo: _apriIndirizzo);
      case _Pannello.ricerca:
        return PannelloRicerca(key: _chiaveRicerca, doc: doc, controllo: _controllo, fuoco: _fuocoRicerca);
      case _Pannello.nessuno:
        return const SizedBox.shrink();
    }
  }

  PopupMenuItem<String> _voce(String valore, IconData icona, String testo, {bool scelta = false}) => PopupMenuItem(
        value: valore,
        child: Row(children: [
          Icon(icona, size: 20),
          const SizedBox(width: 12),
          Expanded(child: Text(testo)),
          if (scelta) const Icon(Icons.check, size: 18),
        ]),
      );

  void _menu(String v) {
    final c = _controllo;
    final imp = Impostazioni.istanza;
    switch (v) {
      case 'larghezza':
        c.adatta(Adattamento.larghezza);
      case 'pagina':
        c.adatta(Adattamento.pagina);
      case 'reale':
        c.impostaZoom(1);
      case 'continua':
      case 'singola':
      case 'doppia':
      case 'doppiaCopertina':
        c.disposizione = v;
        imp.disposizione.value = v;
        c.vaiA(c.paginaCorrente);
      case 'ruotaD':
        c.rotazioneVista = (c.rotazioneVista + 90) % 360;
        c.vaiA(c.paginaCorrente);
      case 'ruotaS':
        c.rotazioneVista = (c.rotazioneVista + 270) % 360;
        c.vaiA(c.paginaCorrente);
      case 'notte':
        c.notte = !c.notte;
        imp.modalitaNotte.value = c.notte;
        c.aggiorna();
      case 'mano':
        c.strumento = c.strumento == Strumento.mano ? Strumento.selezione : Strumento.mano;
        c.aggiorna();
      case 'proprieta':
        mostraProprieta(context, doc);
      case 'condividi':
        _condividi();
      case 'copia':
        _copiaNelPercorso();
      case 'vai':
        _chiediPagina();
    }
  }

  Future<void> _chiediPagina() async {
    final t = await chiediTesto(context, 'Vai alla pagina', 'Numero o etichetta (1–${doc.misure.length})', tastiera: TextInputType.text);
    if (t != null) _vaiAPagina(t);
  }

  @override
  Widget build(BuildContext context) {
    final largo = _largo(context);
    if (!_pannelloScelto && largo && _pannello == _Pannello.nessuno && doc.misure.length > 1) {
      _pannello = _Pannello.miniature;
    }
    final tema = Theme.of(context);
    final c = _controllo;
    final zoomTesto = '${(c.zoom * 100).round()}%';
    final barra = AppBar(
      titleSpacing: 0,
      title: Text(doc.titolo, overflow: TextOverflow.ellipsis),
      actions: [
        IconButton(
          tooltip: 'Miniature',
          isSelected: _pannello == _Pannello.miniature,
          icon: const Icon(Icons.grid_view_outlined),
          selectedIcon: const Icon(Icons.grid_view_rounded),
          onPressed: () => _mostra(_Pannello.miniature),
        ),
        IconButton(
          tooltip: 'Segnalibri',
          isSelected: _pannello == _Pannello.segnalibri,
          icon: const Icon(Icons.bookmark_border),
          selectedIcon: const Icon(Icons.bookmark),
          onPressed: () => _mostra(_Pannello.segnalibri),
        ),
        IconButton(
          tooltip: 'Cerca (Ctrl+F)',
          isSelected: _pannello == _Pannello.ricerca,
          icon: const Icon(Icons.search),
          onPressed: () => _mostra(_Pannello.ricerca),
        ),
        if (largo) ...[
          const SizedBox(width: 8),
          SizedBox(
            width: 56,
            child: TextField(
              controller: _campoPagina,
              focusNode: _fuocoPagina,
              textAlign: TextAlign.center,
              style: tema.textTheme.bodyMedium,
              decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 4, vertical: 8)),
              onSubmitted: _vaiAPagina,
            ),
          ),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: Text('di ${doc.misure.length}', style: tema.textTheme.bodySmall)),
          const SizedBox(width: 8),
          IconButton(tooltip: 'Riduci', icon: const Icon(Icons.remove), onPressed: c.zoomMeno),
          SizedBox(width: 52, child: Text(zoomTesto, textAlign: TextAlign.center, style: tema.textTheme.bodyMedium)),
          IconButton(tooltip: 'Ingrandisci', icon: const Icon(Icons.add), onPressed: c.zoomPiu),
        ] else
          TextButton(onPressed: _chiediPagina, child: Text('${c.paginaCorrente + 1}/${doc.misure.length}')),
        PopupMenuButton<String>(
          tooltip: 'Altro',
          onSelected: _menu,
          itemBuilder: (_) => [
            _voce('larghezza', Icons.swap_horiz, 'Adatta alla larghezza', scelta: c.adattamento == Adattamento.larghezza),
            _voce('pagina', Icons.fit_screen_outlined, 'Pagina intera', scelta: c.adattamento == Adattamento.pagina),
            _voce('reale', Icons.crop_original, 'Dimensioni reali (100%)'),
            const PopupMenuDivider(),
            _voce('continua', Icons.view_day_outlined, 'Scorrimento continuo', scelta: c.disposizione == 'continua'),
            _voce('singola', Icons.crop_portrait, 'Una pagina alla volta', scelta: c.disposizione == 'singola'),
            _voce('doppia', Icons.menu_book_outlined, 'Due pagine', scelta: c.disposizione == 'doppia'),
            _voce('doppiaCopertina', Icons.auto_stories_outlined, 'Due pagine con copertina', scelta: c.disposizione == 'doppiaCopertina'),
            const PopupMenuDivider(),
            _voce('ruotaD', Icons.rotate_right, 'Ruota la vista a destra'),
            _voce('ruotaS', Icons.rotate_left, 'Ruota la vista a sinistra'),
            _voce('notte', Icons.dark_mode_outlined, 'Modalità notte', scelta: c.notte),
            _voce('mano', Icons.pan_tool_outlined, 'Strumento mano', scelta: c.strumento == Strumento.mano),
            _voce('vai', Icons.numbers, 'Vai alla pagina…'),
            const PopupMenuDivider(),
            _voce('proprieta', Icons.info_outline, 'Proprietà del documento'),
            _voce('copia', Icons.save_as_outlined, 'Salva una copia…'),
            _voce('condividi', Icons.ios_share, 'Condividi…'),
          ],
        ),
        const SizedBox(width: 4),
      ],
    );
    final vista = VistaPagine(doc: doc, disegnatore: _disegnatore, controllo: c, suCollegamento: _apriIndirizzo);
    Widget corpo;
    if (_pannello == _Pannello.nessuno) {
      corpo = vista;
    } else if (largo) {
      corpo = Row(children: [
        SizedBox(
          width: _pannello == _Pannello.miniature ? 176 : 300,
          child: Material(color: tema.colorScheme.surface, child: _pannelloLaterale()),
        ),
        const VerticalDivider(width: 1),
        Expanded(child: vista),
      ]);
    } else {
      // su telefono il pannello occupa la parte bassa dello schermo
      corpo = Column(children: [
        Expanded(flex: 3, child: vista),
        const Divider(height: 1),
        Expanded(flex: 2, child: Material(color: tema.colorScheme.surface, child: _pannelloLaterale())),
      ]);
    }
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () => _mostra(_Pannello.ricerca),
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true): () => _mostra(_Pannello.ricerca),
        const SingleActivator(LogicalKeyboardKey.keyG, control: true): () => _chiaveRicerca.currentState?.successivo(),
        const SingleActivator(LogicalKeyboardKey.keyG, meta: true): () => _chiaveRicerca.currentState?.successivo(),
        const SingleActivator(LogicalKeyboardKey.f3): () => _chiaveRicerca.currentState?.successivo(),
      },
      child: Scaffold(
        appBar: barra,
        body: Stack(children: [
          Positioned.fill(child: corpo),
          if (c.selezione != null && !c.selezione!.vuota)
            Positioned(
              right: 16,
              bottom: 16,
              child: FloatingActionButton.extended(
                heroTag: 'copia',
                onPressed: () {
                  final s = c.selezione!;
                  final t = doc.testo(s.pagina).testo;
                  Clipboard.setData(ClipboardData(text: t.substring(s.inizio, s.fine.clamp(0, t.length))));
                  c.selezione = null;
                  c.aggiorna();
                  avviso(context, 'Testo copiato');
                },
                icon: const Icon(Icons.copy),
                label: const Text('Copia'),
              ),
            ),
        ]),
      ),
    );
  }
}
