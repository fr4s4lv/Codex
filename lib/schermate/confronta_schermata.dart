import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../motore.dart';
import '../motore/confronto.dart';
import '../servizi/disegno.dart';
import '../servizi/sessione.dart';
import '../widget/dialoghi.dart';
import '../widget/vista_pagine.dart';

/// Sceglie il secondo documento e apre il confronto con [doc].
Future<void> confrontaCon(BuildContext context, DocumentoAperto doc) async {
  final r = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: const ['pdf'], dialogTitle: 'Documento da confrontare');
  final percorso = r?.files.firstOrNull?.path;
  if (percorso == null || !context.mounted) return;
  final altro = await apriConPassword(context, percorso);
  if (altro == null || !context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ConfrontaSchermata(vecchio: doc, nuovo: altro, chiudiNuovo: true)));
}

/// Confronto di due file scelti dalla schermata iniziale.
Future<void> confrontaDueFile(BuildContext context) async {
  final r = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: const ['pdf'], dialogTitle: 'Primo documento (la versione precedente)');
  final primo = r?.files.firstOrNull?.path;
  if (primo == null || !context.mounted) return;
  final a = await apriConPassword(context, primo);
  if (a == null || !context.mounted) return;
  final r2 = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: const ['pdf'], dialogTitle: 'Secondo documento (la versione nuova)');
  final secondo = r2?.files.firstOrNull?.path;
  if (secondo == null || !context.mounted) {
    await a.chiudi();
    return;
  }
  final b = await apriConPassword(context, secondo);
  if (b == null || !context.mounted) {
    await a.chiudi();
    return;
  }
  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ConfrontaSchermata(vecchio: a, nuovo: b, chiudiNuovo: true, chiudiVecchio: true)));
}

class _Evidenze extends GestoreInterazione {
  _Evidenze(this.doc, this.vecchio);
  final DocumentoAperto doc;
  final bool vecchio;
  List<Differenza> differenze = [];
  Differenza? scelta;

  @override
  bool get catturaTrascinamento => false;
  @override
  MouseCursor get cursore => SystemMouseCursors.basic;

  void Function(Differenza d)? suTocco;

  @override
  void tocco(int pagina, double x, double y) {
    final t = doc.testo(pagina);
    for (final d in differenze) {
      final parole = vecchio ? d.vecchie : d.nuove;
      if (parole.isEmpty || parole.first.pagina > pagina || parole.last.pagina < pagina) continue;
      for (final r in riquadriParole(t, parole.where((w) => w.pagina == pagina))) {
        if (r.contiene(x, y)) {
          suTocco?.call(d);
          return;
        }
      }
    }
  }

  @override
  void disegna(Canvas canvas, int pagina, Matrice m) {
    final t = doc.testo(pagina);
    for (final d in differenze) {
      final parole = (vecchio ? d.vecchie : d.nuove).where((w) => w.pagina == pagina).toList();
      if (parole.isEmpty) continue;
      final colore = switch (d.tipo) {
        TipoDifferenza.aggiunto => const Color(0xFF0F8A4F),
        TipoDifferenza.tolto => const Color(0xFFD9261C),
        TipoDifferenza.cambiato => const Color(0xFFE8701A),
      };
      final sel = identical(d, scelta);
      for (final r in riquadriParole(t, parole)) {
        final (ax, ay) = m.applica(r.x0, r.y0);
        final (bx, by) = m.applica(r.x1, r.y1);
        final rect = Rect.fromPoints(Offset(ax, ay), Offset(bx, by)).inflate(1);
        canvas.drawRect(rect, Paint()..color = colore.withValues(alpha: sel ? 0.42 : 0.22));
        if (sel) {
          canvas.drawRect(
              rect,
              Paint()
                ..color = colore
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.5);
        }
      }
    }
  }
}

class ConfrontaSchermata extends StatefulWidget {
  const ConfrontaSchermata({super.key, required this.vecchio, required this.nuovo, this.chiudiNuovo = false, this.chiudiVecchio = false});
  final DocumentoAperto vecchio, nuovo;
  final bool chiudiNuovo, chiudiVecchio;

  @override
  State<ConfrontaSchermata> createState() => _ConfrontaSchermataState();
}

class _ConfrontaSchermataState extends State<ConfrontaSchermata> {
  late final _dA = Disegnatore(widget.vecchio), _dB = Disegnatore(widget.nuovo);
  final _cA = ControlloVista(), _cB = ControlloVista();
  late final _eA = _Evidenze(widget.vecchio, true), _eB = _Evidenze(widget.nuovo, false);
  List<Differenza>? _differenze;
  bool _maiuscole = true, _punteggiatura = false;
  int _indice = -1;

  @override
  void initState() {
    super.initState();
    _cA.gestore = _eA;
    _cB.gestore = _eB;
    _eA.suTocco = _scegli;
    _eB.suTocco = _scegli;
    WidgetsBinding.instance.addPostFrameCallback((_) => _calcola());
  }

  @override
  void dispose() {
    _dA.dispose();
    _dB.dispose();
    if (widget.chiudiNuovo) widget.nuovo.chiudi();
    if (widget.chiudiVecchio) widget.vecchio.chiudi();
    super.dispose();
  }

  Future<void> _calcola() async {
    setState(() => _differenze = null);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    final a = [for (var i = 0; i < widget.vecchio.pagine.length; i++) widget.vecchio.testo(i)];
    final b = [for (var i = 0; i < widget.nuovo.pagine.length; i++) widget.nuovo.testo(i)];
    final d = confronta(a, b, ignoraMaiuscole: _maiuscole, ignoraPunteggiatura: _punteggiatura);
    if (!mounted) return;
    setState(() {
      _differenze = d;
      _eA.differenze = d;
      _eB.differenze = d;
      _indice = -1;
    });
    _cA.aggiorna();
    _cB.aggiorna();
  }

  void _scegli(Differenza d) {
    final i = _differenze?.indexOf(d) ?? -1;
    _vai(i);
  }

  void _vai(int i) {
    final l = _differenze;
    if (l == null || l.isEmpty) return;
    i = i.clamp(0, l.length - 1);
    final d = l[i];
    setState(() => _indice = i);
    _eA.scelta = d;
    _eB.scelta = d;
    void porta(ControlloVista c, DocumentoAperto doc, List<ParolaDoc> parole, int paginaAlternativa) {
      if (parole.isNotEmpty) {
        final r = riquadriParole(doc.testo(parole.first.pagina), [parole.first]);
        c.vaiA(parole.first.pagina, punto: r.isEmpty ? null : Offset(r.first.x0, r.first.y1 + 60), animato: true);
      } else if (paginaAlternativa >= 0) {
        c.vaiA(paginaAlternativa, animato: true);
      }
      c.aggiorna();
    }

    porta(_cA, widget.vecchio, d.vecchie, d.paginaNuova.clamp(0, widget.vecchio.pagine.length - 1));
    porta(_cB, widget.nuovo, d.nuove, d.paginaVecchia.clamp(0, widget.nuovo.pagine.length - 1));
  }

  Widget _riassunto(ThemeData tema) {
    final l = _differenze!;
    final agg = l.where((d) => d.tipo == TipoDifferenza.aggiunto).length;
    final tol = l.where((d) => d.tipo == TipoDifferenza.tolto).length;
    final cam = l.where((d) => d.tipo == TipoDifferenza.cambiato).length;
    Widget etichetta(Color c, String t) => Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 12, height: 12, decoration: BoxDecoration(color: c.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(2))),
          const SizedBox(width: 6),
          Text(t),
        ]);
    return Wrap(spacing: 16, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Text(l.isEmpty ? 'Nessuna differenza nel testo' : '${l.length} differenze', style: tema.textTheme.titleSmall),
      if (l.isNotEmpty) ...[
        etichetta(const Color(0xFFE8701A), 'Cambiate: $cam'),
        etichetta(const Color(0xFF0F8A4F), 'Aggiunte: $agg'),
        etichetta(const Color(0xFFD9261C), 'Tolte: $tol'),
      ],
    ]);
  }

  String _breve(String s) => s.length > 90 ? '${s.substring(0, 88)}…' : s;

  Widget _elenco(ThemeData tema) {
    final l = _differenze!;
    return ListView.builder(
      itemCount: l.length,
      itemBuilder: (_, i) {
        final d = l[i];
        final (icona, colore) = switch (d.tipo) {
          TipoDifferenza.aggiunto => (Icons.add_circle_outline, const Color(0xFF0F8A4F)),
          TipoDifferenza.tolto => (Icons.remove_circle_outline, const Color(0xFFD9261C)),
          TipoDifferenza.cambiato => (Icons.change_circle_outlined, const Color(0xFFE8701A)),
        };
        final pagina = d.paginaNuova >= 0 ? d.paginaNuova : d.paginaVecchia;
        return ListTile(
          dense: true,
          selected: i == _indice,
          leading: Icon(icona, color: colore),
          title: Text(switch (d.tipo) {
            TipoDifferenza.aggiunto => '«${_breve(d.testoNuovo)}»',
            TipoDifferenza.tolto => '«${_breve(d.testoVecchio)}»',
            TipoDifferenza.cambiato => '«${_breve(d.testoVecchio)}» → «${_breve(d.testoNuovo)}»',
          }),
          subtitle: Text('${switch (d.tipo) { TipoDifferenza.aggiunto => 'Aggiunto', TipoDifferenza.tolto => 'Tolto', TipoDifferenza.cambiato => 'Cambiato' }} · pagina ${pagina + 1}'),
          onTap: () => _vai(i),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final largo = MediaQuery.sizeOf(context).width >= 900;
    Widget colonna(String titolo, DocumentoAperto d, Disegnatore dis, ControlloVista c) => Column(children: [
          Container(
            width: double.infinity,
            color: tema.colorScheme.surfaceContainerHighest,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Text('$titolo: ${p.basename(d.percorso)}', overflow: TextOverflow.ellipsis, style: tema.textTheme.labelLarge),
          ),
          Expanded(child: VistaPagine(doc: d, disegnatore: dis, controllo: c, mostraCollegamenti: false)),
        ]);
    final viste = largo
        ? Row(children: [
            Expanded(child: colonna('Prima', widget.vecchio, _dA, _cA)),
            const VerticalDivider(width: 1),
            Expanded(child: colonna('Dopo', widget.nuovo, _dB, _cB)),
          ])
        : Column(children: [
            Expanded(child: colonna('Prima', widget.vecchio, _dA, _cA)),
            const Divider(height: 1),
            Expanded(child: colonna('Dopo', widget.nuovo, _dB, _cB)),
          ]);
    final l = _differenze;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Confronta'),
        actions: [
          IconButton(tooltip: 'Differenza precedente', icon: const Icon(Icons.keyboard_arrow_up), onPressed: l == null || l.isEmpty ? null : () => _vai(_indice <= 0 ? l.length - 1 : _indice - 1)),
          IconButton(tooltip: 'Differenza successiva', icon: const Icon(Icons.keyboard_arrow_down), onPressed: l == null || l.isEmpty ? null : () => _vai(_indice >= l.length - 1 ? 0 : _indice + 1)),
          PopupMenuButton<String>(
            tooltip: 'Opzioni',
            onSelected: (v) {
              if (v == 'maiuscole') _maiuscole = !_maiuscole;
              if (v == 'punteggiatura') _punteggiatura = !_punteggiatura;
              _calcola();
            },
            itemBuilder: (_) => [
              CheckedPopupMenuItem(value: 'maiuscole', checked: _maiuscole, child: const Text('Ignorare maiuscole e minuscole')),
              CheckedPopupMenuItem(value: 'punteggiatura', checked: _punteggiatura, child: const Text('Ignorare la punteggiatura')),
            ],
          ),
        ],
      ),
      body: l == null
          ? const Center(child: CircularProgressIndicator())
          : Column(children: [
              Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 8), child: Align(alignment: Alignment.centerLeft, child: _riassunto(tema))),
              const Divider(height: 1),
              Expanded(
                child: largo
                    ? Row(children: [
                        Expanded(child: viste),
                        const VerticalDivider(width: 1),
                        SizedBox(width: 320, child: _elenco(tema)),
                      ])
                    : Column(children: [
                        Expanded(flex: 3, child: viste),
                        const Divider(height: 1),
                        Expanded(flex: 1, child: _elenco(tema)),
                      ]),
              ),
            ]),
    );
  }
}
