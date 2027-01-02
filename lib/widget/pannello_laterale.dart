import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../motore.dart';
import '../motore/modifica_testo.dart';
import '../servizi/font_app.dart';
import '../servizi/disegno.dart';
import '../servizi/sessione.dart';
import '../motore/decorazioni.dart';
import 'dialoghi.dart';
import 'vista_pagine.dart';

/// Miniature delle pagine.
class PannelloMiniature extends StatefulWidget {
  const PannelloMiniature({super.key, required this.doc, required this.disegnatore, required this.controllo});
  final DocumentoAperto doc;
  final Disegnatore disegnatore;
  final ControlloVista controllo;

  @override
  State<PannelloMiniature> createState() => _PannelloMiniatureState();
}

class _PannelloMiniatureState extends State<PannelloMiniature> {
  final _scorri = ScrollController();
  int _ultima = -1;
  static const _larghezza = 132.0;

  @override
  void initState() {
    super.initState();
    widget.controllo.addListener(_segui);
    widget.disegnatore.addListener(_aggiorna);
    widget.doc.addListener(_aggiorna);
  }

  @override
  void dispose() {
    widget.controllo.removeListener(_segui);
    widget.disegnatore.removeListener(_aggiorna);
    widget.doc.removeListener(_aggiorna);
    _scorri.dispose();
    super.dispose();
  }

  void _aggiorna() {
    if (mounted) setState(() {});
  }

  double _altezza(int i) {
    final m = widget.doc.misure[i];
    return _larghezza * m.height / math.max(1, m.width) + 34;
  }

  /// La miniatura della pagina corrente resta visibile mentre si legge.
  void _segui() {
    final p = widget.controllo.paginaCorrente;
    if (p == _ultima || !_scorri.hasClients) {
      _aggiorna();
      return;
    }
    _ultima = p;
    var y = 8.0;
    for (var i = 0; i < p; i++) {
      y += _altezza(i);
    }
    final pos = _scorri.position;
    if (y < pos.pixels || y + _altezza(p) > pos.pixels + pos.viewportDimension) {
      _scorri.animateTo((y - pos.viewportDimension / 3).clamp(0.0, pos.maxScrollExtent),
          duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
    }
    _aggiorna();
  }

  @override
  Widget build(BuildContext context) {
    final doc = widget.doc;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final tema = Theme.of(context);
    return ListView.builder(
      controller: _scorri,
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: doc.misure.length,
      itemExtentBuilder: (i, _) => _altezza(i),
      itemBuilder: (context, i) {
        final m = doc.misure[i];
        final h = _larghezza * m.height / math.max(1, m.width);
        final k = widget.disegnatore.chiaveMiniatura(i, _larghezza * dpr);
        widget.disegnatore.chiedi(k, utile: () => mounted, priorita: 2);
        final img = widget.disegnatore.immagine(k) ?? widget.disegnatore.immagineVecchia(i, k.livello, -1, -1);
        final corrente = i == widget.controllo.paginaCorrente;
        return InkWell(
          onTap: () => widget.controllo.vaiA(i),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(children: [
              Container(
                width: _larghezza,
                height: h,
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: corrente ? tema.colorScheme.primary : tema.colorScheme.outline, width: corrente ? 2.5 : 1),
                  boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 4, offset: Offset(0, 1))],
                ),
                child: img == null ? null : RawImage(image: img, fit: BoxFit.fill),
              ),
              const SizedBox(height: 4),
              Text(doc.etichette[i],
                  style: tema.textTheme.bodySmall?.copyWith(
                      fontWeight: corrente ? FontWeight.w700 : FontWeight.w400, color: corrente ? tema.colorScheme.primary : null)),
            ]),
          ),
        );
      },
    );
  }
}

/// Segnalibri (sommario) del documento.
class PannelloSegnalibri extends StatefulWidget {
  const PannelloSegnalibri({super.key, required this.doc, required this.controllo, this.suIndirizzo});
  final DocumentoAperto doc;
  final ControlloVista controllo;
  final void Function(String)? suIndirizzo;

  @override
  State<PannelloSegnalibri> createState() => _PannelloSegnalibriState();
}

class _PannelloSegnalibriState extends State<PannelloSegnalibri> {
  late List<Segnalibro> _voci;
  final Set<Segnalibro> _aperti = {};

  @override
  void initState() {
    super.initState();
    _carica();
    widget.doc.addListener(_carica);
  }

  @override
  void dispose() {
    widget.doc.removeListener(_carica);
    super.dispose();
  }

  void _carica() {
    try {
      _voci = widget.doc.pdf.segnalibri();
    } catch (_) {
      _voci = const [];
    }
    void apri(List<Segnalibro> l) {
      for (final s in l) {
        if (s.aperto) _aperti.add(s);
        apri(s.figli);
      }
    }

    apri(_voci);
    if (mounted) setState(() {});
  }

  List<Widget> _righe(List<Segnalibro> l, int livello) {
    final tema = Theme.of(context);
    final out = <Widget>[];
    for (final s in l) {
      final aperto = _aperti.contains(s);
      final colore = s.colore != null && s.colore!.length >= 3 && (s.colore![0] + s.colore![1] + s.colore![2]) > 0
          ? Color.fromARGB(255, (s.colore![0] * 255).round(), (s.colore![1] * 255).round(), (s.colore![2] * 255).round())
          : null;
      out.add(InkWell(
        onTap: () {
          final d = s.destinazione;
          if (d != null) {
            final pg = widget.doc.pagine[d.pagina];
            widget.controllo.vaiA(d.pagina,
                punto: (d.x != null || d.y != null) ? Offset(d.x ?? pg.cropBox.x0, d.y ?? pg.cropBox.y1) : null, animato: true);
          } else if (s.uri != null) {
            widget.suIndirizzo?.call(s.uri!);
          }
        },
        child: Padding(
          padding: EdgeInsets.only(left: 4.0 + livello * 14, right: 8, top: 5, bottom: 5),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
              width: 22,
              child: s.figli.isEmpty
                  ? null
                  : InkResponse(
                      radius: 14,
                      onTap: () => setState(() => aperto ? _aperti.remove(s) : _aperti.add(s)),
                      child: Icon(aperto ? Icons.expand_more : Icons.chevron_right, size: 18, color: tema.colorScheme.onSurfaceVariant),
                    ),
            ),
            Expanded(
              child: Text(s.titolo,
                  style: tema.textTheme.bodyMedium?.copyWith(
                    fontWeight: s.grassetto || livello == 0 ? FontWeight.w600 : FontWeight.w400,
                    fontStyle: s.corsivo ? FontStyle.italic : FontStyle.normal,
                    color: colore,
                  )),
            ),
            if (s.destinazione != null)
              Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Text(widget.doc.etichette[s.destinazione!.pagina], style: tema.textTheme.bodySmall),
              ),
            PopupMenuButton<String>(
              iconSize: 16,
              padding: EdgeInsets.zero,
              tooltip: 'Modifica',
              onSelected: (a) => _azione(s, a),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'rinomina', child: Text('Rinomina…')),
                PopupMenuItem(value: 'qui', child: Text('Punta alla pagina corrente')),
                PopupMenuItem(value: 'figlio', child: Text('Aggiungi sotto…')),
                PopupMenuItem(value: 'grassetto', child: Text('Grassetto')),
                PopupMenuDivider(),
                PopupMenuItem(value: 'su', child: Text('Sposta su')),
                PopupMenuItem(value: 'giu', child: Text('Sposta giù')),
                PopupMenuItem(value: 'dentro', child: Text('Rientra (dentro il precedente)')),
                PopupMenuItem(value: 'fuori', child: Text('Riporta al livello superiore')),
                PopupMenuDivider(),
                PopupMenuItem(value: 'elimina', child: Text('Elimina')),
              ],
            ),
          ]),
        ),
      ));
      if (aperto) out.addAll(_righe(s.figli, livello + 1));
    }
    return out;
  }

  Future<void> _salva(List<NuovoSegnalibro> albero, String cosa) =>
      widget.doc.modifica(cosa, () => widget.doc.pdf.scriviSegnalibri(albero), testoCambiato: false);

  /// Posizione di un segnalibro nell'albero: (elenco che lo contiene, indice).
  (List<NuovoSegnalibro>, int)? _trova(List<NuovoSegnalibro> l, List<int> via) {
    var elenco = l;
    for (var k = 0; k < via.length - 1; k++) {
      if (via[k] >= elenco.length) return null;
      elenco = elenco[via[k]].figli;
    }
    return via.last < elenco.length ? (elenco, via.last) : null;
  }

  List<int>? _percorso(List<Segnalibro> l, Segnalibro s, [List<int> pre = const []]) {
    for (var i = 0; i < l.length; i++) {
      if (identical(l[i], s)) return [...pre, i];
      final r = _percorso(l[i].figli, s, [...pre, i]);
      if (r != null) return r;
    }
    return null;
  }

  Future<void> _aggiungi() async {
    final t = await chiediTesto(context, 'Nuovo segnalibro', 'Titolo', conferma: 'Aggiungi');
    if (t == null || t.trim().isEmpty) return;
    final albero = NuovoSegnalibro.da(_voci);
    albero.add(NuovoSegnalibro(t.trim(), widget.controllo.paginaCorrente));
    await _salva(albero, 'Nuovo segnalibro');
  }

  Future<void> _azione(Segnalibro s, String a) async {
    final via = _percorso(_voci, s);
    if (via == null) return;
    final albero = NuovoSegnalibro.da(_voci);
    final pos = _trova(albero, via);
    if (pos == null) return;
    final (l, i) = pos;
    switch (a) {
      case 'rinomina':
        final t = await chiediTesto(context, 'Rinomina segnalibro', 'Titolo', iniziale: l[i].titolo, conferma: 'Rinomina');
        if (t == null || t.trim().isEmpty) return;
        l[i].titolo = t.trim();
      case 'qui':
        l[i].pagina = widget.controllo.paginaCorrente;
        l[i].y = null;
      case 'figlio':
        final t = await chiediTesto(context, 'Nuovo segnalibro', 'Titolo', conferma: 'Aggiungi');
        if (t == null || t.trim().isEmpty) return;
        l[i].figli.add(NuovoSegnalibro(t.trim(), widget.controllo.paginaCorrente));
        l[i].aperto = true;
      case 'su':
        if (i == 0) return;
        final x = l.removeAt(i);
        l.insert(i - 1, x);
      case 'giu':
        if (i >= l.length - 1) return;
        final x = l.removeAt(i);
        l.insert(i + 1, x);
      case 'dentro':
        if (i == 0) return;
        final x = l.removeAt(i);
        l[i - 1].figli.add(x);
        l[i - 1].aperto = true;
      case 'fuori':
        if (via.length < 2) return;
        final padre = _trova(albero, via.sublist(0, via.length - 1))!;
        final x = l.removeAt(i);
        padre.$1.insert(padre.$2 + 1, x);
      case 'grassetto':
        l[i].grassetto = !l[i].grassetto;
      case 'elimina':
        l.removeAt(i);
    }
    await _salva(albero, 'Segnalibri');
  }

  @override
  Widget build(BuildContext context) {
    final barra = Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
      child: Row(children: [
        Expanded(child: Text('Segnalibri', style: Theme.of(context).textTheme.titleSmall)),
        IconButton(tooltip: 'Nuovo segnalibro alla pagina corrente', icon: const Icon(Icons.bookmark_add_outlined), onPressed: _aggiungi),
      ]),
    );
    if (_voci.isEmpty) {
      return Column(children: [
        barra,
        Expanded(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('Il documento non ha segnalibri.', textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
            ),
          ),
        ),
      ]);
    }
    return Column(children: [barra, Expanded(child: ListView(padding: const EdgeInsets.symmetric(vertical: 4), children: _righe(_voci, 0)))]);
  }
}

/// Ricerca nel testo di tutte le pagine, con le opzioni di Acrobat (maiuscole, accenti, parole intere) e le espressioni regolari.
class PannelloRicerca extends StatefulWidget {
  const PannelloRicerca({super.key, required this.doc, required this.controllo, this.fuoco});
  final DocumentoAperto doc;
  final ControlloVista controllo;
  final FocusNode? fuoco;

  @override
  State<PannelloRicerca> createState() => PannelloRicercaState();
}

class PannelloRicercaState extends State<PannelloRicerca> {
  final _campo = TextEditingController();
  final _sostituto = TextEditingController();
  bool _sostituisci = false;
  bool _maiuscole = false, _accenti = false, _parole = false, _espressione = false;
  bool _inCorso = false;
  int _pagineLette = 0;
  int _generazione = 0;
  Timer? _rinvio;

  @override
  void dispose() {
    _rinvio?.cancel();
    _campo.dispose();
    _sostituto.dispose();
    super.dispose();
  }

  void _programma() {
    _rinvio?.cancel();
    _rinvio = Timer(const Duration(milliseconds: 280), cerca);
  }

  Future<void> cerca() async {
    final q = _campo.text;
    final gen = ++_generazione;
    final c = widget.controllo;
    c.risultati = const [];
    c.risultatoCorrente = -1;
    c.aggiorna();
    if (q.trim().isEmpty) {
      setState(() => _inCorso = false);
      return;
    }
    setState(() {
      _inCorso = true;
      _pagineLette = 0;
    });
    final trovati = <Corrispondenza>[];
    final n = widget.doc.misure.length;
    // si parte dalla pagina corrente, come in Acrobat
    final inizio = c.paginaCorrente;
    for (var k = 0; k < n; k++) {
      final i = (inizio + k) % n;
      if (gen != _generazione || !mounted) return;
      final t = widget.doc.testo(i);
      for (final (a, b) in cercaNelTesto(t.testo, q, maiuscole: _maiuscole, accenti: _accenti, paroleIntere: _parole, espressione: _espressione)) {
        final da = math.max(0, a - 40), aa = math.min(t.testo.length, b + 60);
        trovati.add(Corrispondenza(i, a, b, t.testo.substring(da, aa).replaceAll('\n', ' ')));
      }
      _pagineLette = k + 1;
      if (k % 8 == 7) {
        final ordinati = List.of(trovati)..sort((x, y) => x.pagina != y.pagina ? x.pagina.compareTo(y.pagina) : x.inizio.compareTo(y.inizio));
        c.risultati = ordinati;
        c.aggiorna();
        setState(() {});
        await Future<void>.delayed(Duration.zero);
      }
    }
    if (gen != _generazione || !mounted) return;
    trovati.sort((x, y) => x.pagina != y.pagina ? x.pagina.compareTo(y.pagina) : x.inizio.compareTo(y.inizio));
    c.risultati = trovati;
    // primo risultato dalla pagina corrente in avanti
    if (trovati.isNotEmpty) {
      final primo = trovati.indexWhere((r) => r.pagina >= inizio);
      vai(primo < 0 ? 0 : primo);
    }
    setState(() => _inCorso = false);
    c.aggiorna();
  }

  void vai(int i) {
    final c = widget.controllo;
    if (c.risultati.isEmpty) return;
    c.risultatoCorrente = i % c.risultati.length;
    final r = c.risultati[c.risultatoCorrente];
    final q = widget.doc.testo(r.pagina).quadrilateri(r.inizio, r.fine);
    Offset? punto;
    if (q.isNotEmpty) {
      final p = q.first;
      punto = Offset(p[3].x, p[3].y);
    }
    c.vaiA(r.pagina, punto: punto, animato: true);
    c.aggiorna();
    setState(() {});
  }

  /// Sostituisce tutte le occorrenze nel testo delle pagine (carattere, dimensione e colore restano quelli originali).
  Future<void> sostituisciTutto() async {
    final q = _campo.text;
    if (q.isEmpty) return;
    final doc = widget.doc;
    final n = widget.controllo.risultati.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sostituire tutto?'),
        content: Text('«$q» diventerà «${_sostituto.text}» ${n == 1 ? 'una volta' : 'in $n punti'}. I paragrafi toccati si ridistribuiscono nella loro larghezza.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sostituisci')),
        ],
      ),
    );
    if (ok != true) return;
    final pagine = {for (final r in widget.controllo.risultati) r.pagina};
    final fatte = await doc.modifica(
      'Sostituisci «$q»',
      () => doc.pdf.sostituisciTesto(q, _sostituto.text, (p) => EstrattoreTesto(doc.pdf).estrai(doc.pdf.pagine()[p]),
          maiuscole: _maiuscole, paroleIntere: _parole, incorporabili: FontApp.per, pagine: pagine),
    );
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(fatte == 0 ? 'Nessuna sostituzione (il testo potrebbe non essere modificabile)' : (fatte == 1 ? '1 sostituzione' : '$fatte sostituzioni'))));
    await cerca();
  }

  void successivo() => vai(widget.controllo.risultatoCorrente + 1);
  void precedente() => vai(widget.controllo.risultatoCorrente - 1 + widget.controllo.risultati.length);

  Widget _opzione(String etichetta, bool valore, ValueChanged<bool> cambia) => FilterChip(
        label: Text(etichetta, style: const TextStyle(fontSize: 12)),
        selected: valore,
        visualDensity: VisualDensity.compact,
        onSelected: (v) {
          setState(() => cambia(v));
          cerca();
        },
      );

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final c = widget.controllo;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
        child: TextField(
          controller: _campo,
          focusNode: widget.fuoco,
          autofocus: true,
          decoration: InputDecoration(
            hintText: 'Cerca nel documento',
            prefixIcon: const Icon(Icons.search, size: 20),
            suffixIcon: _campo.text.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () {
                      _campo.clear();
                      cerca();
                    }),
          ),
          onChanged: (_) => _programma(),
          onSubmitted: (_) => c.risultati.isEmpty ? cerca() : successivo(),
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Wrap(spacing: 4, runSpacing: 0, children: [
          _opzione('Aa', _maiuscole, (v) => _maiuscole = v),
          _opzione('Accenti', _accenti, (v) => _accenti = v),
          _opzione('Parole intere', _parole, (v) => _parole = v),
          _opzione('Espressione', _espressione, (v) => _espressione = v),
          FilterChip(
            label: const Text('Sostituisci', style: TextStyle(fontSize: 12)),
            avatar: const Icon(Icons.find_replace, size: 16),
            selected: _sostituisci,
            visualDensity: VisualDensity.compact,
            onSelected: (v) => setState(() => _sostituisci = v),
          ),
        ]),
      ),
      if (_sostituisci)
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 0),
          child: Row(children: [
            Expanded(
              child: TextField(
                controller: _sostituto,
                decoration: const InputDecoration(hintText: 'Sostituisci con', prefixIcon: Icon(Icons.find_replace, size: 20), isDense: true),
                onSubmitted: (_) => sostituisciTutto(),
              ),
            ),
            const SizedBox(width: 6),
            FilledButton.tonal(onPressed: _campo.text.isEmpty || _espressione ? null : sostituisciTutto, child: const Text('Tutto')),
          ]),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
        child: Row(children: [
          Expanded(
            child: Text(
              _inCorso
                  ? 'Ricerca… ${c.risultati.length} risultati ($_pagineLette di ${widget.doc.misure.length} pagine)'
                  : _campo.text.isEmpty
                      ? ''
                      : c.risultati.isEmpty
                          ? 'Nessun risultato'
                          : '${c.risultatoCorrente + 1} di ${c.risultati.length}',
              style: tema.textTheme.bodySmall,
            ),
          ),
          IconButton(tooltip: 'Precedente', icon: const Icon(Icons.keyboard_arrow_up), onPressed: c.risultati.isEmpty ? null : precedente),
          IconButton(tooltip: 'Successivo', icon: const Icon(Icons.keyboard_arrow_down), onPressed: c.risultati.isEmpty ? null : successivo),
        ]),
      ),
      const Divider(),
      Expanded(
        child: ListView.builder(
          itemCount: c.risultati.length,
          itemBuilder: (context, i) {
            final r = c.risultati[i];
            final corrente = i == c.risultatoCorrente;
            final t = widget.doc.testo(r.pagina).testo;
            final da = math.max(0, r.inizio - 40);
            final prima = t.substring(da, r.inizio).replaceAll('\n', ' ');
            final trovato = t.substring(r.inizio, math.min(r.fine, t.length)).replaceAll('\n', ' ');
            final dopo = t.substring(math.min(r.fine, t.length), math.min(t.length, r.fine + 60)).replaceAll('\n', ' ');
            return Material(
              color: corrente ? tema.colorScheme.primary.withValues(alpha: 0.10) : Colors.transparent,
              child: InkWell(
                onTap: () => vai(i),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Pagina ${widget.doc.etichette[r.pagina]}', style: tema.textTheme.labelSmall),
                    const SizedBox(height: 2),
                    Text.rich(
                      TextSpan(children: [
                        TextSpan(text: da > 0 ? '…$prima' : prima),
                        TextSpan(text: trovato, style: TextStyle(fontWeight: FontWeight.w700, backgroundColor: const Color(0x55FFD400), color: tema.colorScheme.onSurface)),
                        TextSpan(text: '$dopo…'),
                      ]),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: tema.textTheme.bodySmall?.copyWith(color: tema.colorScheme.onSurface),
                    ),
                  ]),
                ),
              ),
            );
          },
        ),
      ),
    ]);
  }
}
