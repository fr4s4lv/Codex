import 'package:flutter/material.dart';

import '../strumenti/commenti.dart';
import '../motore/annotazioni.dart' show Colore;
import '../motore/elementi.dart';
import '../strumenti/compila.dart';
import '../strumenti/modifica.dart';
import '../strumenti/prepara.dart';
import '../strumenti/redigi.dart';
import '../motore/moduli_creazione.dart' show NuovoCampo;

const coloriTavolozza = [
  0xFFFFE03A, 0xFFFFB13B, 0xFFFF7A7A, 0xFFFF6FD0, 0xFFB38BFF, 0xFF7FD3FF, 0xFF7CE08A, 0xFFBDBDBD, //
  0xFFD9261C, 0xFFE8701A, 0xFF1E6FD9, 0xFF0F8A4F, 0xFF6A1B9A, 0xFF00838F, 0xFF5D4037, 0xFF000000,
];

const timbriPredefiniti = ['APPROVATO', 'NON APPROVATO', 'BOZZA', 'DEFINITIVO', 'RISERVATO', 'VISTO', 'PER INFORMAZIONE', 'RICEVUTO', 'PAGATO', 'URGENTE', 'COPIA', 'ANNULLATO'];

class _BottoneColore extends StatelessWidget {
  const _BottoneColore({required this.colore, required this.suScelta, this.tooltip = 'Colore', this.nessuno = false});
  final int? colore;
  final void Function(int? c) suScelta;
  final String tooltip;
  final bool nessuno;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<int>(
      tooltip: tooltip,
      onSelected: (v) => suScelta(v == 0 ? null : v),
      itemBuilder: (_) => [
        PopupMenuItem(
          enabled: false,
          child: SizedBox(
            width: 232,
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              if (nessuno)
                InkWell(
                  onTap: () => Navigator.pop(context, 0),
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.black38)),
                    child: const Icon(Icons.block, size: 16, color: Colors.black45),
                  ),
                ),
              for (final c in coloriTavolozza)
                InkWell(
                  onTap: () => Navigator.pop(context, c),
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(color: Color(c), shape: BoxShape.circle, border: Border.all(color: c == colore ? Colors.black : Colors.black12, width: c == colore ? 2 : 1)),
                  ),
                ),
            ]),
          ),
        ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        child: Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            color: colore == null ? null : Color(colore!),
            shape: BoxShape.circle,
            border: Border.all(color: Colors.black26),
          ),
          child: colore == null ? const Icon(Icons.block, size: 16) : null,
        ),
      ),
    );
  }
}

Widget _separatore() => const SizedBox(height: 28, child: VerticalDivider(width: 18));

class TavolozzaCommenti extends StatelessWidget {
  const TavolozzaCommenti({super.key, required this.gestore});
  final GestoreCommenti gestore;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: gestore,
      builder: (context, _) {
        final t = gestore.strumento;
        final s = gestore.stile(t);
        final haSpessore = const {TipoStrumento.rettangolo, TipoStrumento.ellisse, TipoStrumento.linea, TipoStrumento.freccia, TipoStrumento.poligono, TipoStrumento.spezzata, TipoStrumento.matita}.contains(t);
        final haRiempimento = const {TipoStrumento.rettangolo, TipoStrumento.ellisse, TipoStrumento.poligono}.contains(t);
        final haColore = t != TipoStrumento.seleziona && t != TipoStrumento.gomma && t != TipoStrumento.allegato;
        return Material(
          color: Theme.of(context).colorScheme.surface,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(children: [
              for (final k in TipoStrumento.values) ...[
                if (k == TipoStrumento.evidenzia || k == TipoStrumento.nota || k == TipoStrumento.rettangolo || k == TipoStrumento.matita || k == TipoStrumento.timbro) _separatore(),
                IconButton(
                  tooltip: nomiStrumenti[k],
                  isSelected: t == k,
                  style: IconButton.styleFrom(
                    backgroundColor: t == k ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.14) : null,
                  ),
                  icon: Icon(iconeStrumenti[k], size: 21),
                  onPressed: () => gestore.scegli(k),
                ),
              ],
              _separatore(),
              if (haColore)
                _BottoneColore(
                  colore: s.colore,
                  suScelta: (c) {
                    if (c == null) return;
                    s.colore = c;
                    gestore.salvaStile(t);
                  },
                ),
              if (haRiempimento || t == TipoStrumento.testo)
                _BottoneColore(
                  tooltip: t == TipoStrumento.testo ? 'Bordo' : 'Riempimento',
                  nessuno: true,
                  colore: s.riempimento,
                  suScelta: (c) {
                    s.riempimento = c;
                    gestore.salvaStile(t);
                  },
                ),
              if (haSpessore)
                PopupMenuButton<double>(
                  tooltip: 'Spessore',
                  onSelected: (v) {
                    s.spessore = v;
                    gestore.salvaStile(t);
                  },
                  itemBuilder: (_) => [
                    for (final v in const [0.5, 1.0, 1.5, 2.0, 3.0, 4.0, 6.0, 8.0, 12.0])
                      CheckedPopupMenuItem(value: v, checked: v == s.spessore, child: Row(children: [Container(width: 40, height: v.clamp(1, 12), color: Colors.black87), const SizedBox(width: 10), Text('$v pt')])),
                  ],
                  child: Padding(padding: const EdgeInsets.all(10), child: Row(children: [const Icon(Icons.line_weight, size: 20), const SizedBox(width: 4), Text('${s.spessore}')])),
                ),
              if (haSpessore)
                IconButton(
                  tooltip: 'Tratteggio',
                  isSelected: s.tratteggio,
                  icon: const Icon(Icons.more_horiz),
                  onPressed: () {
                    s.tratteggio = !s.tratteggio;
                    gestore.salvaStile(t);
                  },
                ),
              if (haColore)
                PopupMenuButton<double>(
                  tooltip: 'Opacità',
                  onSelected: (v) {
                    s.opacita = v;
                    gestore.salvaStile(t);
                  },
                  itemBuilder: (_) => [for (final v in const [1.0, 0.8, 0.6, 0.5, 0.4, 0.25]) CheckedPopupMenuItem(value: v, checked: v == s.opacita, child: Text('${(v * 100).round()}%'))],
                  child: Padding(padding: const EdgeInsets.all(10), child: Row(children: [const Icon(Icons.opacity, size: 20), const SizedBox(width: 4), Text('${(s.opacita * 100).round()}%')])),
                ),
              if (t == TipoStrumento.testo) ...[
                PopupMenuButton<String>(
                  tooltip: 'Carattere',
                  onSelected: (v) {
                    s.famiglia = v;
                    gestore.salvaStile(t);
                  },
                  itemBuilder: (_) => [for (final f in const ['Helvetica', 'Times', 'Courier']) CheckedPopupMenuItem(value: f, checked: f == s.famiglia, child: Text(f))],
                  child: Padding(padding: const EdgeInsets.all(10), child: Text(s.famiglia)),
                ),
                PopupMenuButton<double>(
                  tooltip: 'Dimensione',
                  onSelected: (v) {
                    s.dimensioneTesto = v;
                    gestore.salvaStile(t);
                  },
                  itemBuilder: (_) => [for (final v in const [8.0, 9.0, 10.0, 11.0, 12.0, 14.0, 16.0, 18.0, 20.0, 24.0, 28.0, 36.0, 48.0]) CheckedPopupMenuItem(value: v, checked: v == s.dimensioneTesto, child: Text('${v.round()} pt'))],
                  child: Padding(padding: const EdgeInsets.all(10), child: Text('${s.dimensioneTesto.round()} pt')),
                ),
              ],
              if (t == TipoStrumento.timbro) ...[
                PopupMenuButton<String>(
                  tooltip: 'Timbro',
                  onSelected: (v) {
                    gestore.timbro = v;
                    gestore.aggiorna();
                  },
                  itemBuilder: (_) => [for (final v in timbriPredefiniti) CheckedPopupMenuItem(value: v, checked: v == gestore.timbro, child: Text(v))],
                  child: Padding(padding: const EdgeInsets.all(10), child: Row(children: [Text(gestore.timbro), const Icon(Icons.arrow_drop_down)])),
                ),
                FilterChip(
                  label: const Text('Con nome e data'),
                  selected: gestore.timbroConData,
                  onSelected: (v) {
                    gestore.timbroConData = v;
                    gestore.aggiorna();
                  },
                ),
              ],
              if (t == TipoStrumento.poligono || t == TipoStrumento.spezzata)
                TextButton.icon(onPressed: gestore.chiudiPoligono, icon: const Icon(Icons.check), label: const Text('Termina (doppio tocco)')),
              const SizedBox(width: 8),
              Text(_suggerimento(t), style: Theme.of(context).textTheme.bodySmall),
            ]),
          ),
        );
      },
    );
  }

  String _suggerimento(TipoStrumento t) => switch (t) {
        TipoStrumento.seleziona => 'Toccare un commento per selezionarlo, trascinarlo per spostarlo, doppio tocco per modificarlo.',
        TipoStrumento.evidenzia || TipoStrumento.sottolinea || TipoStrumento.barra || TipoStrumento.ondulato => 'Trascinare sul testo.',
        TipoStrumento.nota || TipoStrumento.timbro || TipoStrumento.allegato => 'Toccare il punto della pagina.',
        TipoStrumento.poligono || TipoStrumento.spezzata => 'Toccare i vertici, doppio tocco per finire.',
        TipoStrumento.gomma => 'Toccare o strofinare i commenti da cancellare.',
        TipoStrumento.matita => 'Disegnare con il dito, la penna o il mouse. Due dita per scorrere.',
        _ => 'Trascinare sulla pagina. Due dita per scorrere.',
      };
}

class TavolozzaCompila extends StatelessWidget {
  const TavolozzaCompila({super.key, required this.gestore});
  final GestoreCompila gestore;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: gestore,
      builder: (context, _) {
        final t = gestore.strumento;
        return Material(
          color: Theme.of(context).colorScheme.surface,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(children: [
              for (final k in StrumentoCompila.values) ...[
                if (k == StrumentoCompila.testo || k == StrumentoCompila.firma) _separatore(),
                IconButton(
                  tooltip: nomiCompila[k],
                  isSelected: t == k,
                  style: IconButton.styleFrom(backgroundColor: t == k ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.14) : null),
                  icon: Icon(iconeCompila[k], size: 21),
                  onPressed: () => gestore.scegli(k),
                ),
              ],
              _separatore(),
              _BottoneColore(
                colore: gestore.colore,
                suScelta: (c) {
                  if (c == null) return;
                  gestore.colore = c;
                  gestore.aggiorna();
                },
              ),
              IconButton(
                tooltip: 'Più piccolo',
                icon: const Icon(Icons.text_decrease),
                onPressed: () {
                  gestore.dimensioneTesto = (gestore.dimensioneTesto - 1).clamp(6, 72);
                  gestore.aggiorna();
                },
              ),
              Text('${gestore.dimensioneTesto.round()} pt'),
              IconButton(
                tooltip: 'Più grande',
                icon: const Icon(Icons.text_increase),
                onPressed: () {
                  gestore.dimensioneTesto = (gestore.dimensioneTesto + 1).clamp(6, 72);
                  gestore.aggiorna();
                },
              ),
              _separatore(),
              FilterChip(
                label: Text('Evidenzia i campi (${gestore.campi.length})'),
                selected: gestore.evidenziaCampi,
                onSelected: (v) {
                  gestore.evidenziaCampi = v;
                  gestore.aggiorna();
                },
              ),
              const SizedBox(width: 8),
              Text(switch (t) {
                StrumentoCompila.campi => gestore.campi.isEmpty ? 'Il documento non ha campi: usare gli strumenti per scrivere sulla pagina.' : 'Toccare un campo per compilarlo; Tab passa al successivo.',
                StrumentoCompila.firma || StrumentoCompila.iniziali => 'Toccare dove firmare (o un campo firma).',
                _ => 'Toccare il punto della pagina.',
              }, style: Theme.of(context).textTheme.bodySmall),
            ]),
          ),
        );
      },
    );
  }
}

class TavolozzaModifica extends StatelessWidget {
  const TavolozzaModifica({
    super.key,
    required this.gestore,
    required this.suTrovaSostituisci,
    required this.suSostituisciImmagine,
    required this.suRitaglia,
    required this.suStileTracciato,
    required this.suCaratteri,
  });
  final GestoreModifica gestore;
  final VoidCallback suTrovaSostituisci;
  final VoidCallback suSostituisciImmagine, suRitaglia, suStileTracciato, suCaratteri;

  static const _colori = [null, 0xFF000000, 0xFF666666, 0xFFFFFFFF, 0xFFD9261C, 0xFFE8701A, 0xFFF2C12E, 0xFF0F8A4F, 0xFF1E6FD9, 0xFF6A1B9A];

  Widget _sceltaColore(BuildContext context, String t, IconData icona, Colore? attuale, ValueChanged<Colore?> f) => PopupMenuButton<int>(
        tooltip: t,
        onSelected: (c) => f(c == 0 ? null : Colore.argb(c)),
        itemBuilder: (_) => [
          for (final c in _colori)
            PopupMenuItem(
              value: c ?? 0,
              child: Row(children: [
                Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(color: c == null ? null : Color(c), border: Border.all(color: Colors.black26), borderRadius: BorderRadius.circular(4)),
                  child: c == null ? const Icon(Icons.block, size: 16, color: Colors.red) : null,
                ),
                const SizedBox(width: 10),
                Text(c == null ? 'Nessuno' : '#${(c & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}'),
              ]),
            ),
        ],
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Stack(alignment: Alignment.bottomCenter, children: [
            Icon(icona, size: 21),
            Container(width: 18, height: 3, color: attuale == null ? Colors.transparent : Color(attuale.argb)),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: gestore,
      builder: (context, _) {
        final t = gestore.strumento;
        final e = gestore.elementoScelto, b = gestore.bloccoScelto;
        final multi = gestore.selezioneMultipla;
        final immagine = e != null && (e.tipo == TipoElemento.immagine || e.tipo == TipoElemento.immagineInLinea || e.tipo == TipoElemento.modulo);
        final tema = Theme.of(context);
        return Material(
          color: tema.colorScheme.surface,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(children: [
              for (final k in StrumentoModifica.values) _bottoneStrumento(context, scelto: t == k, icona: iconeModifica[k]!, tooltip: nomiModifica[k]!, suPremi: () => gestore.scegli(k)),
              _separatore(),
              if (t == StrumentoModifica.forma) ...[
                for (final f in nomiForme.entries)
                  _bottoneStrumento(context, scelto: gestore.forma == f.key, icona: f.value.$2, tooltip: f.value.$1, suPremi: () {
                    gestore.forma = f.key;
                    gestore.aggiornaOpzioni();
                  }),
                _sceltaColore(context, 'Colore del contorno', Icons.border_color_outlined, gestore.coloreTratto, (c) {
                  gestore.coloreTratto = c;
                  gestore.aggiornaOpzioni();
                }),
                _sceltaColore(context, 'Colore del riempimento', Icons.format_color_fill, gestore.coloreRiempimento, (c) {
                  gestore.coloreRiempimento = c;
                  gestore.aggiornaOpzioni();
                }),
                PopupMenuButton<double>(
                  tooltip: 'Spessore del contorno',
                  onSelected: (v) {
                    gestore.spessoreForma = v;
                    gestore.aggiornaOpzioni();
                  },
                  itemBuilder: (_) => [for (final v in const [0.5, 1.0, 1.5, 2.0, 3.0, 4.0, 6.0, 8.0]) CheckedPopupMenuItem(value: v, checked: gestore.spessoreForma == v, child: Text('$v pt'))],
                  child: Padding(padding: const EdgeInsets.all(8), child: Row(children: [const Icon(Icons.line_weight, size: 21), Text(' ${gestore.spessoreForma}')])),
                ),
                _bottoneStrumento(context, scelto: gestore.tratteggio, icona: Icons.more_horiz, tooltip: 'Tratteggio', suPremi: () {
                  gestore.tratteggio = !gestore.tratteggio;
                  gestore.aggiornaOpzioni();
                }),
                _separatore(),
              ],
              if (multi) ...[
                Text('${gestore.quantiScelti} scelti', style: tema.textTheme.labelLarge),
                PopupMenuButton<Allinea>(
                  tooltip: 'Allinea',
                  onSelected: gestore.allinea,
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: Allinea.sinistra, child: ListTile(leading: Icon(Icons.align_horizontal_left), title: Text('A sinistra'))),
                    PopupMenuItem(value: Allinea.centroOrizzontale, child: ListTile(leading: Icon(Icons.align_horizontal_center), title: Text('Al centro (orizzontale)'))),
                    PopupMenuItem(value: Allinea.destra, child: ListTile(leading: Icon(Icons.align_horizontal_right), title: Text('A destra'))),
                    PopupMenuItem(value: Allinea.alto, child: ListTile(leading: Icon(Icons.align_vertical_top), title: Text('In alto'))),
                    PopupMenuItem(value: Allinea.centroVerticale, child: ListTile(leading: Icon(Icons.align_vertical_center), title: Text('Al centro (verticale)'))),
                    PopupMenuItem(value: Allinea.basso, child: ListTile(leading: Icon(Icons.align_vertical_bottom), title: Text('In basso'))),
                  ],
                  child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.align_horizontal_left, size: 21)),
                ),
                if (gestore.quantiScelti >= 3) ...[
                  IconButton(tooltip: 'Distribuisci in orizzontale', icon: const Icon(Icons.horizontal_distribute), onPressed: () => gestore.distribuisci(orizzontale: true)),
                  IconButton(tooltip: 'Distribuisci in verticale', icon: const Icon(Icons.vertical_distribute), onPressed: () => gestore.distribuisci(orizzontale: false)),
                ],
                if (gestore.elementiScelti.length > 1 && gestore.blocchiScelti.isEmpty) IconButton(tooltip: 'Raggruppa (Ctrl+G)', icon: const Icon(Icons.group_work_outlined), onPressed: gestore.raggruppa),
                _separatore(),
              ],
              if (gestore.puoSeparare) IconButton(tooltip: 'Separa il gruppo (Ctrl+Maiusc+G)', icon: const Icon(Icons.workspaces_outlined), onPressed: gestore.separa),
              if (gestore.haSelezione) ...[
                IconButton(tooltip: 'Copia', icon: const Icon(Icons.copy), onPressed: gestore.copia),
                IconButton(tooltip: 'Taglia', icon: const Icon(Icons.content_cut), onPressed: gestore.taglia),
                IconButton(tooltip: 'Duplica', icon: const Icon(Icons.control_point_duplicate), onPressed: gestore.duplica),
              ],
              if (gestore.puoIncollare) IconButton(tooltip: 'Incolla (anche da un\'altra pagina o un altro documento)', icon: const Icon(Icons.content_paste), onPressed: () => gestore.incolla()),
              if (gestore.haSelezione && multi) IconButton(tooltip: 'Elimina', icon: const Icon(Icons.delete_outline), onPressed: gestore.elimina),
              if (b != null) ...[
                _separatore(),
                TextButton.icon(onPressed: b.modificabile || b.riconosciuto ? () => gestore.apriEditor(b) : null, icon: const Icon(Icons.edit, size: 20), label: const Text('Modifica il testo')),
                IconButton(tooltip: 'Elimina il testo', icon: const Icon(Icons.delete_outline), onPressed: gestore.elimina),
              ],
              if (e != null) ...[
                _separatore(),
                IconButton(tooltip: 'Ruota a sinistra', icon: const Icon(Icons.rotate_left), onPressed: () => gestore.operazioneElemento('Ruota', (p, x) => gestore.doc.pdf.ruotaElemento(p, x, -90))),
                IconButton(tooltip: 'Ruota a destra', icon: const Icon(Icons.rotate_right), onPressed: () => gestore.operazioneElemento('Ruota', (p, x) => gestore.doc.pdf.ruotaElemento(p, x, 90))),
                IconButton(tooltip: 'Capovolgi in orizzontale', icon: const Icon(Icons.flip), onPressed: () => gestore.operazioneElemento('Capovolgi', (p, x) => gestore.doc.pdf.capovolgiElemento(p, x))),
                IconButton(
                    tooltip: 'Capovolgi in verticale',
                    icon: const RotatedBox(quarterTurns: 1, child: Icon(Icons.flip)),
                    onPressed: () => gestore.operazioneElemento('Capovolgi', (p, x) => gestore.doc.pdf.capovolgiElemento(p, x, orizzontale: false))),
                if (immagine) IconButton(tooltip: 'Ritaglia', icon: const Icon(Icons.crop), onPressed: suRitaglia),
                if (e.tipo == TipoElemento.immagine) IconButton(tooltip: 'Sostituisci l\'immagine', icon: const Icon(Icons.swap_horiz), onPressed: suSostituisciImmagine),
                if (e.tipo == TipoElemento.tracciato) IconButton(tooltip: 'Colore e spessore', icon: const Icon(Icons.palette_outlined), onPressed: suStileTracciato),
                IconButton(tooltip: 'Porta in primo piano', icon: const Icon(Icons.flip_to_front), onPressed: () => gestore.operazioneElemento('Primo piano', (p, x) => gestore.doc.pdf.ordineElemento(p, x, primoPiano: true))),
                IconButton(tooltip: 'Porta sullo sfondo', icon: const Icon(Icons.flip_to_back), onPressed: () => gestore.operazioneElemento('Sfondo', (p, x) => gestore.doc.pdf.ordineElemento(p, x, primoPiano: false))),
                IconButton(tooltip: 'Elimina', icon: const Icon(Icons.delete_outline), onPressed: gestore.elimina),
              ],
              _separatore(),
              _bottoneStrumento(context, scelto: gestore.guide, icona: Icons.straighten, tooltip: 'Guide magnetiche', suPremi: () {
                gestore.guide = !gestore.guide;
                gestore.aggiornaOpzioni();
              }),
              _bottoneStrumento(context, scelto: gestore.griglia, icona: Icons.grid_4x4, tooltip: 'Griglia (5 mm)', suPremi: () {
                gestore.griglia = !gestore.griglia;
                gestore.aggiornaOpzioni();
              }),
              _separatore(),
              TextButton.icon(onPressed: suTrovaSostituisci, icon: const Icon(Icons.find_replace, size: 20), label: const Text('Trova e sostituisci')),
              TextButton.icon(onPressed: suCaratteri, icon: const Icon(Icons.font_download_outlined, size: 20), label: const Text('Caratteri del documento')),
              const SizedBox(width: 8),
              Text(switch (t) {
                StrumentoModifica.seleziona => 'Toccare un testo o un oggetto (Maiusc per sceglierne più d\'uno, o trascinare un riquadro); doppio tocco per modificare il testo.',
                StrumentoModifica.aggiungiTesto => 'Toccare dove scrivere, o trascinare per dare la larghezza.',
                StrumentoModifica.aggiungiImmagine => 'Toccare o trascinare un riquadro per l\'immagine.',
                StrumentoModifica.forma => 'Trascinare per disegnare la forma (Maiusc: proporzioni fisse, linee a 45°).',
                StrumentoModifica.collegamento => 'Trascinare il riquadro del collegamento.',
                StrumentoModifica.riconosci => 'Trascinare un riquadro attorno a qualche parola per riconoscerne il carattere.',
              }, style: tema.textTheme.bodySmall),
            ]),
          ),
        );
      },
    );
  }
}

class _Azione extends StatelessWidget {
  const _Azione(this.icona, this.testo, this.suPremi, {this.attiva = true});
  final IconData icona;
  final String testo;
  final VoidCallback? suPremi;
  final bool attiva;

  @override
  Widget build(BuildContext context) => TextButton.icon(onPressed: attiva ? suPremi : null, icon: Icon(icona, size: 19), label: Text(testo));
}

Widget _bottoneStrumento(BuildContext context, {required bool scelto, required IconData icona, required String tooltip, required VoidCallback suPremi}) => IconButton(
      tooltip: tooltip,
      isSelected: scelto,
      style: IconButton.styleFrom(backgroundColor: scelto ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.14) : null),
      icon: Icon(icona, size: 21),
      onPressed: suPremi,
    );

class TavolozzaPrepara extends StatelessWidget {
  const TavolozzaPrepara({
    super.key,
    required this.gestore,
    required this.suProprieta,
    required this.suRiconosci,
    required this.suAppiattisci,
    required this.suCalcola,
  });
  final GestorePreparaModulo gestore;
  final VoidCallback suProprieta, suRiconosci, suAppiattisci, suCalcola;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: gestore,
      builder: (context, _) {
        final sel = gestore.selezionato != null;
        return Material(
          color: Theme.of(context).colorScheme.surface,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(children: [
              _bottoneStrumento(context, scelto: gestore.strumento == null, icona: Icons.near_me_outlined, tooltip: 'Seleziona e sposta i campi', suPremi: () => gestore.scegli(null)),
              _separatore(),
              for (final t in NuovoCampo.values)
                _bottoneStrumento(context, scelto: gestore.strumento == t, icona: iconeNuoviCampi[t]!, tooltip: nomiNuoviCampi[t]!, suPremi: () => gestore.scegli(t)),
              _separatore(),
              _Azione(Icons.tune, 'Proprietà', suProprieta, attiva: sel),
              _Azione(Icons.copy_all_outlined, 'Duplica', gestore.duplicaSelezionato, attiva: sel),
              _Azione(Icons.delete_outline, 'Elimina', gestore.eliminaSelezionato, attiva: sel),
              _separatore(),
              _Azione(Icons.auto_fix_high, 'Riconosci i campi', suRiconosci),
              _Azione(Icons.calculate_outlined, 'Ricalcola', suCalcola),
              _Azione(Icons.layers_clear_outlined, 'Appiattisci…', suAppiattisci),
              const SizedBox(width: 8),
              Text('${gestore.campi.length} campi', style: Theme.of(context).textTheme.bodySmall),
            ]),
          ),
        );
      },
    );
  }
}

class TavolozzaProteggi extends StatelessWidget {
  const TavolozzaProteggi({
    super.key,
    required this.gestore,
    required this.segni,
    required this.protetto,
    required this.suCercaRedigi,
    required this.suApplica,
    required this.suFirme,
    required this.suIdDigitali,
    required this.suProteggi,
    required this.suTogliProtezione,
    required this.suPulisci,
    required this.suAppiattisci,
  });
  final GestoreRedazione gestore;
  final int segni;
  final bool protetto;
  final VoidCallback suCercaRedigi, suApplica, suFirme, suIdDigitali, suProteggi, suTogliProtezione, suPulisci, suAppiattisci;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: gestore,
      builder: (context, _) {
        final s = gestore.strumento;
        return Material(
          color: Theme.of(context).colorScheme.surface,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(children: [
              _bottoneStrumento(context, scelto: s == StrumentoRedazione.testo, icona: Icons.format_strikethrough, tooltip: 'Segna il testo da redigere', suPremi: () => gestore.scegli(StrumentoRedazione.testo)),
              _bottoneStrumento(context, scelto: s == StrumentoRedazione.area, icona: Icons.crop_square, tooltip: 'Segna un\'area da redigere', suPremi: () => gestore.scegli(StrumentoRedazione.area)),
              _bottoneStrumento(context, scelto: s == StrumentoRedazione.seleziona, icona: Icons.near_me_outlined, tooltip: 'Seleziona i segni', suPremi: () => gestore.scegli(StrumentoRedazione.seleziona)),
              if (gestore.selezionata != null) _Azione(Icons.delete_outline, 'Togli il segno', gestore.eliminaSelezionata),
              _Azione(Icons.manage_search, 'Cerca e redigi…', suCercaRedigi),
              FilledButton.tonalIcon(onPressed: segni > 0 ? suApplica : null, icon: const Icon(Icons.gavel, size: 18), label: Text(segni > 0 ? 'Applica ($segni)' : 'Applica')),
              _separatore(),
              _bottoneStrumento(context, scelto: s == StrumentoRedazione.firma, icona: Icons.verified_outlined, tooltip: 'Firma con certificato: disegnare il riquadro o toccare un campo firma', suPremi: () => gestore.scegli(StrumentoRedazione.firma)),
              _Azione(Icons.fact_check_outlined, 'Firme', suFirme),
              _Azione(Icons.badge_outlined, 'ID digitali…', suIdDigitali),
              _separatore(),
              if (protetto) _Azione(Icons.lock_open_outlined, 'Togli la protezione', suTogliProtezione) else _Azione(Icons.lock_outline, 'Proteggi con password…', suProteggi),
              _Azione(Icons.cleaning_services_outlined, 'Togli i dati nascosti…', suPulisci),
              _Azione(Icons.layers_clear_outlined, 'Appiattisci…', suAppiattisci),
            ]),
          ),
        );
      },
    );
  }
}
