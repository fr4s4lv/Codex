import 'package:flutter/material.dart';

import '../motore.dart';
import '../motore/moduli.dart';
import '../motore/moduli_creazione.dart';
import '../servizi/sessione.dart';

String _js(PdfDocumento d, Campo c, String k) {
  final aa = d.dizionario(c.ereditato('AA'));
  final a = d.dizionario(aa?[k]);
  final js = d.risolvi(a?['JS']);
  if (js is PdfStringa) return js.testo;
  if (js is PdfStream) return String.fromCharCodes(d.datiStream(js));
  return '';
}

const _operazioni = {
  'NESSUNO': 'Nessun calcolo',
  'SUM': 'Somma (+)',
  'PRD': 'Prodotto (×)',
  'AVG': 'Media',
  'MIN': 'Minimo',
  'MAX': 'Massimo',
  'FORMULA': 'Formula',
};

const _formati = {
  'nessuno': 'Nessuno',
  'numero': 'Numero',
  'valuta': 'Valuta',
  'percentuale': 'Percentuale',
  'data': 'Data',
  'ora': 'Ora',
};

/// Finestra delle proprietà di un campo del modulo.
Future<void> proprietaCampo(BuildContext context, DocumentoAperto doc, Campo c) async {
  final d = doc.pdf;
  final nome = TextEditingController(text: c.nome);
  final suggerimento = TextEditingController(text: c.tooltip ?? '');
  final lunghezza = TextEditingController(text: c.lunghezzaMassima?.toString() ?? '');
  final (_, dimDa, _) = c.aspettoTesto;
  final dimensione = TextEditingController(text: dimDa > 0 ? dimDa.toStringAsFixed(dimDa == dimDa.roundToDouble() ? 0 : 1) : '');
  final opzioni = TextEditingController(text: [for (final o in c.opzioni) o.$2].join('\n'));
  var obbligatorio = c.obbligatorio, solaLettura = c.solaLettura;
  final testuale = c.tipo == TipoCampo.testo;
  final scelta = c.tipo == TipoCampo.scelta || c.tipo == TipoCampo.elenco;

  // formato, calcolo e convalida già presenti
  final f = _js(d, c, 'F');
  var formato = 'nessuno';
  var decimali = 2;
  var simbolo = '€';
  var formatoData = 'dd/mm/yyyy';
  final mn = RegExp(r'AFNumber_Format\((\d+),\s*\d+,\s*\d+,\s*\d+,\s*"([^"]*)"').firstMatch(f);
  if (mn != null) {
    decimali = int.parse(mn.group(1)!);
    simbolo = mn.group(2)!.trim();
    formato = simbolo.isEmpty ? 'numero' : 'valuta';
  } else if (f.contains('AFPercent')) {
    formato = 'percentuale';
    decimali = int.tryParse(RegExp(r'AFPercent_Format\((\d+)').firstMatch(f)?.group(1) ?? '') ?? 2;
  } else if (f.contains('AFDate')) {
    formato = 'data';
    formatoData = RegExp(r'"([^"]+)"').firstMatch(f)?.group(1) ?? formatoData;
  } else if (f.contains('AFTime')) {
    formato = 'ora';
  }
  if (simbolo.isEmpty) simbolo = '€';
  final cjs = _js(d, c, 'C');
  var operazione = 'NESSUNO';
  final campiCalcolo = TextEditingController();
  final formula = TextEditingController();
  final ms = RegExp(r'AFSimple_Calculate\("(\w+)",\s*new Array\(([^)]*)\)').firstMatch(cjs);
  if (ms != null) {
    operazione = ms.group(1)!;
    campiCalcolo.text = RegExp(r'"([^"]+)"').allMatches(ms.group(2)!).map((m) => m.group(1)).join(', ');
  } else {
    final mf = RegExp(r'BVCALC (.*?) EVCALC').firstMatch(cjs);
    if (mf != null) {
      operazione = 'FORMULA';
      formula.text = mf.group(1)!;
    }
  }
  final vjs = _js(d, c, 'V');
  final minimo = TextEditingController(), massimo = TextEditingController();
  final mv = RegExp(r'AFRange_Validate\((true|false),\s*([-\d.]+),\s*(true|false),\s*([-\d.]+)').firstMatch(vjs);
  if (mv != null) {
    if (mv.group(1) == 'true') minimo.text = mv.group(2)!;
    if (mv.group(3) == 'true') massimo.text = mv.group(4)!;
  }
  final formatoIniziale = formato, operazioneIniziale = operazione;
  final altri = [for (final x in d.campi()) if (x.nome != c.nome && x.tipo == TipoCampo.testo) x.nome];

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, agg) => AlertDialog(
        title: Text('Proprietà di «${c.nomeBreve}»'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(controller: nome, decoration: const InputDecoration(labelText: 'Nome')),
              TextField(controller: suggerimento, decoration: const InputDecoration(labelText: 'Suggerimento (mostrato a chi compila)')),
              Row(children: [
                Expanded(child: CheckboxListTile(contentPadding: EdgeInsets.zero, title: const Text('Obbligatorio'), value: obbligatorio, onChanged: (v) => agg(() => obbligatorio = v!))),
                Expanded(child: CheckboxListTile(contentPadding: EdgeInsets.zero, title: const Text('Sola lettura'), value: solaLettura, onChanged: (v) => agg(() => solaLettura = v!))),
              ]),
              if (testuale || scelta)
                Row(children: [
                  Expanded(child: TextField(controller: dimensione, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Corpo del testo (vuoto = automatico)'))),
                  if (testuale) ...[
                    const SizedBox(width: 12),
                    Expanded(child: TextField(controller: lunghezza, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Caratteri massimi'))),
                  ],
                ]),
              if (scelta) ...[
                const SizedBox(height: 8),
                TextField(controller: opzioni, minLines: 3, maxLines: 8, decoration: const InputDecoration(labelText: 'Voci (una per riga)')),
              ],
              if (testuale) ...[
                const SizedBox(height: 14),
                Text('Formato', style: Theme.of(ctx).textTheme.titleSmall),
                Row(children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: formato,
                      items: [for (final e in _formati.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                      onChanged: (v) => agg(() => formato = v ?? 'nessuno'),
                    ),
                  ),
                  if (formato == 'numero' || formato == 'valuta' || formato == 'percentuale') ...[
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 110,
                      child: DropdownButtonFormField<int>(
                        initialValue: decimali,
                        decoration: const InputDecoration(labelText: 'Decimali'),
                        items: [for (var i = 0; i <= 4; i++) DropdownMenuItem(value: i, child: Text('$i'))],
                        onChanged: (v) => agg(() => decimali = v ?? 2),
                      ),
                    ),
                  ],
                  if (formato == 'valuta') ...[
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 80,
                      child: TextFormField(initialValue: simbolo, decoration: const InputDecoration(labelText: 'Simbolo'), onChanged: (v) => simbolo = v),
                    ),
                  ],
                  if (formato == 'data') ...[
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 150,
                      child: DropdownButtonFormField<String>(
                        initialValue: const ['dd/mm/yyyy', 'd/m/yyyy', 'dd-mm-yyyy', 'dd.mm.yyyy', 'yyyy-mm-dd', 'mm/yyyy'].contains(formatoData) ? formatoData : 'dd/mm/yyyy',
                        items: [for (final x in const ['dd/mm/yyyy', 'd/m/yyyy', 'dd-mm-yyyy', 'dd.mm.yyyy', 'yyyy-mm-dd', 'mm/yyyy']) DropdownMenuItem(value: x, child: Text(x))],
                        onChanged: (v) => agg(() => formatoData = v ?? 'dd/mm/yyyy'),
                      ),
                    ),
                  ],
                ]),
                const SizedBox(height: 14),
                Text('Calcolo', style: Theme.of(ctx).textTheme.titleSmall),
                DropdownButtonFormField<String>(
                  initialValue: operazione,
                  items: [for (final e in _operazioni.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                  onChanged: (v) => agg(() => operazione = v ?? 'NESSUNO'),
                ),
                if (operazione != 'NESSUNO' && operazione != 'FORMULA') ...[
                  TextField(controller: campiCalcolo, decoration: const InputDecoration(labelText: 'Campi (separati da virgole)')),
                  if (altri.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Wrap(spacing: 6, runSpacing: 4, children: [
                        for (final a in altri)
                          ActionChip(
                            label: Text(a),
                            onPressed: () => agg(() {
                              final l = campiCalcolo.text.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
                              if (!l.contains(a)) l.add(a);
                              campiCalcolo.text = l.join(', ');
                            }),
                          ),
                      ]),
                    ),
                ],
                if (operazione == 'FORMULA')
                  TextField(controller: formula, decoration: const InputDecoration(labelText: 'Formula', hintText: 'Esempio: (Prezzo * Quantita) * 1.22')),
                const SizedBox(height: 14),
                Text('Convalida', style: Theme.of(ctx).textTheme.titleSmall),
                Row(children: [
                  Expanded(child: TextField(controller: minimo, keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true), decoration: const InputDecoration(labelText: 'Valore minimo'))),
                  const SizedBox(width: 12),
                  Expanded(child: TextField(controller: massimo, keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true), decoration: const InputDecoration(labelText: 'Valore massimo'))),
                ]),
              ],
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Applica')),
        ],
      ),
    ),
  );
  if (ok != true) return;
  double? numero(String s) => double.tryParse(s.trim().replaceAll(',', '.'));
  final nuovoNome = nome.text.trim();
  if (nuovoNome.isNotEmpty && nuovoNome != c.nome && d.campi().any((x) => x.nome == nuovoNome)) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('Esiste già un campo chiamato «$nuovoNome»')));
    }
    return;
  }
  final dim = dimensione.text.trim().isEmpty ? 0.0 : numero(dimensione.text);
  await doc.modifica('Proprietà del campo', () {
    d.impostaProprietaCampo(
      c,
      nome: nuovoNome == c.nome ? null : nuovoNome,
      suggerimento: suggerimento.text.trim(),
      obbligatorio: obbligatorio,
      solaLettura: solaLettura,
      lunghezzaMassima: testuale ? (int.tryParse(lunghezza.text.trim()) ?? 0) : null,
      dimensione: (testuale || scelta) ? dim : null,
      opzioni: scelta ? opzioni.text.split('\n').map((e) => e.trim()).where((e) => e.isNotEmpty).toList() : null,
      formato: testuale && (formato != formatoIniziale || formato != 'nessuno') ? FormatoCampo(formato, decimali: decimali, simbolo: simbolo, data: formatoData) : null,
      calcolo: testuale && (operazione != operazioneIniziale || operazione != 'NESSUNO')
          ? CalcoloCampo(operazione, campiCalcolo.text.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList(), formula: formula.text.trim())
          : null,
      intervallo: testuale ? (numero(minimo.text), numero(massimo.text)) : null,
    );
    // l'aspetto del campo si ridisegna con le nuove impostazioni
    final aggiornato = d.campi().where((x) => x.rif.numero == c.rif.numero).firstOrNull;
    if (aggiornato != null && (aggiornato.tipo == TipoCampo.testo || aggiornato.tipo == TipoCampo.scelta)) d.impostaTesto(aggiornato, aggiornato.valore);
  }, testoCambiato: false);
}
