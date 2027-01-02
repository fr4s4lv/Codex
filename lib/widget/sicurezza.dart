import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../motore.dart';
import '../motore/firma/firma_pdf.dart';
import '../motore/firma/pkcs12.dart';
import '../motore/moduli.dart';
import '../motore/redazione.dart';
import '../servizi/biblioteca.dart';
import '../servizi/id_digitali.dart';
import '../servizi/sessione.dart';
import 'dialoghi.dart';
import 'firma.dart' show firmeDi, pngFirmaColorata;

String _data(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

bool _haFirme(DocumentoAperto doc) {
  try {
    return doc.pdf.campi().any((c) => c.tipo == TipoCampo.firma && c.ereditato('V') != null);
  } catch (_) {
    return false;
  }
}

Widget _attesa(String testo) => AlertDialog(
      content: Row(children: [const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3)), const SizedBox(width: 20), Expanded(child: Text(testo))]),
    );

Future<T> conAttesa<T>(BuildContext context, String testo, Future<T> Function() lavoro) async {
  showDialog<void>(context: context, barrierDismissible: false, builder: (_) => PopScope(canPop: false, child: _attesa(testo)));
  try {
    return await lavoro();
  } finally {
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
  }
}

// -----------------------------------------------------------------------------
// Protezione con password

Future<void> proteggiDocumento(BuildContext context, DocumentoAperto doc) async {
  if (_haFirme(doc) && !await conferma(context, 'Documento firmato', 'Proteggere il documento lo riscrive per intero: le firme digitali presenti non risulteranno più valide. Continuare?', conferma: 'Continua', pericoloso: true)) {
    return;
  }
  if (!context.mounted) return;
  final apertura = TextEditingController(), apertura2 = TextEditingController();
  final permessi = TextEditingController(), permessi2 = TextEditingController();
  var usaApertura = true, usaPermessi = false;
  var stampa = 2; // 0 no, 1 bassa qualità, 2 sì
  var modifica = true, commenti = true, compilazione = true, copia = true, assemblaggio = true;
  String? errore;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(builder: (ctx, agg) {
      Widget pw(TextEditingController c, String etichetta) => Padding(
            padding: const EdgeInsets.only(top: 8),
            child: TextField(controller: c, obscureText: true, decoration: InputDecoration(labelText: etichetta)),
          );
      return AlertDialog(
        title: const Text('Proteggi con password'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Cifratura AES a 256 bit, leggibile da Acrobat e da tutti i lettori PDF moderni.', style: Theme.of(ctx).textTheme.bodySmall),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Richiedere una password per aprire'),
                value: usaApertura,
                onChanged: (v) => agg(() => usaApertura = v),
              ),
              if (usaApertura) ...[pw(apertura, 'Password di apertura'), pw(apertura2, 'Ripetere la password')],
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Limitare stampa e modifiche'),
                subtitle: const Text('Serve una seconda password per togliere i limiti'),
                value: usaPermessi,
                onChanged: (v) => agg(() => usaPermessi = v),
              ),
              if (usaPermessi) ...[
                pw(permessi, 'Password dei permessi'),
                pw(permessi2, 'Ripetere la password'),
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  initialValue: stampa,
                  decoration: const InputDecoration(labelText: 'Stampa'),
                  items: const [
                    DropdownMenuItem(value: 2, child: Text('Consentita')),
                    DropdownMenuItem(value: 1, child: Text('Solo a bassa risoluzione')),
                    DropdownMenuItem(value: 0, child: Text('Non consentita')),
                  ],
                  onChanged: (v) => agg(() => stampa = v ?? 2),
                ),
                CheckboxListTile(contentPadding: EdgeInsets.zero, title: const Text('Modifica del contenuto'), value: modifica, onChanged: (v) => agg(() => modifica = v!)),
                CheckboxListTile(contentPadding: EdgeInsets.zero, title: const Text('Commenti'), value: commenti, onChanged: (v) => agg(() => commenti = v!)),
                CheckboxListTile(contentPadding: EdgeInsets.zero, title: const Text('Compilazione dei moduli e firma'), value: compilazione, onChanged: (v) => agg(() => compilazione = v!)),
                CheckboxListTile(contentPadding: EdgeInsets.zero, title: const Text('Copia di testo e immagini'), value: copia, onChanged: (v) => agg(() => copia = v!)),
                CheckboxListTile(contentPadding: EdgeInsets.zero, title: const Text('Inserimento, rotazione ed eliminazione delle pagine'), value: assemblaggio, onChanged: (v) => agg(() => assemblaggio = v!)),
              ],
              if (errore != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(errore!, style: TextStyle(color: Theme.of(ctx).colorScheme.error))),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          FilledButton(
            onPressed: () {
              if (!usaApertura && !usaPermessi) return agg(() => errore = 'Scegliere almeno una delle due protezioni.');
              if (usaApertura && apertura.text.isEmpty) return agg(() => errore = 'Inserire la password di apertura.');
              if (usaApertura && apertura.text != apertura2.text) return agg(() => errore = 'Le password di apertura non coincidono.');
              if (usaPermessi && permessi.text.isEmpty) return agg(() => errore = 'Inserire la password dei permessi.');
              if (usaPermessi && permessi.text != permessi2.text) return agg(() => errore = 'Le password dei permessi non coincidono.');
              if (usaApertura && usaPermessi && apertura.text == permessi.text) return agg(() => errore = 'Le due password devono essere diverse.');
              Navigator.pop(ctx, true);
            },
            child: const Text('Proteggi'),
          ),
        ],
      );
    }),
  );
  if (ok != true || !context.mounted) return;
  var p = 0;
  if (!usaPermessi || stampa > 0) p |= 4;
  if (!usaPermessi || stampa == 2) p |= 2048;
  if (!usaPermessi || modifica) p |= 8;
  if (!usaPermessi || copia) p |= 16 | 512;
  if (!usaPermessi || commenti) p |= 32;
  if (!usaPermessi || compilazione) p |= 256;
  if (!usaPermessi || assemblaggio) p |= 1024;
  p |= 512; // l'accessibilità resta sempre consentita
  final utente = usaApertura ? apertura.text : '';
  final proprietario = usaPermessi ? permessi.text : (utente.isEmpty ? '' : utente);
  try {
    await conAttesa(context, 'Protezione del documento…', () async {
      final chiaro = PdfDocumento.apri(doc.pdf.salvaCompleto(senzaCifratura: true));
      final g = GestoreSicurezza.nuovoAes256(utente: utente, proprietario: proprietario.isEmpty ? _casuale() : proprietario, permessi: p);
      chiaro.sicurezza = g;
      chiaro.trailer['Encrypt'] = chiaro.aggiungi(g.dizionario);
      final dati = chiaro.salvaCompleto();
      await doc.sostituisci(dati, password: usaPermessi ? proprietario : utente);
    });
    if (context.mounted) avviso(context, 'Protezione impostata: salvare per applicarla al file');
  } catch (e) {
    if (context.mounted) avviso(context, 'Protezione non riuscita: $e');
  }
}

String _casuale() {
  final r = DateTime.now().microsecondsSinceEpoch;
  return 'codex-$r-${r.hashCode}';
}

Future<void> togliProtezione(BuildContext context, DocumentoAperto doc) async {
  final s = doc.pdf.sicurezza;
  if (s == null) {
    avviso(context, 'Il documento non è protetto');
    return;
  }
  if (!s.proprietario) {
    final pw = await chiediTesto(context, 'Password dei permessi', 'Per togliere la protezione serve la password dei permessi', segreto: true, conferma: 'Togli');
    if (pw == null || !context.mounted) return;
    try {
      final prova = PdfDocumento.apri(doc.pdf.dati, password: pw);
      if (prova.sicurezza?.proprietario != true) throw StateError('permessi');
    } catch (_) {
      if (context.mounted) avviso(context, 'Password dei permessi errata');
      return;
    }
  }
  if (!context.mounted) return;
  if (_haFirme(doc) && !await conferma(context, 'Documento firmato', 'Togliere la protezione riscrive il documento: le firme digitali presenti non risulteranno più valide. Continuare?', conferma: 'Continua', pericoloso: true)) {
    return;
  }
  await doc.sostituisci(doc.pdf.salvaCompleto(senzaCifratura: true));
  if (context.mounted) avviso(context, 'Protezione tolta: salvare per applicarlo al file');
}

// -----------------------------------------------------------------------------
// Pulizia e appiattimento

Future<void> pulisciDocumento(BuildContext context, DocumentoAperto doc) async {
  final scelte = <String, bool>{
    'metadati': true,
    'javascript': true,
    'allegati': true,
    'testoNascosto': true,
    'livelli': true,
    'miniature': true,
    'commenti': false,
    'moduli': false,
    'segnalibri': false,
    'collegamenti': false,
  };
  const nomi = {
    'metadati': 'Metadati (autore, programma, date, XMP)',
    'javascript': 'Script e azioni automatiche',
    'allegati': 'File allegati',
    'testoNascosto': 'Testo nascosto o invisibile',
    'livelli': 'Livelli nascosti',
    'miniature': 'Miniature incorporate',
    'commenti': 'Commenti e annotazioni',
    'moduli': 'Campi dei moduli',
    'segnalibri': 'Segnalibri',
    'collegamenti': 'Collegamenti',
  };
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, agg) => AlertDialog(
        title: const Text('Togli i dati nascosti'),
        content: SizedBox(
          width: 420,
          child: ListView(shrinkWrap: true, children: [
            for (final k in scelte.keys)
              CheckboxListTile(contentPadding: EdgeInsets.zero, title: Text(nomi[k]!), value: scelte[k], onChanged: (v) => agg(() => scelte[k] = v!)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Togli')),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return;
  final o = OpzioniPulizia(
    metadati: scelte['metadati']!,
    javascript: scelte['javascript']!,
    allegati: scelte['allegati']!,
    testoNascosto: scelte['testoNascosto']!,
    livelli: scelte['livelli']!,
    miniatureIncorporate: scelte['miniature']!,
    commenti: scelte['commenti']!,
    moduli: scelte['moduli']!,
    segnalibri: scelte['segnalibri']!,
    collegamenti: scelte['collegamenti']!,
  );
  final fatto = await doc.modifica('Togli i dati nascosti', () => doc.pdf.pulisci(o));
  if (fatto.isNotEmpty) doc.salvaPerIntero = true;
  if (!context.mounted) return;
  if (fatto.isEmpty) {
    avviso(context, 'Nessun dato nascosto da togliere');
    return;
  }
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Dati tolti'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final f in fatto) Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Row(children: [const Icon(Icons.check, size: 18), const SizedBox(width: 8), Expanded(child: Text(f))])),
        const SizedBox(height: 12),
        Text('Per eliminare davvero dal file anche le versioni precedenti, usare «Salva con nome» oppure salvare: Codex riscrive il file per intero.', style: Theme.of(ctx).textTheme.bodySmall),
      ]),
      actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
    ),
  );
}

// -----------------------------------------------------------------------------
// Cerca e redigi

/// Restituisce il numero di occorrenze segnate.
Future<int?> cercaERedigi(BuildContext context, DocumentoAperto doc) async {
  final testo = TextEditingController();
  final modelli = <String>{};
  var maiuscole = false, espressione = false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, agg) => AlertDialog(
        title: const Text('Cerca e redigi'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(controller: testo, autofocus: true, decoration: const InputDecoration(labelText: 'Parole o frase da cercare', hintText: 'Più voci separate da una riga ciascuna'), minLines: 1, maxLines: 4),
              Row(children: [
                Checkbox(value: maiuscole, onChanged: (v) => agg(() => maiuscole = v!)),
                const Text('Maiuscole/minuscole'),
                const SizedBox(width: 12),
                Checkbox(value: espressione, onChanged: (v) => agg(() => espressione = v!)),
                const Text('Espressione regolare'),
              ]),
              const SizedBox(height: 10),
              Text('Dati personali da trovare in automatico', style: Theme.of(ctx).textTheme.titleSmall),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final k in modelliRedazione.keys)
                  FilterChip(label: Text(k), selected: modelli.contains(k), onSelected: (v) => agg(() => v ? modelli.add(k) : modelli.remove(k))),
              ]),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Segna')),
        ],
      ),
    ),
  );
  if (ok != true) return null;
  final voci = testo.text.split('\n').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
  if (voci.isEmpty && modelli.isEmpty) return 0;
  final testi = [for (var i = 0; i < doc.pagine.length; i++) doc.testo(i)];
  final autore = Impostazioni.istanza.autore.value;
  return doc.modifica('Cerca e redigi', () {
    var n = 0;
    for (final v in voci) {
      n += doc.pdf.segnaRicerca(testi, v, espressione: espressione, maiuscole: maiuscole, autore: autore);
    }
    for (final m in modelli) {
      n += doc.pdf.segnaRicerca(testi, modelliRedazione[m]!, espressione: true, maiuscole: true, autore: autore);
    }
    return n;
  }, testoCambiato: false);
}

// -----------------------------------------------------------------------------
// ID digitali

Future<VoceId?> _nuovoId(BuildContext context) async {
  final nome = TextEditingController(text: Impostazioni.istanza.autore.value);
  final email = TextEditingController(), org = TextEditingController();
  final pw = TextEditingController(), pw2 = TextEditingController();
  var anni = 5;
  String? errore;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, agg) => AlertDialog(
        title: const Text('Nuovo ID digitale'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(
                'L\'ID creato da Codex è autofirmato: garantisce che il documento non sia stato cambiato dopo la firma, ma non ha il valore legale di una firma digitale qualificata (per quella serve l\'ID rilasciato da un prestatore accreditato, importabile come file .p12).',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              TextField(controller: nome, decoration: const InputDecoration(labelText: 'Nome e cognome')),
              TextField(controller: email, decoration: const InputDecoration(labelText: 'Posta elettronica (facoltativa)'), keyboardType: TextInputType.emailAddress),
              TextField(controller: org, decoration: const InputDecoration(labelText: 'Organizzazione (facoltativa)')),
              DropdownButtonFormField<int>(
                initialValue: anni,
                decoration: const InputDecoration(labelText: 'Validità'),
                items: [for (final a in const [1, 2, 5, 10, 20]) DropdownMenuItem(value: a, child: Text(a == 1 ? '1 anno' : '$a anni'))],
                onChanged: (v) => agg(() => anni = v ?? 5),
              ),
              TextField(controller: pw, obscureText: true, decoration: const InputDecoration(labelText: 'Password dell\'ID')),
              TextField(controller: pw2, obscureText: true, decoration: const InputDecoration(labelText: 'Ripetere la password')),
              if (errore != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(errore!, style: TextStyle(color: Theme.of(ctx).colorScheme.error))),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          FilledButton(
            onPressed: () {
              if (nome.text.trim().isEmpty) return agg(() => errore = 'Inserire il nome.');
              if (pw.text.length < 6) return agg(() => errore = 'La password deve avere almeno 6 caratteri.');
              if (pw.text != pw2.text) return agg(() => errore = 'Le password non coincidono.');
              Navigator.pop(ctx, true);
            },
            child: const Text('Crea'),
          ),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return null;
  return conAttesa(
    context,
    'Creazione della chiave RSA a 2048 bit…',
    () => IdDigitali.istanza.crea(nome: nome.text.trim(), email: email.text.trim(), organizzazione: org.text.trim().isEmpty ? null : org.text.trim(), password: pw.text, anni: anni),
  );
}

Future<VoceId?> _importaId(BuildContext context) async {
  final r = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: const ['p12', 'pfx'], withData: true, dialogTitle: 'Importa un ID digitale');
  final f = r?.files.firstOrNull;
  if (f == null || !context.mounted) return null;
  final dati = f.bytes ?? (f.path == null ? null : await File(f.path!).readAsBytes());
  if (dati == null || !context.mounted) return null;
  String? errore;
  while (context.mounted) {
    final pw = await chiediTesto(context, 'Password dell\'ID digitale', f.name, segreto: true, conferma: 'Importa', errore: errore);
    if (pw == null || !context.mounted) return null;
    try {
      return await conAttesa(context, 'Lettura dell\'ID digitale…', () => IdDigitali.istanza.importa(dati, pw));
    } on PasswordP12Errata {
      errore = 'Password errata';
    } catch (e) {
      if (context.mounted) avviso(context, 'ID digitale non leggibile: $e');
      return null;
    }
  }
  return null;
}

/// Gestione e scelta dell'ID digitale; restituisce l'ID sbloccato.
Future<(VoceId, IdDigitale)?> scegliIdDigitale(BuildContext context, {bool perFirmare = true}) async {
  var elenco = await IdDigitali.istanza.elenco();
  if (!context.mounted) return null;
  final voce = await showDialog<VoceId>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, agg) => AlertDialog(
        title: Text(perFirmare ? 'Firma con un ID digitale' : 'ID digitali'),
        content: SizedBox(
          width: 480,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (elenco.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('Nessun ID digitale. Crearne uno nuovo oppure importare un file .p12 o .pfx.')),
            for (final v in elenco)
              ListTile(
                leading: Icon(v.certificato.autofirmato ? Icons.badge_outlined : Icons.verified_user_outlined),
                title: Text(v.nome),
                subtitle: Text(v.descrizione),
                onTap: perFirmare ? () => Navigator.pop(ctx, v) : null,
                trailing: PopupMenuButton<String>(
                  onSelected: (s) async {
                    if (s == 'elimina' && await conferma(ctx, 'Eliminare l\'ID digitale?', 'La chiave privata di «${v.nome}» sarà eliminata da questo dispositivo.', conferma: 'Elimina', pericoloso: true)) {
                      await IdDigitali.istanza.elimina(v);
                      elenco = await IdDigitali.istanza.elenco();
                      agg(() {});
                    }
                    if (s == 'esporta' && ctx.mounted) {
                      final dest = await sceltaSalvataggio(ctx, '${v.nome}.cer');
                      if (dest != null) await File(dest).writeAsBytes(IdDigitali.istanza.certificatoPubblico(v));
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'esporta', child: Text('Esporta il certificato pubblico…')),
                    PopupMenuItem(value: 'elimina', child: Text('Elimina')),
                  ],
                ),
              ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('Crea un nuovo ID digitale…'),
              onTap: () async {
                final v = await _nuovoId(ctx);
                if (v == null) return;
                elenco = await IdDigitali.istanza.elenco();
                if (perFirmare && ctx.mounted) {
                  Navigator.pop(ctx, elenco.firstWhere((x) => x.file.path == v.file.path, orElse: () => v));
                } else {
                  agg(() {});
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.file_open_outlined),
              title: const Text('Importa da file .p12 o .pfx…'),
              onTap: () async {
                final v = await _importaId(ctx);
                if (v == null) return;
                elenco = await IdDigitali.istanza.elenco();
                if (perFirmare && ctx.mounted) {
                  Navigator.pop(ctx, elenco.firstWhere((x) => x.file.path == v.file.path, orElse: () => v));
                } else {
                  agg(() {});
                }
              },
            ),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(perFirmare ? 'Annulla' : 'Chiudi'))],
      ),
    ),
  );
  if (voce == null || !context.mounted) return null;
  final gia = IdDigitali.istanza.sbloccati[voce.file.path];
  if (gia != null) return (voce, gia);
  String? errore;
  while (context.mounted) {
    final pw = await chiediTesto(context, 'Password dell\'ID digitale', voce.nome, segreto: true, conferma: 'Sblocca', errore: errore);
    if (pw == null || !context.mounted) return null;
    try {
      final id = await conAttesa(context, 'Sblocco dell\'ID digitale…', () => voce.sblocca(pw));
      IdDigitali.istanza.sbloccati[voce.file.path] = id;
      return (voce, id);
    } on PasswordP12Errata {
      errore = 'Password errata';
    } catch (_) {
      errore = 'Password errata';
    }
  }
  return null;
}

/// Firma il documento con un ID digitale e lo salva subito (la firma vale per i byte salvati).
Future<void> firmaConCertificato(BuildContext context, DocumentoAperto doc, int pagina, Rettangolo? riquadro, {Campo? campo}) async {
  final scelto = await scegliIdDigitale(context);
  if (scelto == null || !context.mounted) return;
  final (_, id) = scelto;
  final motivo = TextEditingController(text: 'Approvo il documento');
  final luogo = TextEditingController(), contatto = TextEditingController(text: id.certificato.email ?? '');
  final firme = firmeDi('firma');
  var conDisegno = firme.isNotEmpty;
  var visibile = riquadro != null;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, agg) => AlertDialog(
        title: Text('Firma come ${id.certificato.nomeSoggetto}'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: motivo, decoration: const InputDecoration(labelText: 'Motivo')),
              TextField(controller: luogo, decoration: const InputDecoration(labelText: 'Luogo')),
              TextField(controller: contatto, decoration: const InputDecoration(labelText: 'Recapito')),
              if (riquadro != null) SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Firma visibile sulla pagina'), value: visibile, onChanged: (v) => agg(() => visibile = v)),
              if (visibile && firme.isNotEmpty)
                SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Mostrare la firma predefinita'), value: conDisegno, onChanged: (v) => agg(() => conDisegno = v)),
              const SizedBox(height: 8),
              Text(
                doc.modificato ? 'Il documento sarà firmato con le modifiche attuali e salvato subito.' : 'Il documento sarà firmato e salvato subito.',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          FilledButton.icon(onPressed: () => Navigator.pop(ctx, true), icon: const Icon(Icons.verified_outlined), label: const Text('Firma')),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return;
  List<List<(double, double)>>? tratti;
  Uint8List? png;
  var proporzione = 3.0;
  if (visibile && conDisegno && firme.isNotEmpty) {
    final f = firme.first; // la predefinita
    proporzione = ((f['proporzione'] as num?) ?? 3).toDouble();
    if (f['png'] != null) {
      png = await pngFirmaColorata(f);
    } else {
      tratti = [
        for (final t in (f['tratti'] as List)) [for (final p in (t as List)) (((p as List)[0] as num).toDouble(), (p[1] as num).toDouble())]
      ];
    }
  }
  final aspetto = AspettoFirma(
    pagina: pagina,
    riquadro: visibile ? riquadro : null,
    motivo: motivo.text.trim(),
    luogo: luogo.text.trim(),
    contatto: contatto.text.trim(),
    tratti: tratti,
    png: png,
    proporzione: proporzione,
  );
  try {
    await conAttesa(context, 'Firma in corso…', () async {
      if (doc.salvaPerIntero) await doc.riscriviPerIntero();
      final pdf = doc.pdf;
      final prima = pdf.fotografa();
      final Uint8List dati;
      try {
        dati = pdf.firma(id, aspetto, campo: campo);
      } catch (_) {
        pdf.ripristina(prima);
        rethrow;
      }
      await doc.sostituisci(dati, password: doc.password);
      await doc.salva();
    });
    if (context.mounted) avviso(context, 'Documento firmato e salvato');
  } catch (e) {
    if (context.mounted) avviso(context, 'Firma non riuscita: $e');
  }
}

// -----------------------------------------------------------------------------
// Pannello delle firme

class PannelloFirme extends StatefulWidget {
  const PannelloFirme({super.key, required this.doc, required this.suScelta});
  final DocumentoAperto doc;
  final void Function(int pagina) suScelta;

  @override
  State<PannelloFirme> createState() => _PannelloFirmeState();
}

class _PannelloFirmeState extends State<PannelloFirme> {
  List<EsitoFirma>? _esiti;
  int _versione = -1;

  void _verifica() {
    _versione = widget.doc.versione;
    try {
      // la verifica riguarda i byte salvati: le modifiche non salvate non contano
      _esiti = PdfDocumento.apri(widget.doc.pdf.dati, password: widget.doc.password).verificaFirme();
    } catch (_) {
      _esiti = const [];
    }
  }

  void _dettagli(EsitoFirma e) {
    final c = e.certificato;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(e.nome ?? e.campo),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              _riga(ctx, 'Stato', _stato(e)),
              if (e.data != null) _riga(ctx, 'Firmato il', _data(e.data!)),
              if (e.motivo != null) _riga(ctx, 'Motivo', e.motivo!),
              if (e.luogo != null) _riga(ctx, 'Luogo', e.luogo!),
              _riga(ctx, 'Campo', '${e.campo}${e.pagina >= 0 ? ' (pagina ${e.pagina + 1})' : ''}'),
              if (c != null) ...[
                const Divider(),
                _riga(ctx, 'Titolare', c.soggettoCompleto),
                _riga(ctx, 'Emesso da', c.autofirmato ? 'Autofirmato (ID personale)' : c.nomeEmittente),
                if (c.validoDal != null && c.validoAl != null) _riga(ctx, 'Validità', 'dal ${_data(c.validoDal!.toLocal())} al ${_data(c.validoAl!.toLocal())}'),
                _riga(ctx, 'Impronta SHA-256', c.impronta),
              ],
              const SizedBox(height: 8),
              Text(
                'Codex controlla l\'integrità del documento e la firma crittografica. L\'affidabilità del titolare dipende dall\'ente che ha emesso il certificato.',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
            ]),
          ),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Chiudi'))],
      ),
    );
  }

  Widget _riga(BuildContext ctx, String t, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 130, child: Text(t, style: Theme.of(ctx).textTheme.bodySmall)),
          Expanded(child: SelectableText(v)),
        ]),
      );

  String _stato(EsitoFirma e) {
    if (!e.valida) return e.problema ?? 'Firma non valida';
    final base = e.copreTutto ? 'Valida: il documento non è cambiato dopo la firma' : 'Valida per la versione firmata; il documento è stato cambiato dopo';
    return e.autofirmata ? '$base (ID autofirmato)' : base;
  }

  @override
  Widget build(BuildContext context) {
    if (_esiti == null || _versione != widget.doc.versione) _verifica();
    final esiti = _esiti!;
    final tema = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 6), child: Text('Firme digitali', style: tema.textTheme.titleMedium)),
      if (esiti.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Il documento non contiene firme digitali.')),
      Expanded(
        child: ListView(children: [
          for (final e in esiti)
            ListTile(
              leading: Icon(
                !e.valida ? Icons.gpp_bad_outlined : (e.copreTutto && !e.autofirmata ? Icons.verified : Icons.verified_outlined),
                color: !e.valida ? tema.colorScheme.error : (e.copreTutto ? const Color(0xFF0F8A4F) : const Color(0xFFE8701A)),
              ),
              title: Text(e.nome ?? e.campo),
              subtitle: Text([_stato(e), if (e.data != null) _data(e.data!)].join('\n')),
              isThreeLine: true,
              onTap: () {
                if (e.pagina >= 0) widget.suScelta(e.pagina);
                _dettagli(e);
              },
            ),
        ]),
      ),
    ]);
  }
}
