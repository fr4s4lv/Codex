import 'package:flutter/material.dart';

/// Colori delle categorie di strumenti (come le rubriche colorate dei codici).
class ColoriStrumenti {
  static const rosso = Color(0xFFB8342A);
  static const blu = Color(0xFF2E5AA8);
  static const verde = Color(0xFF1F7A55);
  static const viola = Color(0xFF6A3FA0);
  static const arancio = Color(0xFFC46A16);
  static const azzurro = Color(0xFF0F7C8C);
  static const oro = Color(0xFF9A7A1B);
  static const grigio = Color(0xFF55607A);
  static const porpora = Color(0xFF9C2F6B);
  static const smeraldo = Color(0xFF2B8A6E);
  static const mattone = Color(0xFF8E4A2E);
  static const indaco = Color(0xFF3F4FA8);
}

/// Riquadro con icona colorata, titolo e descrizione; si solleva al passaggio del mouse.
class Riquadro extends StatefulWidget {
  const Riquadro({super.key, required this.icona, required this.titolo, this.descrizione, required this.colore, required this.suTocco, this.larghezza, this.altezza, this.compatto = false});
  final IconData icona;
  final String titolo;
  final String? descrizione;
  final Color colore;
  final VoidCallback? suTocco;
  final double? larghezza;

  /// Altezza fissa: nelle griglie tutti i riquadri restano uguali.
  final double? altezza;
  final bool compatto;

  @override
  State<Riquadro> createState() => _RiquadroState();
}

class _RiquadroState extends State<Riquadro> {
  bool _sopra = false;

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final scuro = tema.brightness == Brightness.dark;
    final c = widget.colore;
    final chiaro = Color.lerp(c, Colors.white, scuro ? 0.35 : 0)!;
    final contenuto = widget.compatto
        ? Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
            _Icona(icona: widget.icona, colore: chiaro, lato: 46),
            const SizedBox(height: 10),
            Text(widget.titolo, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: tema.textTheme.titleSmall),
          ])
        : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _Icona(icona: widget.icona, colore: chiaro, lato: 44),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(widget.titolo, style: tema.textTheme.titleMedium),
                if (widget.descrizione != null) ...[
                  const SizedBox(height: 3),
                  Text(widget.descrizione!, style: tema.textTheme.bodySmall, maxLines: 3, overflow: TextOverflow.ellipsis),
                ],
              ]),
            ),
          ]);
    return SizedBox(
      width: widget.larghezza,
      height: widget.altezza,
      child: MouseRegion(
        onEnter: (_) => setState(() => _sopra = true),
        onExit: (_) => setState(() => _sopra = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          transform: Matrix4.translationValues(0, _sopra ? -2 : 0, 0),
          decoration: BoxDecoration(
            color: scuro ? const Color(0xFF1C2433) : Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: _sopra ? chiaro.withValues(alpha: 0.5) : tema.colorScheme.outlineVariant),
            boxShadow: [
              BoxShadow(color: (scuro ? Colors.black : c).withValues(alpha: _sopra ? 0.18 : 0.07), blurRadius: _sopra ? 22 : 12, offset: Offset(0, _sopra ? 8 : 4)),
            ],
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: widget.suTocco,
              child: Padding(padding: EdgeInsets.all(widget.compatto ? 14 : 16), child: widget.altezza == null ? contenuto : Center(child: contenuto)),
            ),
          ),
        ),
      ),
    );
  }
}

class _Icona extends StatelessWidget {
  const _Icona({required this.icona, required this.colore, required this.lato});
  final IconData icona;
  final Color colore;
  final double lato;

  @override
  Widget build(BuildContext context) => Container(
        width: lato,
        height: lato,
        decoration: BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [colore, Color.lerp(colore, Colors.black, 0.25)!]),
          borderRadius: BorderRadius.circular(lato * 0.3),
          boxShadow: [BoxShadow(color: colore.withValues(alpha: 0.35), blurRadius: 8, offset: const Offset(0, 3))],
        ),
        child: Icon(icona, color: Colors.white, size: lato * 0.52),
      );
}

/// Intestazione di una sezione: titolo grande e, a destra, eventuali comandi.
class TitoloSezione extends StatelessWidget {
  const TitoloSezione(this.testo, {super.key, this.azioni = const []});
  final String testo;
  final List<Widget> azioni;

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 22, bottom: 10),
      child: Row(children: [
        Text(testo, style: tema.textTheme.titleLarge),
        const SizedBox(width: 10),
        Expanded(child: Container(height: 1, color: tema.colorScheme.outlineVariant)),
        ...azioni,
      ]),
    );
  }
}

/// Gruppo di strumenti con titolo e riquadri, per il pannello «Tutti gli strumenti».
class GruppoStrumenti {
  final String titolo;
  final List<(IconData, String, String, VoidCallback)> voci;
  final Color colore;
  const GruppoStrumenti(this.titolo, this.colore, this.voci);
}

/// Pannello «Tutti gli strumenti»: riquadri raggruppati per categoria.
Future<void> mostraTuttiGliStrumenti(BuildContext context, List<GruppoStrumenti> gruppi) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    constraints: const BoxConstraints(maxWidth: 1000),
    builder: (ctx) {
      final largo = MediaQuery.sizeOf(ctx).width >= 700;
      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.8,
        maxChildSize: 0.95,
        builder: (ctx, scorri) => ListView(
          controller: scorri,
          padding: EdgeInsets.fromLTRB(largo ? 28 : 16, 0, largo ? 28 : 16, 28),
          children: [
            Text('Tutti gli strumenti', style: Theme.of(ctx).textTheme.headlineMedium),
            for (final g in gruppi) ...[
              TitoloSezione(g.titolo),
              LayoutBuilder(builder: (ctx, v) {
                final colonne = (v.maxWidth / 290).floor().clamp(1, 4);
                final l = (v.maxWidth - (colonne - 1) * 12) / colonne;
                return Wrap(spacing: 12, runSpacing: 12, children: [
                  for (final (icona, titolo, descrizione, azione) in g.voci)
                    Riquadro(
                      icona: icona,
                      titolo: titolo,
                      descrizione: descrizione,
                      colore: g.colore,
                      larghezza: l,
                      suTocco: () {
                        Navigator.pop(ctx);
                        azione();
                      },
                    ),
                ]);
              }),
            ],
          ],
        ),
      );
    },
  );
}
