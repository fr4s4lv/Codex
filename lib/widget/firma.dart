import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../servizi/biblioteca.dart';

/// Sceglie una firma (o le iniziali) salvata, oppure ne crea una nuova.
Future<Map<String, dynamic>?> scegliFirma(BuildContext context, String tipo) async {
  final imp = Impostazioni.istanza;
  final salvate = imp.firme.value.where((f) => f['tipo'] == tipo).toList();
  if (salvate.isEmpty) return creaFirma(context, tipo);
  return showDialog<Map<String, dynamic>>(
    context: context,
    builder: (ctx) => StatefulBuilder(builder: (ctx, aggiorna) {
      final elenco = imp.firme.value.where((f) => f['tipo'] == tipo).toList();
      return AlertDialog(
        title: Text(tipo == 'firma' ? 'Firma' : 'Iniziali'),
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final f in elenco)
              Card(
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => Navigator.pop(ctx, f),
                  child: Row(children: [
                    Expanded(
                      child: SizedBox(
                        height: 80,
                        child: CustomPaint(painter: _PitturaFirma(_tratti(f), Color((f['colore'] as int?) ?? 0xFF10204A), proporzione: ((f['proporzione'] as num?) ?? 3).toDouble())),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Elimina',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () {
                        imp.firme.value = imp.firme.value.where((x) => !identical(x, f)).toList();
                        aggiorna(() {});
                      },
                    ),
                  ]),
                ),
              ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          FilledButton.icon(
            icon: const Icon(Icons.add),
            onPressed: () async {
              final n = await creaFirma(ctx, tipo);
              if (n != null && ctx.mounted) Navigator.pop(ctx, n);
            },
            label: Text(tipo == 'firma' ? 'Nuova firma' : 'Nuove iniziali'),
          ),
        ],
      );
    }),
  );
}

List<List<Offset>> _tratti(Map<String, dynamic> f) => [
      for (final t in (f['tratti'] as List)) [for (final p in (t as List)) Offset(((p as List)[0] as num).toDouble(), (p[1] as num).toDouble())]
    ];

/// Riquadro per disegnare la firma con il dito, la penna o il mouse.
Future<Map<String, dynamic>?> creaFirma(BuildContext context, String tipo) {
  final tratti = <List<Offset>>[];
  var colore = 0xFF10204A;
  var salva = true;
  return showDialog<Map<String, dynamic>>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(builder: (ctx, aggiorna) {
      const proporzione = 3.0;
      return AlertDialog(
        title: Text(tipo == 'firma' ? 'Disegnare la firma' : 'Disegnare le iniziali'),
        content: SizedBox(
          width: 540,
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
                    child: CustomPaint(
                      painter: _PitturaFirma(tratti, Color(colore), proporzione: proporzione, guida: true),
                      size: Size.infinite,
                    ),
                  ),
                );
              }),
            ),
            const SizedBox(height: 12),
            Row(children: [
              for (final c in const [0xFF10204A, 0xFF000000, 0xFF1565C0, 0xFFB71C1C])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: InkWell(
                    onTap: () => aggiorna(() => colore = c),
                    customBorder: const CircleBorder(),
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(color: Color(c), shape: BoxShape.circle, border: Border.all(color: c == colore ? Colors.amber : Colors.transparent, width: 3)),
                    ),
                  ),
                ),
              const Spacer(),
              TextButton.icon(onPressed: () => aggiorna(tratti.clear), icon: const Icon(Icons.refresh), label: const Text('Cancella')),
            ]),
            CheckboxListTile(
              value: salva,
              onChanged: (v) => aggiorna(() => salva = v ?? true),
              title: const Text('Salvare per riutilizzarla'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
            ),
          ]),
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
                    final f = <String, dynamic>{
                      'tipo': tipo,
                      'colore': colore,
                      'spessore': 1.6,
                      'proporzione': (w + 2 * m) / (h + 2 * m),
                      'tratti': [
                        for (final t in tratti)
                          [for (final p in t) [((p.dx - x0) * proporzione + m) / (w + 2 * m), ((p.dy - y0) + m) / (h + 2 * m)]]
                      ],
                    };
                    if (salva) Impostazioni.istanza.firme.value = [...Impostazioni.istanza.firme.value, f];
                    Navigator.pop(ctx, f);
                  },
            child: const Text('Usa'),
          ),
        ],
      );
    }),
  );
}

class _PitturaFirma extends CustomPainter {
  _PitturaFirma(this.tratti, this.colore, {required this.proporzione, this.guida = false});
  final List<List<Offset>> tratti;
  final Color colore;
  final double proporzione;
  final bool guida;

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
      ..strokeWidth = guida ? 2.6 : 2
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
