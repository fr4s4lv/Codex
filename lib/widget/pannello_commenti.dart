import 'package:flutter/material.dart';

import '../motore.dart';
import '../motore/annotazioni.dart';
import '../servizi/biblioteca.dart';
import '../servizi/sessione.dart';
import 'dialoghi.dart';
import 'vista_pagine.dart';

IconData iconaCommento(String tipo) => switch (tipo) {
      'Highlight' => Icons.border_color_outlined,
      'Underline' => Icons.format_underline,
      'StrikeOut' => Icons.format_strikethrough,
      'Squiggly' => Icons.waves,
      'Text' => Icons.sticky_note_2_outlined,
      'FreeText' => Icons.text_fields,
      'Square' => Icons.crop_square,
      'Circle' => Icons.circle_outlined,
      'Line' => Icons.horizontal_rule,
      'Polygon' => Icons.pentagon_outlined,
      'PolyLine' => Icons.polyline_outlined,
      'Ink' => Icons.draw_outlined,
      'Stamp' => Icons.approval_outlined,
      'FileAttachment' => Icons.attach_file,
      _ => Icons.comment_outlined,
    };

/// Elenco dei commenti del documento, con risposte, stato e filtro.
class PannelloCommenti extends StatefulWidget {
  const PannelloCommenti({super.key, required this.doc, required this.controllo, required this.suScelta, this.selezionato, this.suApriAllegato});
  final DocumentoAperto doc;
  final ControlloVista controllo;
  final void Function(Annotazione a) suScelta;
  final Annotazione? selezionato;
  final void Function(Annotazione a)? suApriAllegato;

  @override
  State<PannelloCommenti> createState() => _PannelloCommentiState();
}

class _PannelloCommentiState extends State<PannelloCommenti> {
  String _filtro = '';
  List<Annotazione> _tutti = const [];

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
      _tutti = widget.doc.pdf.tuttiICommenti();
    } catch (_) {
      _tutti = const [];
    }
    if (mounted) setState(() {});
  }

  String _data(DateTime? d) {
    if (d == null) return '';
    String d2(int v) => v.toString().padLeft(2, '0');
    return '${d2(d.day)}/${d2(d.month)}/${d.year} ${d2(d.hour)}:${d2(d.minute)}';
  }

  Future<void> _rispondi(Annotazione a) async {
    final t = await chiediTesto(context, 'Rispondi', 'Risposta', conferma: 'Rispondi');
    if (t == null || t.trim().isEmpty) return;
    await widget.doc.modifica('Risposta', () => widget.doc.pdf.rispondi(a, t.trim(), autore: Impostazioni.istanza.autore.value), testoCambiato: false);
  }

  Future<void> _stato(Annotazione a, String s) async {
    await widget.doc.modifica('Stato', () => widget.doc.pdf.impostaStato(a, s, autore: Impostazioni.istanza.autore.value), testoCambiato: false);
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final principali = _tutti.where((a) => a.rispostaA == null && a.tipo != 'Popup').toList();
    final risposte = <int, List<Annotazione>>{};
    final stati = <int, String>{};
    for (final a in _tutti) {
      final r = a.rispostaA;
      if (r == null) continue;
      if (a.stato != null) {
        stati[r.numero] = a.stato!;
      } else {
        risposte.putIfAbsent(r.numero, () => []).add(a);
      }
    }
    final f = _filtro.toLowerCase();
    final visibili = principali.where((a) => f.isEmpty || a.contenuto.toLowerCase().contains(f) || a.autore.toLowerCase().contains(f) || a.oggetto.toLowerCase().contains(f)).toList();
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
        child: TextField(
          decoration: const InputDecoration(hintText: 'Filtra i commenti', prefixIcon: Icon(Icons.filter_list, size: 20)),
          onChanged: (t) => setState(() => _filtro = t),
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        child: Row(children: [Text('${visibili.length} commenti', style: tema.textTheme.bodySmall)]),
      ),
      const Divider(),
      Expanded(
        child: visibili.isEmpty
            ? Center(child: Text('Nessun commento.', style: tema.textTheme.bodySmall))
            : ListView.builder(
                itemCount: visibili.length,
                itemBuilder: (context, i) {
                  final a = visibili[i];
                  final sel = widget.selezionato?.rif.numero == a.rif.numero;
                  final colore = a.colore;
                  final testoMarcato = widget.doc.pdf.risolvi(a.d['Codex:Testo']);
                  final stato = stati[a.rif.numero];
                  final nuovaPagina = i == 0 || visibili[i - 1].pagina != a.pagina;
                  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (nuovaPagina)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                        child: Text('PAGINA ${widget.doc.etichette[a.pagina]}', style: tema.textTheme.labelSmall),
                      ),
                    Material(
                      color: sel ? tema.colorScheme.primary.withValues(alpha: 0.10) : Colors.transparent,
                      child: InkWell(
                        onTap: () => widget.suScelta(a),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Icon(iconaCommento(a.tipo), size: 18, color: colore == null ? null : Color(colore.argb)),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Row(children: [
                                  Flexible(child: Text(a.autore.isEmpty ? a.oggetto : a.autore, style: tema.textTheme.titleSmall, overflow: TextOverflow.ellipsis)),
                                  if (stato != null) ...[
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                      decoration: BoxDecoration(color: tema.colorScheme.secondary.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(6)),
                                      child: Text(const {'Accepted': 'Accettato', 'Rejected': 'Rifiutato', 'Cancelled': 'Annullato', 'Completed': 'Completato', 'None': 'Nessuno'}[stato] ?? stato, style: tema.textTheme.bodySmall),
                                    ),
                                  ],
                                ]),
                                Text(_data(a.data), style: tema.textTheme.bodySmall),
                                if (testoMarcato is PdfStringa && testoMarcato.testo != a.contenuto)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 3),
                                    child: Text('«${testoMarcato.testo}»', style: tema.textTheme.bodySmall?.copyWith(fontStyle: FontStyle.italic), maxLines: 3, overflow: TextOverflow.ellipsis),
                                  ),
                                if (a.contenuto.isNotEmpty)
                                  Padding(padding: const EdgeInsets.only(top: 3), child: Text(a.contenuto, style: tema.textTheme.bodyMedium)),
                                for (final r in risposte[a.rif.numero] ?? const <Annotazione>[])
                                  Padding(
                                    padding: const EdgeInsets.only(top: 6, left: 8),
                                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                      const Icon(Icons.subdirectory_arrow_right, size: 16),
                                      const SizedBox(width: 4),
                                      Expanded(
                                        child: Text.rich(TextSpan(children: [
                                          TextSpan(text: '${r.autore.isEmpty ? 'Risposta' : r.autore}: ', style: const TextStyle(fontWeight: FontWeight.w600)),
                                          TextSpan(text: r.contenuto),
                                        ]), style: tema.textTheme.bodySmall?.copyWith(color: tema.colorScheme.onSurface)),
                                      ),
                                    ]),
                                  ),
                              ]),
                            ),
                            PopupMenuButton<String>(
                              iconSize: 18,
                              tooltip: 'Azioni',
                              onSelected: (v) async {
                                switch (v) {
                                  case 'rispondi':
                                    await _rispondi(a);
                                  case 'modifica':
                                    final t = await chiediTesto(context, 'Commento', 'Testo', iniziale: a.contenuto, conferma: 'Salva');
                                    if (t != null) await widget.doc.modifica('Modifica commento', () => widget.doc.pdf.modificaContenuto(a, t), testoCambiato: false);
                                  case 'elimina':
                                    await widget.doc.modifica('Elimina commento', () => widget.doc.pdf.eliminaAnnotazione(a), testoCambiato: false);
                                  case 'allegato':
                                    widget.suApriAllegato?.call(a);
                                  default:
                                    if (v.startsWith('stato:')) await _stato(a, v.substring(6));
                                }
                              },
                              itemBuilder: (_) => [
                                const PopupMenuItem(value: 'rispondi', child: Text('Rispondi')),
                                const PopupMenuItem(value: 'modifica', child: Text('Modifica il testo')),
                                if (a.tipo == 'FileAttachment') const PopupMenuItem(value: 'allegato', child: Text('Salva l\'allegato…')),
                                const PopupMenuDivider(),
                                for (final s in const ['Accepted', 'Rejected', 'Cancelled', 'Completed', 'None'])
                                  PopupMenuItem(
                                    value: 'stato:$s',
                                    child: Text('Stato: ${const {'Accepted': 'Accettato', 'Rejected': 'Rifiutato', 'Cancelled': 'Annullato', 'Completed': 'Completato', 'None': 'Nessuno'}[s]}'),
                                  ),
                                const PopupMenuDivider(),
                                const PopupMenuItem(value: 'elimina', child: Text('Elimina')),
                              ],
                            ),
                          ]),
                        ),
                      ),
                    ),
                  ]);
                },
              ),
      ),
    ]);
  }
}
