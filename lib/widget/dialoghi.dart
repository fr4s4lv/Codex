import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../motore.dart';
import '../servizi/biblioteca.dart';
import '../servizi/sessione.dart';

void avviso(BuildContext context, String testo) {
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(testo), duration: const Duration(seconds: 2)));
}

Future<bool> conferma(BuildContext context, String titolo, String testo, {String conferma = 'Conferma', bool pericoloso = false}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(titolo),
      content: Text(testo),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
        FilledButton(
          style: pericoloso ? FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error) : null,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(conferma),
        ),
      ],
    ),
  );
  return r == true;
}

Future<String?> chiediTesto(BuildContext context, String titolo, String suggerimento,
    {String iniziale = '', bool segreto = false, TextInputType? tastiera, String conferma = 'OK', String? errore, bool multiriga = false}) {
  final campo = TextEditingController(text: iniziale);
  campo.selection = TextSelection(baseOffset: 0, extentOffset: iniziale.length);
  var nascosto = segreto;
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, aggiorna) => AlertDialog(
        title: Text(titolo),
        content: SizedBox(
          width: 360,
          child: TextField(
            controller: campo,
            autofocus: true,
            obscureText: nascosto,
            keyboardType: multiriga ? TextInputType.multiline : tastiera,
            minLines: multiriga ? 2 : 1,
            maxLines: multiriga ? 8 : 1,
            decoration: InputDecoration(
              hintText: suggerimento,
              errorText: errore,
              suffixIcon: segreto
                  ? IconButton(
                      icon: Icon(nascosto ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                      onPressed: () => aggiorna(() => nascosto = !nascosto),
                    )
                  : null,
            ),
            onSubmitted: (v) => Navigator.pop(ctx, v),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          FilledButton(onPressed: () => Navigator.pop(ctx, campo.text), child: Text(conferma)),
        ],
      ),
    ),
  );
}

/// Apre un documento chiedendo la password se serve. Null se l'utente rinuncia.
Future<DocumentoAperto?> apriConPassword(BuildContext context, String percorso) async {
  String? errore;
  var password = '';
  while (true) {
    try {
      return await DocumentoAperto.apri(percorso, password: password);
    } on PasswordRichiesta catch (e) {
      if (!context.mounted) return null;
      errore = e.errata ? 'Password errata, riprovare.' : null;
      final pw = await chiediTesto(context, 'Documento protetto', 'Password', segreto: true, conferma: 'Apri', errore: errore);
      if (pw == null) return null;
      password = pw;
    }
  }
}

/// Percorso in cui salvare una copia: finestra di sistema su Mac e Windows, cartella di Codex su iPhone, iPad e Android.
Future<String?> sceltaSalvataggio(BuildContext context, String nomeSuggerito) async {
  if (Platform.isIOS || Platform.isAndroid) {
    final nome = await chiediTesto(context, 'Salva una copia', 'Nome del file', iniziale: p.basenameWithoutExtension(nomeSuggerito), conferma: 'Salva');
    if (nome == null || nome.trim().isEmpty) return null;
    return Biblioteca.istanza.percorsoLibero('${nome.trim()}.pdf');
  }
  return FilePicker.platform.saveFile(
    dialogTitle: 'Salva una copia',
    fileName: nomeSuggerito,
    type: FileType.custom,
    allowedExtensions: const ['pdf'],
  );
}

String misuraFile(int byte) {
  if (byte < 1024) return '$byte byte';
  if (byte < 1024 * 1024) return '${(byte / 1024).toStringAsFixed(1).replaceAll('.', ',')} KB';
  return '${(byte / 1024 / 1024).toStringAsFixed(1).replaceAll('.', ',')} MB';
}

String formatoPagina(double l, double a) {
  String mm(double pt) => (pt / 72 * 25.4).round().toString();
  const noti = {'A3': (842.0, 1191.0), 'A4': (595.0, 842.0), 'A5': (420.0, 595.0), 'Letter': (612.0, 792.0), 'Legal': (612.0, 1008.0)};
  String? nome;
  noti.forEach((k, v) {
    if (((l - v.$1).abs() < 3 && (a - v.$2).abs() < 3) || ((a - v.$1).abs() < 3 && (l - v.$2).abs() < 3)) nome = k;
  });
  return '${mm(l)} × ${mm(a)} mm${nome != null ? ' ($nome)' : ''}';
}

String _data(String? s) {
  if (s == null) return '—';
  final d = leggiDataPdf(s);
  if (d == null) return s;
  String d2(int v) => v.toString().padLeft(2, '0');
  return '${d2(d.day)}/${d2(d.month)}/${d.year} ${d2(d.hour)}:${d2(d.minute)}';
}

Future<void> mostraProprieta(BuildContext context, DocumentoAperto doc) async {
  final pr = doc.pdf.proprieta();
  final f = File(doc.percorso);
  final dim = f.existsSync() ? f.lengthSync() : doc.pdf.dati.length;
  final prima = doc.pagine.isEmpty ? null : doc.pagine.first;
  final sic = doc.pdf.sicurezza;
  String cifratura = 'Nessuna';
  if (sic != null) {
    final enc = sic.dizionario;
    final v = enc['V'].intero ?? 0, r = enc['R'].intero ?? 0;
    cifratura = switch ((v, r)) {
      (5, _) => 'AES a 256 bit',
      (4, _) => 'AES o RC4 a 128 bit',
      (2, _) => 'RC4 a ${(enc['Length'].intero ?? 40)} bit',
      _ => 'RC4 a 40 bit',
    };
  }
  String permessi() {
    if (sic == null || sic.proprietario) return 'Tutte le operazioni';
    final pm = sic.permessi;
    final no = [
      if (!pm.stampa) 'stampa',
      if (!pm.modifica) 'modifica',
      if (!pm.copia) 'copia del testo',
      if (!pm.annotazioni) 'commenti',
      if (!pm.compilazione) 'compilazione dei moduli',
      if (!pm.assemblaggio) 'gestione delle pagine',
    ];
    return no.isEmpty ? 'Tutte le operazioni' : 'Non consentite: ${no.join(', ')}';
  }

  final righe = <(String, String)>[
    ('File', doc.nomeFile),
    ('Percorso', doc.percorso),
    ('Dimensione', misuraFile(dim)),
    ('Titolo', pr['Title'] ?? '—'),
    ('Autore', pr['Author'] ?? '—'),
    ('Oggetto', pr['Subject'] ?? '—'),
    ('Parole chiave', pr['Keywords'] ?? '—'),
    ('Creato con', pr['Creator'] ?? '—'),
    ('Prodotto da', pr['Producer'] ?? '—'),
    ('Creato il', _data(pr['CreationDate'])),
    ('Modificato il', _data(pr['ModDate'])),
    ('Versione PDF', doc.pdf.versione),
    ('Pagine', '${doc.misure.length}'),
    if (prima != null) ('Formato', formatoPagina(prima.larghezza, prima.altezza)),
    ('Cifratura', cifratura),
    ('Permessi', permessi()),
    if (doc.pdf.ricostruito) ('Stato', 'File danneggiato, riparato all\'apertura'),
  ];
  await showDialog<void>(
    context: context,
    builder: (ctx) {
      final t = Theme.of(ctx).textTheme;
      return AlertDialog(
        title: const Text('Proprietà del documento'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Table(
              columnWidths: const {0: IntrinsicColumnWidth(), 1: FlexColumnWidth()},
              children: [
                for (final (k, v) in righe)
                  TableRow(children: [
                    Padding(padding: const EdgeInsets.fromLTRB(0, 5, 16, 5), child: Text(k, style: t.bodySmall)),
                    Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: SelectableText(v, style: t.bodyMedium)),
                  ]),
              ],
            ),
          ),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Chiudi'))],
      );
    },
  );
}

/// Proprietà modificabili (titolo, autore, oggetto, parole chiave) e informazioni sul file.
Future<void> modificaProprieta(BuildContext context, DocumentoAperto doc) async {
  final pr = doc.pdf.proprieta();
  final campi = {
    'Title': TextEditingController(text: pr['Title'] ?? ''),
    'Author': TextEditingController(text: pr['Author'] ?? ''),
    'Subject': TextEditingController(text: pr['Subject'] ?? ''),
    'Keywords': TextEditingController(text: pr['Keywords'] ?? ''),
  };
  const nomi = {'Title': 'Titolo', 'Author': 'Autore', 'Subject': 'Oggetto', 'Keywords': 'Parole chiave'};
  final r = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Proprietà del documento'),
      content: SizedBox(
        width: 480,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final e in campi.entries)
            Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: TextField(controller: e.value, decoration: InputDecoration(labelText: nomi[e.key]))),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, 'info'), child: const Text('Altre informazioni…')),
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
        FilledButton(onPressed: () => Navigator.pop(ctx, 'salva'), child: const Text('Applica')),
      ],
    ),
  );
  if (r == 'info' && context.mounted) {
    await mostraProprieta(context, doc);
  } else if (r == 'salva') {
    final valori = {for (final e in campi.entries) e.key: e.value.text.trim()};
    final cambiati = valori.entries.any((e) => (pr[e.key] ?? '') != e.value);
    if (cambiati) {
      await doc.modifica('Proprietà', () {
        doc.pdf.impostaProprieta(valori);
        doc.pdf.impostaProprieta({'Producer': 'Codex'});
      }, testoCambiato: false);
    }
  }
}
