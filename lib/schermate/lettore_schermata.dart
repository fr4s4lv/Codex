import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:pdf_nativo/pdf_nativo.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../motore.dart';
import '../motore/annotazioni.dart';
import '../motore/moduli.dart';
import '../servizi/biblioteca.dart';
import '../servizi/disegno.dart';
import '../servizi/sessione.dart';
import '../strumenti/commenti.dart';
import '../strumenti/compila.dart';
import '../strumenti/modifica.dart';
import '../strumenti/prepara.dart';
import '../strumenti/redigi.dart';
import '../motore/moduli_creazione.dart';
import '../widget/proprieta_campo.dart';
import '../widget/sicurezza.dart';
import '../widget/strumenti_documento.dart';
import 'confronta_schermata.dart';
import 'flussi_schermata.dart';
import '../widget/versioni_dialogo.dart';
import '../widget/scrittura.dart';
import '../motore/elementi.dart';
import '../motore/decorazioni.dart';
import '../motore/modifica_testo.dart';
import '../servizi/font_app.dart';
import '../servizi/immagini_app.dart';
import '../widget/dialoghi.dart';
import '../widget/firma.dart';
import '../widget/organizza_pagine.dart';
import '../widget/pannello_commenti.dart';
import '../widget/pannello_laterale.dart';
import '../widget/tavolozza.dart';
import '../widget/vista_pagine.dart';
import '../widget/libro.dart';
import '../widget/riquadri.dart';
import '../widget/riconosci_carattere.dart';

enum _Pannello { nessuno, miniature, segnalibri, ricerca, commenti, firme }

enum Modalita { lettura, commenti, compila, modifica, pagine, prepara, proteggi }

enum StrumentoIniziale { ocr, comprimi, converti }

class LettoreSchermata extends StatefulWidget {
  const LettoreSchermata({super.key, required this.doc, this.modalita = Modalita.lettura, this.avvia});
  final DocumentoAperto doc;
  final Modalita modalita;

  /// Strumento da avviare all'apertura (dai riquadri della schermata iniziale).
  final StrumentoIniziale? avvia;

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
  late Modalita _modalita = widget.modalita;
  late final GestoreCommenti _commenti = GestoreCommenti(
    doc: doc,
    contesto: () => context,
    chiediTesto: _chiediTestoStrumento,
    allega: _allega,
    suSelezione: (_) => _aggiorna(),
  );
  late final GestoreCompila _compila = GestoreCompila(
    doc: doc,
    chiediTesto: _chiediTestoStrumento,
    scegliFirma: (t) => scegliFirma(context, t),
    scegliDaElenco: _scegliDaElenco,
  );

  late final GestoreModifica _modifica = GestoreModifica(
    doc: doc,
    aggiungiImmagine: _aggiungiImmagine,
    nuovoCollegamento: _nuovoCollegamento,
    riconosciCarattere: (p, r) => riconosciCarattere(context, doc, p, r),
    preparaScansione: (b) => preparaScansione(doc, b),
    paginaCorrente: () => _controllo.paginaCorrente,
    avviso: (t) => avviso(context, t),
  );
  late final GestorePreparaModulo _prepara = GestorePreparaModulo(doc: doc, chiediGruppo: _chiediGruppo, suProprieta: (c) => proprietaCampo(context, doc, c));
  late final GestoreRedazione _redazione = GestoreRedazione(doc: doc, suFirma: (p, r, c) => firmaConCertificato(context, doc, p, r, campo: c));

  DocumentoAperto get doc => widget.doc;

  @override
  void initState() {
    super.initState();
    final avvia = widget.avvia;
    if (avvia != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        switch (avvia) {
          case StrumentoIniziale.ocr:
            riconosciTesto(context, doc, paginaCorrente: _controllo.paginaCorrente);
          case StrumentoIniziale.comprimi:
            riduciDimensioni(context, doc);
          case StrumentoIniziale.converti:
            esportaDocumento(context, doc);
        }
      });
    }
    final imp = Impostazioni.istanza;
    _controllo.notte = imp.modalitaNotte.value;
    _controllo.soloPenna = imp.soloPenna.value;
    imp.soloPenna.addListener(_pennaCambiata);
    _controllo.suPenna = () {
      if (imp.pennaVista.value) return;
      imp.pennaVista.value = true;
      imp.soloPenna.value = true;
      if (mounted) avviso(context, 'Penna rilevata: si disegna con la penna e si scorre con il dito (si cambia dal menu Altro)');
    };
    _controllo.disposizione = imp.disposizione.value;
    final vd = Biblioteca.istanza.voce(doc.percorso)?.disposizione ?? '';
    if (vd.isNotEmpty) _controllo.disposizione = vd;
    final v = Biblioteca.istanza.voce(doc.percorso);
    if (v != null && v.zoom > 0) {
      _controllo.zoom = v.zoom;
      _controllo.adattamento = Adattamento.libero;
    }
    _controllo.addListener(_aggiorna);
    doc.addListener(_aggiorna);
    _commenti.addListener(_aggiorna);
    _compila.addListener(_aggiorna);
    _modifica.addListener(_aggiorna);
    _prepara.addListener(_aggiorna);
    _redazione.addListener(_aggiorna);
    _impostaModalita(_modalita);
    if (v != null && v.pagina > 0 && v.pagina < doc.misure.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _controllo.vaiA(v.pagina));
    }
  }

  @override
  void dispose() {
    Biblioteca.istanza.aggiornaPosizione(doc.percorso, _controllo.paginaCorrente, _controllo.adattamento == Adattamento.libero ? _controllo.zoom : 0, disposizione: _controllo.disposizione);
    _controllo.removeListener(_aggiorna);
    Impostazioni.istanza.soloPenna.removeListener(_pennaCambiata);
    doc.removeListener(_aggiorna);
    _commenti.removeListener(_aggiorna);
    _compila.removeListener(_aggiorna);
    _compila.dispose();
    _modifica.removeListener(_aggiorna);
    _modifica.dispose();
    _prepara.removeListener(_aggiorna);
    _prepara.dispose();
    _redazione.removeListener(_aggiorna);
    _redazione.dispose();
    _disegnatore.dispose();
    _campoPagina.dispose();
    _fuocoPagina.dispose();
    _fuocoRicerca.dispose();
    doc.chiudi();
    super.dispose();
  }

  void _cambiaDisposizione(String v) {
    final c = _controllo;
    final pagina = c.paginaCorrente;
    setState(() {
      c.disposizione = v;
      Impostazioni.istanza.disposizione.value = v;
      // la modalità libro è per leggere: dagli strumenti si torna alla lettura
      if (v == 'libro' && _modalita != Modalita.lettura) _impostaModalita(Modalita.lettura);
      if (c.adattamento == Adattamento.libero && v != 'continua') c.adattamento = Adattamento.pagina;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => c.vaiA(pagina));
    c.aggiorna();
  }

  static const nomiDisposizioni = {
    'continua': ('Scorrimento verticale', Icons.view_day_outlined),
    'orizzontale': ('Scorrimento orizzontale', Icons.view_week_outlined),
    'singola': ('Una pagina alla volta', Icons.crop_portrait),
    'doppia': ('Due pagine affiancate', Icons.menu_book_outlined),
    'doppiaCopertina': ('Due pagine con copertina', Icons.auto_stories_outlined),
    'libro': ('Libro da sfogliare', Icons.import_contacts),
  };

  void _modo(Modalita m) => setState(() => _impostaModalita(m));

  void _strumenti() {
    mostraTuttiGliStrumenti(context, [
      GruppoStrumenti('Commenti e revisione', ColoriStrumenti.arancio, [
        (Icons.mode_comment_outlined, 'Commenta', 'Evidenziare, note, forme, disegno, timbri', () => _modo(Modalita.commenti)),
        (Icons.forum_outlined, 'Elenco dei commenti', 'Tutti i commenti con risposte e stato', () => _mostra(_Pannello.commenti)),
        (Icons.compare_outlined, 'Confronta', 'Le differenze con un\'altra versione', () => _menu('confronta')),
        (Icons.history, 'Cronologia delle versioni', 'Aprire o ripristinare un salvataggio precedente', () => _menu('versioni')),
      ]),
      GruppoStrumenti('Modifica', ColoriStrumenti.rosso, [
        (Icons.edit_document, 'Modifica testo e immagini', 'Direttamente sulla pagina, con i caratteri originali', () => _modo(Modalita.modifica)),
        (Icons.auto_awesome_mosaic_outlined, 'Organizza le pagine', 'Riordinare, ruotare, inserire, estrarre, dividere', () => _modo(Modalita.pagine)),
        (Icons.format_paint_outlined, 'Intestazioni e filigrane', 'Numeri di pagina, Bates, sfondi (in Organizza)', () => _modo(Modalita.pagine)),
        (Icons.bookmark_border, 'Segnalibri', 'Indice del documento', () => _mostra(_Pannello.segnalibri)),
      ]),
      GruppoStrumenti('Moduli e firme', ColoriStrumenti.verde, [
        (Icons.draw_outlined, 'Compila e firma', 'Campi, testo libero, firma disegnata', () => _modo(Modalita.compila)),
        (Icons.dynamic_form_outlined, 'Prepara modulo', 'Creare campi, calcoli e convalide', () => _modo(Modalita.prepara)),
        (Icons.verified_outlined, 'Firma con certificato', 'Firma digitale con un ID', () {
          _modo(Modalita.proteggi);
          _redazione.scegli(StrumentoRedazione.firma);
        }),
        (Icons.fact_check_outlined, 'Verifica le firme', 'Chi ha firmato e se il documento è cambiato', () => _menu('firme')),
      ]),
      GruppoStrumenti('Protezione', ColoriStrumenti.viola, [
        (Icons.format_strikethrough, 'Redigi', 'Cancellare per sempre testo e immagini', () => _modo(Modalita.proteggi)),
        (Icons.lock_outline, doc.pdf.sicurezza == null ? 'Proteggi con password' : 'Togli la protezione', 'Cifratura AES a 256 bit e permessi', () => _menu('proteggi')),
        (Icons.cleaning_services_outlined, 'Togli i dati nascosti', 'Metadati, script, allegati, testo invisibile', () => pulisciDocumento(context, doc)),
      ]),
      GruppoStrumenti('Converti e stampa', ColoriStrumenti.azzurro, [
        (Icons.output, 'Esporta', 'Word, Excel, RTF, HTML, testo, immagini', () => _menu('esporta')),
        (Icons.document_scanner_outlined, 'Riconosci il testo', 'Rendere ricercabili le scansioni (OCR)', () => _menu('ocr')),
        (Icons.compress, 'Riduci le dimensioni', 'Immagini ricompresse, file più leggero', () => _menu('riduci')),
        (Icons.menu_book, 'Opuscolo', 'Libretto da stampare fronte/retro e piegare', () => _menu('opuscolo')),
        (Icons.print_outlined, 'Stampa', 'Con la finestra di stampa del sistema', () => _menu('stampa')),
      ]),
      GruppoStrumenti('Automazione', ColoriStrumenti.oro, [
        (Icons.playlist_play, 'Azioni guidate', 'Più operazioni in un colpo solo', () => _menu('azioni')),
        (Icons.info_outline, 'Proprietà del documento', 'Titolo, autore, parole chiave', () => _menu('proprieta')),
      ]),
    ]);
  }

  void _pennaCambiata() {
    _controllo.soloPenna = Impostazioni.istanza.soloPenna.value;
    _controllo.aggiorna();
  }

  void _aggiorna() {
    if (!_fuocoPagina.hasFocus && doc.etichette.isNotEmpty) {
      _campoPagina.text = doc.etichette[_controllo.paginaCorrente.clamp(0, doc.etichette.length - 1)];
    }
    if (mounted) setState(() {});
  }

  bool _largo(BuildContext context) => MediaQuery.sizeOf(context).width >= 760;

  void _impostaModalita(Modalita m) {
    _modalita = m;
    _controllo.gestore = switch (m) {
      Modalita.commenti => _commenti,
      Modalita.compila => _compila,
      Modalita.modifica => _modifica,
      Modalita.prepara => _prepara,
      Modalita.proteggi => _redazione,
      _ => null,
    };
    _controllo.selezione = null;
    if (m == Modalita.commenti && _pannello != _Pannello.ricerca) {
      _pannello = _Pannello.commenti;
      _pannelloScelto = true;
    } else if (m != Modalita.commenti && _pannello == _Pannello.commenti) {
      _pannello = _Pannello.nessuno;
    }
    if (m != Modalita.proteggi && _pannello == _Pannello.firme) _pannello = _Pannello.nessuno;
    if (m == Modalita.prepara) _prepara.ricarica();
    _controllo.aggiorna();
  }

  void _mostra(_Pannello p) {
    setState(() {
      _pannelloScelto = true;
      _pannello = _pannello == p ? _Pannello.nessuno : p;
    });
    if (_pannello == _Pannello.ricerca) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _fuocoRicerca.requestFocus());
    }
  }

  Future<String?> _chiediTestoStrumento(String titolo, String iniziale, {bool multiriga = false}) async {
    final campo = TextEditingController(text: iniziale);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(titolo),
        content: SizedBox(
          width: 420,
          child: TextField(
            controller: campo,
            autofocus: true,
            minLines: multiriga ? 3 : 1,
            maxLines: multiriga ? 10 : 1,
            decoration: const InputDecoration(hintText: 'Testo'),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          FilledButton(onPressed: () => Navigator.pop(ctx, campo.text), child: const Text('OK')),
        ],
      ),
    );
  }

  Future<List<String>?> _scegliDaElenco(Campo c) async {
    final opz = c.opzioni;
    if (opz.isEmpty) {
      final t = await _chiediTestoStrumento(c.nomeBreve, c.valore);
      return t == null ? null : [t];
    }
    final scelti = Set<String>.of(c.valoriMultipli);
    return showDialog<List<String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, agg) => AlertDialog(
          title: Text(c.tooltip ?? c.nomeBreve),
          content: SizedBox(
            width: 380,
            child: ListView(shrinkWrap: true, children: [
              for (final (v, t) in opz)
                c.tipo == TipoCampo.elenco && c.selezioneMultipla
                    ? CheckboxListTile(value: scelti.contains(v), title: Text(t), onChanged: (s) => agg(() => s == true ? scelti.add(v) : scelti.remove(v)))
                    : ListTile(title: Text(t), selected: scelti.contains(v), onTap: () => Navigator.pop(ctx, [v])),
              if (c.modificabile)
                ListTile(
                  leading: const Icon(Icons.edit),
                  title: const Text('Altro valore…'),
                  onTap: () async {
                    final t = await _chiediTestoStrumento(c.nomeBreve, c.valore);
                    if (t != null && ctx.mounted) Navigator.pop(ctx, [t]);
                  },
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
            if (c.tipo == TipoCampo.elenco && c.selezioneMultipla) FilledButton(onPressed: () => Navigator.pop(ctx, scelti.toList()), child: const Text('OK')),
          ],
        ),
      ),
    );
  }

  Future<void> _allega(int pagina, double x, double y) async {
    final r = await FilePicker.platform.pickFiles(dialogTitle: 'File da allegare');
    final f = r?.files.single.path;
    if (f == null) return;
    final dati = await File(f).readAsBytes();
    await doc.modifica('Allega file', () => doc.pdf.aggiungiAllegato(pagina, x, y, p.basename(f), dati, autore: Impostazioni.istanza.autore.value), testoCambiato: false);
  }

  Future<void> _salvaAllegato(Annotazione a) async {
    final d = doc.pdf.datiAllegato(a);
    if (d == null) return;
    final dest = await sceltaSalvataggio(context, d.$1);
    if (dest == null) return;
    await File(dest).writeAsBytes(d.$2);
    if (mounted) avviso(context, 'Allegato salvato: ${p.basename(dest)}');
  }

  Future<void> _aggiungiImmagine(int pagina, Rettangolo r) async {
    final f = await FilePicker.platform.pickFiles(dialogTitle: 'Immagine da aggiungere', type: FileType.custom, allowedExtensions: estensioniImmagini);
    final pth = f?.files.single.path;
    if (pth == null) return;
    final pi = await preparaImmagine(await File(pth).readAsBytes());
    if (pi == null) {
      if (mounted) avviso(context, 'Immagine non leggibile');
      return;
    }
    await doc.modifica('Aggiungi immagine', () {
      final im = pi.nel(doc.pdf);
      if (im == null) return;
      // l'immagine entra nel riquadro con le sue proporzioni
      final rot = doc.pagine[pagina].rotazione % 180 != 0;
      final prop = rot ? 1 / im.proporzione : im.proporzione;
      var w = r.larghezza, h = w / prop;
      if (h > r.altezza && r.altezza > 20) {
        h = r.altezza;
        w = h * prop;
      }
      doc.pdf.aggiungiImmagineAPagina(pagina, im.rif, Rettangolo(r.x0, r.y1 - h, r.x0 + w, r.y1));
    });
  }

  Future<void> _nuovoCollegamento(int pagina, Rettangolo r) async {
    final t = await chiediTesto(context, 'Nuovo collegamento', 'Indirizzo web (https://…) o numero di pagina', conferma: 'Crea');
    if (t == null || t.trim().isEmpty) return;
    final v = t.trim();
    final n = int.tryParse(v);
    await doc.modifica('Collegamento', () {
      if (n != null && n >= 1 && n <= doc.misure.length) {
        doc.pdf.aggiungiCollegamento(pagina, r, paginaDestinazione: n - 1);
      } else {
        doc.pdf.aggiungiCollegamento(pagina, r, uri: v.contains('://') || v.startsWith('mailto:') ? v : (v.contains('@') ? 'mailto:$v' : 'https://$v'));
      }
    }, testoCambiato: false);
  }

  Future<void> _trovaSostituisci() async {
    final trova = TextEditingController(), sost = TextEditingController();
    var maiuscole = false, parole = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, agg) => AlertDialog(
          title: const Text('Trova e sostituisci'),
          content: SizedBox(
            width: 400,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: trova, autofocus: true, decoration: const InputDecoration(labelText: 'Trova')),
              const SizedBox(height: 10),
              TextField(controller: sost, decoration: const InputDecoration(labelText: 'Sostituisci con')),
              CheckboxListTile(contentPadding: EdgeInsets.zero, value: maiuscole, onChanged: (v) => agg(() => maiuscole = v ?? false), title: const Text('Maiuscole e minuscole')),
              CheckboxListTile(contentPadding: EdgeInsets.zero, value: parole, onChanged: (v) => agg(() => parole = v ?? false), title: const Text('Solo parole intere')),
              Text('Carattere, dimensione e colore del testo sostituito restano quelli originali; le maiuscole seguono la parola trovata.', style: Theme.of(ctx).textTheme.bodySmall),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sostituisci tutto')),
          ],
        ),
      ),
    );
    if (ok != true || trova.text.isEmpty) return;
    final cerca = trova.text, nuovo = sost.text;
    final quante = await doc.modifica('Trova e sostituisci',
        () => doc.pdf.sostituisciTesto(cerca, nuovo, (p) => EstrattoreTesto(doc.pdf).estrai(doc.pdf.pagine()[p]), maiuscole: maiuscole, paroleIntere: parole, incorporabili: FontApp.per));
    if (mounted) avviso(context, quante == 0 ? 'Nessuna occorrenza' : 'Sostituite $quante occorrenze');
  }

  Future<void> _sostituisciImmagine() async {
    final f = await FilePicker.platform.pickFiles(dialogTitle: 'Nuova immagine', type: FileType.custom, allowedExtensions: estensioniImmagini);
    final pth = f?.files.single.path;
    if (pth == null) return;
    final pi = await preparaImmagine(await File(pth).readAsBytes());
    if (pi == null) return;
    await _modifica.operazioneElemento('Sostituisci immagine', (p, e) {
      final im = pi.nel(doc.pdf);
      if (im != null) doc.pdf.sostituisciImmagine(p, e, im.rif);
    });
  }

  Future<void> _ritagliaImmagine() async {
    final c = [for (var i = 0; i < 4; i++) TextEditingController(text: '10')];
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ritaglia l\'immagine'),
        content: SizedBox(
          width: 320,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('Parte da togliere da ogni lato (%).'),
            for (final (i, n) in [(0, 'Sopra'), (1, 'Sotto'), (2, 'Sinistra'), (3, 'Destra')])
              TextField(controller: c[i], keyboardType: TextInputType.number, decoration: InputDecoration(labelText: n, suffixText: '%')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Ritaglia')),
        ],
      ),
    );
    if (ok != true) return;
    double v(int i) => ((double.tryParse(c[i].text.replaceAll(',', '.')) ?? 0) / 100).clamp(0.0, 0.45);
    await _modifica.operazioneElemento('Ritaglia immagine', (p, e) => doc.pdf.ritagliaImmagine(p, e, Rettangolo(v(2), v(1), 1 - v(3), 1 - v(0))));
  }

  Future<void> _stileTracciato() async {
    var colore = 0xFFD9261C;
    var spessore = _modifica.elementoScelto?.spessore ?? 1;
    var cosa = 'tratto';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, agg) => AlertDialog(
          title: const Text('Colore e spessore'),
          content: SizedBox(
            width: 340,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              SegmentedButton<String>(
                segments: const [ButtonSegment(value: 'tratto', label: Text('Contorno')), ButtonSegment(value: 'riempimento', label: Text('Riempimento'))],
                selected: {cosa},
                onSelectionChanged: (x) => agg(() => cosa = x.first),
              ),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final c in coloriTavolozza)
                  InkWell(
                    onTap: () => agg(() => colore = c),
                    child: Container(width: 26, height: 26, decoration: BoxDecoration(color: Color(c), shape: BoxShape.circle, border: Border.all(color: c == colore ? Colors.black : Colors.black12, width: c == colore ? 2.5 : 1))),
                  ),
              ]),
              if (cosa == 'tratto') ...[
                const SizedBox(height: 12),
                Text('Spessore: ${spessore.toStringAsFixed(1)} pt'),
                Slider(value: spessore.clamp(0.25, 20), min: 0.25, max: 20, onChanged: (v) => agg(() => spessore = v)),
              ],
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Applica')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await _modifica.operazioneElemento('Stile del disegno', (p, e) => doc.pdf.stileTracciato(p, e,
        tratto: cosa == 'tratto' ? Colore.argb(colore) : null, riempimento: cosa == 'riempimento' ? Colore.argb(colore) : null, spessore: cosa == 'tratto' ? spessore : null));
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

  Future<void> _stampa() async {
    try {
      final dati = doc.pdf.sicurezza != null ? doc.pdf.salvaCompleto(senzaCifratura: true) : doc.byteAttuali();
      await DocumentoNativo.stampa(dati, nome: doc.titolo, pagine: doc.misure.length);
    } catch (e) {
      if (mounted) avviso(context, 'Stampa non riuscita: $e');
    }
  }

  Future<bool> salva({bool comeCopia = false}) async {
    try {
      if (comeCopia) {
        final dest = await sceltaSalvataggio(context, doc.nomeFile);
        if (dest == null) return false;
        await doc.salva(come: dest);
      } else {
        await doc.salva();
      }
      if (mounted) avviso(context, 'Salvato');
      return true;
    } catch (e) {
      if (mounted) avviso(context, 'Salvataggio non riuscito: $e');
      return false;
    }
  }

  Future<void> _esci() async {
    if (!doc.modificato) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Salvare le modifiche?'),
        content: Text('«${doc.nomeFile}» ha modifiche non salvate.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, 'annulla'), child: const Text('Annulla')),
          TextButton(onPressed: () => Navigator.pop(ctx, 'no'), child: const Text('Non salvare')),
          FilledButton(onPressed: () => Navigator.pop(ctx, 'salva'), child: const Text('Salva')),
        ],
      ),
    );
    if (r == 'salva') {
      if (!await salva()) return;
    }
    if ((r == 'salva' || r == 'no') && mounted) {
      if (r == 'no') doc.modificato = false;
      Navigator.of(context).pop();
    }
  }

  Widget _pannelloLaterale() {
    switch (_pannello) {
      case _Pannello.miniature:
        return PannelloMiniature(doc: doc, disegnatore: _disegnatore, controllo: _controllo);
      case _Pannello.segnalibri:
        return PannelloSegnalibri(doc: doc, controllo: _controllo, suIndirizzo: _apriIndirizzo);
      case _Pannello.ricerca:
        return PannelloRicerca(key: _chiaveRicerca, doc: doc, controllo: _controllo, fuoco: _fuocoRicerca);
      case _Pannello.commenti:
        return PannelloCommenti(
          doc: doc,
          controllo: _controllo,
          selezionato: _commenti.selezionata,
          suApriAllegato: _salvaAllegato,
          suScelta: (a) {
            final r = a.rettangolo;
            _controllo.vaiA(a.pagina, punto: Offset(r.x0, r.y1), animato: true);
            if (_modalita == Modalita.commenti) {
              _commenti.scegli(TipoStrumento.seleziona);
              _commenti.selezionata = a;
              _commenti.aggiorna();
            }
          },
        );
      case _Pannello.firme:
        return PannelloFirme(doc: doc, suScelta: (p) => _controllo.vaiA(p, animato: true));
      case _Pannello.nessuno:
        return const SizedBox.shrink();
    }
  }

  PopupMenuItem<String> _voce(String valore, IconData icona, String testo, {bool scelta = false, String? tasti}) => PopupMenuItem(
        value: valore,
        child: Row(children: [
          Icon(icona, size: 20),
          const SizedBox(width: 12),
          Expanded(child: Text(testo)),
          if (tasti != null) Text(tasti, style: Theme.of(context).textTheme.bodySmall),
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
      case 'orizzontale':
      case 'singola':
      case 'doppia':
      case 'doppiaCopertina':
      case 'libro':
        _cambiaDisposizione(v);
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
        modificaProprieta(context, doc);
      case 'condividi':
        _condividi();
      case 'salva':
        salva();
      case 'copia':
        salva(comeCopia: true);
      case 'stampa':
        _stampa();
      case 'opuscolo':
        creaOpuscoloDialogo(context, doc, apri: (percorso) async {
          final d = await DocumentoAperto.apri(percorso);
          if (mounted) await Navigator.of(context).push(MaterialPageRoute(builder: (_) => LettoreSchermata(doc: d)));
        });
      case 'vai':
        _chiediPagina();
      case 'autore':
        _nomeAutore();
      case 'proteggi':
        doc.pdf.sicurezza == null ? proteggiDocumento(context, doc) : togliProtezione(context, doc);
      case 'firme':
        setState(() => _impostaModalita(Modalita.proteggi));
        _mostra(_Pannello.firme);
      case 'id':
        scegliIdDigitale(context, perFirmare: false);
      case 'ocr':
        riconosciTesto(context, doc, paginaCorrente: c.paginaCorrente);
      case 'esporta':
        esportaDocumento(context, doc);
      case 'confronta':
        confrontaCon(context, doc);
      case 'riduci':
        riduciDimensioni(context, doc);
      case 'azioni':
        scegliEdEseguiFlusso(context, doc);
      case 'versioni':
        mostraVersioni(context, doc, apriCopia: (copia) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => LettoreSchermata(doc: copia))));
      case 'penna':
        imp.soloPenna.value = !imp.soloPenna.value;
    }
  }

  Future<(String, String)?> _chiediGruppo(String gruppo, String valore) async {
    final g = TextEditingController(text: gruppo), v = TextEditingController(text: valore);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Pulsante di scelta'),
        content: SizedBox(
          width: 400,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('I pulsanti con lo stesso gruppo si escludono a vicenda: se ne può scegliere uno solo.', style: Theme.of(ctx).textTheme.bodySmall),
            TextField(controller: g, decoration: const InputDecoration(labelText: 'Gruppo')),
            TextField(controller: v, autofocus: true, decoration: const InputDecoration(labelText: 'Valore di questo pulsante')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('OK')),
        ],
      ),
    );
    if (ok != true || g.text.trim().isEmpty || v.text.trim().isEmpty) return null;
    return (g.text.trim(), v.text.trim());
  }

  Future<void> _appiattisci() async {
    var moduli = true, commenti = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, agg) => AlertDialog(
          title: const Text('Appiattisci'),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('Gli elementi scelti diventano parte fissa della pagina: restano visibili e stampabili, ma non si possono più modificare.'),
              CheckboxListTile(contentPadding: EdgeInsets.zero, title: const Text('Campi dei moduli'), value: moduli, onChanged: (v) => agg(() => moduli = v!)),
              CheckboxListTile(contentPadding: EdgeInsets.zero, title: const Text('Commenti e timbri'), value: commenti, onChanged: (v) => agg(() => commenti = v!)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
            FilledButton(onPressed: moduli || commenti ? () => Navigator.pop(ctx, true) : null, child: const Text('Appiattisci')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await doc.modifica('Appiattisci', () => doc.pdf.appiattisciModulo(moduli: moduli, commenti: commenti));
    _prepara.ricarica();
    if (mounted) avviso(context, 'Fatto');
  }

  Future<void> _applicaRedazioni() async {
    final n = _redazione.segni().length;
    if (!await conferma(context, 'Applicare le redazioni?', n == 1 ? 'Il contenuto sotto il segno sarà eliminato per sempre dal documento (testo, immagini e disegni).' : 'Il contenuto sotto i $n segni sarà eliminato per sempre dal documento (testo, immagini e disegni).',
        conferma: 'Applica', pericoloso: true)) {
      return;
    }
    if (!mounted) return;
    try {
      final fatte = await conAttesa(context, 'Redazione in corso…', () => applicaRedazioniApp(doc, (d) => rgbaDa(d, latoMassimo: 1 << 20)));
      doc.salvaPerIntero = true;
      if (!mounted) return;
      final pulire = await conferma(context, 'Redazione applicata', fatte == 1 ? 'Applicata 1 redazione. Togliere anche i dati nascosti (metadati, testo invisibile, allegati)?' : 'Applicate $fatte redazioni. Togliere anche i dati nascosti (metadati, testo invisibile, allegati)?',
          conferma: 'Sì, controlla');
      if (pulire && mounted) await pulisciDocumento(context, doc);
      if (mounted) avviso(context, 'Salvare il documento: Codex lo riscrive per intero, così il contenuto tolto non resta nel file');
    } catch (e) {
      if (mounted) avviso(context, 'Redazione non riuscita: $e');
    }
  }

  Future<void> _nomeAutore() async {
    final t = await chiediTesto(context, 'Nome dell\'autore', 'Compare nei commenti', iniziale: Impostazioni.istanza.autore.value, conferma: 'Salva');
    if (t != null) Impostazioni.istanza.autore.value = t.trim();
  }

  Future<void> _chiediPagina() async {
    final t = await chiediTesto(context, 'Vai alla pagina', 'Numero o etichetta (1–${doc.misure.length})', tastiera: TextInputType.text);
    if (t != null) _vaiAPagina(t);
  }

  /// Campo di testo in modifica, sopra la pagina.
  Widget? _sovrapposizione(int pagina, Matrice m, Size misura) {
    final im = _modifica.inModifica;
    if (_modalita == Modalita.modifica && im != null && im.pagina == pagina) {
      final b = im.blocco;
      Rect rect;
      if (b != null) {
        final r = b.riquadro;
        final (x0, y0) = m.applica(r.x0, r.y1);
        final (x1, y1) = m.applica(r.x1, r.y0);
        rect = Rect.fromPoints(Offset(x0, y0), Offset(x1, y1));
      } else {
        final (x0, y0) = m.applica(im.ox, im.oy + 12);
        rect = Rect.fromLTWH(x0, y0, im.larghezza * m.scalaMedia, 40);
      }
      return Positioned(
        left: rect.left - 4,
        top: math.max(0, rect.top - 52),
        width: math.max(rect.width + 8, 380),
        child: EditorTesto(key: ValueKey(b?.riquadro.toString() ?? 'nuovo'), gestore: _modifica, modifica: im, scala: m.scalaMedia, larghezza: rect.width + 8),
      );
    }
    final a = _compila.attivo;
    if (_modalita != Modalita.compila || a == null || a.$2.pagina != pagina) return null;
    final (campo, w) = a;
    final r = w.rettangolo;
    final (x0, y0) = m.applica(r.x0, r.y1);
    final (x1, y1) = m.applica(r.x1, r.y0);
    final rect = Rect.fromPoints(Offset(x0, y0), Offset(x1, y1));
    final (_, dimDa, _) = campo.aspettoTesto;
    final scala = m.scalaMedia;
    final dim = (dimDa > 0 ? dimDa : math.min(12.0, r.altezza * 0.7)) * scala;
    return Positioned.fromRect(
      rect: campo.multiriga ? rect : rect.inflate(1),
      child: _EditorCampo(
        key: ValueKey('${campo.nome}-${w.rif.numero}'),
        campo: campo,
        dimensione: dim.clamp(6, 80).toDouble(),
        suConferma: (v, {successivo = false, precedente = false}) => _compila.conferma(v, successivo: successivo, precedente: precedente),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final largo = _largo(context);
    if (!_pannelloScelto && largo && _pannello == _Pannello.nessuno && doc.misure.length > 1 && _modalita == Modalita.lettura) {
      _pannello = _Pannello.miniature;
    }
    final tema = Theme.of(context);
    final c = _controllo;
    final zoomTesto = '${(c.zoom * 100).round()}%';
    final etichette = MediaQuery.sizeOf(context).width >= 1060;
    final schedeModalita = SegmentedButton<Modalita>(
      showSelectedIcon: false,
      style: const ButtonStyle(visualDensity: VisualDensity.compact),
      segments: [
        ButtonSegment(value: Modalita.lettura, icon: const Icon(Icons.chrome_reader_mode_outlined, size: 18), label: etichette ? const Text('Leggi') : null, tooltip: 'Leggi'),
        ButtonSegment(value: Modalita.commenti, icon: const Icon(Icons.mode_comment_outlined, size: 18), label: etichette ? const Text('Commenta') : null, tooltip: 'Commenta'),
        ButtonSegment(value: Modalita.compila, icon: const Icon(Icons.draw_outlined, size: 18), label: etichette ? const Text('Compila e firma') : null, tooltip: 'Compila e firma'),
        ButtonSegment(value: Modalita.modifica, icon: const Icon(Icons.edit_document, size: 18), label: etichette ? const Text('Modifica') : null, tooltip: 'Modifica testo e immagini'),
        ButtonSegment(value: Modalita.pagine, icon: const Icon(Icons.auto_awesome_mosaic_outlined, size: 18), label: etichette ? const Text('Pagine') : null, tooltip: 'Organizza le pagine'),
        ButtonSegment(value: Modalita.prepara, icon: const Icon(Icons.dynamic_form_outlined, size: 18), label: etichette ? const Text('Prepara modulo') : null, tooltip: 'Prepara il modulo: crea e sistema i campi'),
        ButtonSegment(value: Modalita.proteggi, icon: const Icon(Icons.shield_outlined, size: 18), label: etichette ? const Text('Proteggi') : null, tooltip: 'Redigi, firma con certificato, proteggi'),
      ],
      selected: {_modalita},
      onSelectionChanged: (s) => setState(() => _impostaModalita(s.first)),
    );
    final barra = AppBar(
      titleSpacing: 0,
      leading: IconButton(icon: const Icon(Icons.arrow_back), tooltip: 'Indietro', onPressed: _esci),
      title: Row(children: [
        Flexible(child: Text(doc.titolo, overflow: TextOverflow.ellipsis)),
        if (doc.modificato) Padding(padding: const EdgeInsets.only(left: 6), child: Icon(Icons.circle, size: 8, color: tema.colorScheme.primary)),
      ]),
      actions: [
        IconButton(tooltip: doc.cosaAnnullare == null ? 'Annulla' : 'Annulla: ${doc.cosaAnnullare}', icon: const Icon(Icons.undo), onPressed: doc.puoAnnullare ? doc.annulla : null),
        IconButton(tooltip: doc.cosaRipetere == null ? 'Ripeti' : 'Ripeti: ${doc.cosaRipetere}', icon: const Icon(Icons.redo), onPressed: doc.puoRipetere ? doc.ripeti : null),
        if (doc.modificato) IconButton(tooltip: 'Salva (Ctrl+S)', icon: const Icon(Icons.save_outlined), onPressed: salva),
        IconButton(tooltip: 'Tutti gli strumenti', icon: const Icon(Icons.apps_rounded), onPressed: _strumenti),
        if (_modalita != Modalita.pagine) ...[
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
            tooltip: 'Commenti',
            isSelected: _pannello == _Pannello.commenti,
            icon: const Icon(Icons.forum_outlined),
            selectedIcon: const Icon(Icons.forum),
            onPressed: () => _mostra(_Pannello.commenti),
          ),
          IconButton(tooltip: 'Cerca (Ctrl+F)', isSelected: _pannello == _Pannello.ricerca, icon: const Icon(Icons.search), onPressed: () => _mostra(_Pannello.ricerca)),
        ],
        if (largo && _modalita != Modalita.pagine) ...[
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
          IconButton(tooltip: 'Riduci', icon: const Icon(Icons.remove), onPressed: c.zoomMeno),
          SizedBox(width: 48, child: Text(zoomTesto, textAlign: TextAlign.center, style: tema.textTheme.bodyMedium)),
          IconButton(tooltip: 'Ingrandisci', icon: const Icon(Icons.add), onPressed: c.zoomPiu),
        ] else if (_modalita != Modalita.pagine)
          TextButton(onPressed: _chiediPagina, child: Text('${c.paginaCorrente + 1}/${doc.misure.length}')),
        if (_modalita != Modalita.pagine)
          PopupMenuButton<String>(
            tooltip: 'Modo di lettura',
            icon: Icon(nomiDisposizioni[c.disposizione]?.$2 ?? Icons.view_day_outlined),
            onSelected: _cambiaDisposizione,
            itemBuilder: (_) => [for (final e in nomiDisposizioni.entries) _voce(e.key, e.value.$2, e.value.$1, scelta: c.disposizione == e.key)],
          ),
        PopupMenuButton<String>(
          tooltip: 'Altro',
          onSelected: _menu,
          itemBuilder: (_) => [
            _voce('salva', Icons.save_outlined, 'Salva', tasti: 'Ctrl+S'),
            _voce('copia', Icons.save_as_outlined, 'Salva con nome…'),
            _voce('stampa', Icons.print_outlined, 'Stampa…', tasti: 'Ctrl+P'),
            _voce('opuscolo', Icons.menu_book, 'Stampa come opuscolo…'),
            _voce('condividi', Icons.ios_share, 'Condividi…'),
            _voce('esporta', Icons.output, 'Esporta in Word, Excel, immagini…'),
            const PopupMenuDivider(),
            _voce('ocr', Icons.document_scanner_outlined, 'Riconosci il testo (OCR)…'),
            _voce('confronta', Icons.compare_outlined, 'Confronta con un altro documento…'),
            _voce('riduci', Icons.compress, 'Riduci le dimensioni del file…'),
            _voce('azioni', Icons.playlist_play, 'Azioni guidate…'),
            _voce('versioni', Icons.history, 'Cronologia delle versioni…'),
            const PopupMenuDivider(),
            _voce('larghezza', Icons.swap_horiz, 'Adatta alla larghezza', scelta: c.adattamento == Adattamento.larghezza),
            _voce('pagina', Icons.fit_screen_outlined, 'Pagina intera', scelta: c.adattamento == Adattamento.pagina),
            _voce('reale', Icons.crop_original, 'Dimensioni reali (100%)'),
            const PopupMenuDivider(),
            for (final e in nomiDisposizioni.entries) _voce(e.key, e.value.$2, e.value.$1, scelta: c.disposizione == e.key),
            const PopupMenuDivider(),
            _voce('ruotaD', Icons.rotate_right, 'Ruota la vista a destra'),
            _voce('ruotaS', Icons.rotate_left, 'Ruota la vista a sinistra'),
            _voce('notte', Icons.dark_mode_outlined, 'Modalità notte', scelta: c.notte),
            _voce('mano', Icons.pan_tool_outlined, 'Strumento mano', scelta: c.strumento == Strumento.mano),
            _voce('penna', Icons.edit, 'Disegna solo con la penna', scelta: c.soloPenna),
            _voce('vai', Icons.numbers, 'Vai alla pagina…'),
            const PopupMenuDivider(),
            _voce('proprieta', Icons.info_outline, 'Proprietà del documento…'),
            _voce('autore', Icons.person_outline, 'Nome dell\'autore dei commenti…'),
            const PopupMenuDivider(),
            _voce('proteggi', doc.pdf.sicurezza == null ? Icons.lock_outline : Icons.lock_open_outlined, doc.pdf.sicurezza == null ? 'Proteggi con password…' : 'Togli la protezione'),
            _voce('firme', Icons.fact_check_outlined, 'Firme digitali'),
            _voce('id', Icons.badge_outlined, 'ID digitali…'),
          ],
        ),
        const SizedBox(width: 4),
      ],
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(46),
        child: Padding(padding: const EdgeInsets.only(bottom: 6), child: Center(child: schedeModalita)),
      ),
    );
    Widget? tavolozza;
    if (_modalita == Modalita.commenti) tavolozza = TavolozzaCommenti(gestore: _commenti);
    if (_modalita == Modalita.compila) tavolozza = TavolozzaCompila(gestore: _compila);
    if (_modalita == Modalita.modifica) {
      tavolozza = TavolozzaModifica(
        gestore: _modifica,
        suTrovaSostituisci: _trovaSostituisci,
        suSostituisciImmagine: _sostituisciImmagine,
        suRitaglia: _ritagliaImmagine,
        suStileTracciato: _stileTracciato,
        suCaratteri: () => caratteriDelDocumento(context, doc),
      );
    }
    if (_modalita == Modalita.prepara) {
      tavolozza = TavolozzaPrepara(
        gestore: _prepara,
        suProprieta: () {
          final s = _prepara.selezionato;
          if (s != null) proprietaCampo(context, doc, s.$1);
        },
        suRiconosci: () async {
          final n = await _prepara.riconosci();
          if (mounted) avviso(context, n == 0 ? 'Nessun campo riconosciuto' : (n == 1 ? 'Aggiunto 1 campo' : 'Aggiunti $n campi'));
        },
        suCalcola: () async {
          final cambiati = await doc.modifica('Ricalcola', () => doc.pdf.ricalcola(), testoCambiato: false);
          if (mounted) avviso(context, cambiati.isEmpty ? 'Nessun valore da aggiornare' : 'Aggiornati: ${cambiati.join(', ')}');
        },
        suAppiattisci: _appiattisci,
      );
    }
    if (_modalita == Modalita.proteggi) {
      tavolozza = TavolozzaProteggi(
        gestore: _redazione,
        segni: _redazione.segni().length,
        protetto: doc.pdf.sicurezza != null,
        suCercaRedigi: () async {
          final n = await cercaERedigi(context, doc);
          if (n != null && mounted) avviso(context, n == 0 ? 'Nessuna occorrenza trovata' : (n == 1 ? 'Segnata 1 occorrenza' : 'Segnate $n occorrenze'));
        },
        suApplica: _applicaRedazioni,
        suFirme: () => _mostra(_Pannello.firme),
        suIdDigitali: () => scegliIdDigitale(context, perFirmare: false),
        suProteggi: () => proteggiDocumento(context, doc),
        suTogliProtezione: () => togliProtezione(context, doc),
        suPulisci: () => pulisciDocumento(context, doc),
        suAppiattisci: _appiattisci,
      );
    }
    final libro = c.disposizione == 'libro' && _modalita == Modalita.lettura;
    final vista = libro ? VistaLibro(doc: doc, controllo: c) : VistaPagine(doc: doc, disegnatore: _disegnatore, controllo: c, suCollegamento: _apriIndirizzo, sovrapposizione: _sovrapposizione);
    Widget corpo;
    if (_modalita == Modalita.pagine) {
      corpo = OrganizzaPagine(
        doc: doc,
        disegnatore: _disegnatore,
        suApri: (i) {
          setState(() => _impostaModalita(Modalita.lettura));
          WidgetsBinding.instance.addPostFrameCallback((_) => _controllo.vaiA(i));
        },
      );
    } else if (_pannello == _Pannello.nessuno) {
      corpo = vista;
    } else if (largo) {
      corpo = Row(children: [
        SizedBox(width: _pannello == _Pannello.miniature ? 176 : 320, child: Material(color: tema.colorScheme.surface, child: _pannelloLaterale())),
        const VerticalDivider(width: 1),
        Expanded(child: vista),
      ]);
    } else {
      corpo = Column(children: [
        Expanded(flex: 3, child: vista),
        const Divider(height: 1),
        Expanded(flex: 2, child: Material(color: tema.colorScheme.surface, child: _pannelloLaterale())),
      ]);
    }
    if (tavolozza != null) corpo = Column(children: [tavolozza, const Divider(height: 1), Expanded(child: corpo)]);
    return PopScope(
      canPop: !doc.modificato,
      onPopInvokedWithResult: (fatto, _) {
        if (!fatto) _esci();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyF, control: true): () => _mostra(_Pannello.ricerca),
          const SingleActivator(LogicalKeyboardKey.keyF, meta: true): () => _mostra(_Pannello.ricerca),
          const SingleActivator(LogicalKeyboardKey.keyG, control: true): () => _chiaveRicerca.currentState?.successivo(),
          const SingleActivator(LogicalKeyboardKey.keyG, meta: true): () => _chiaveRicerca.currentState?.successivo(),
          const SingleActivator(LogicalKeyboardKey.f3): () => _chiaveRicerca.currentState?.successivo(),
          const SingleActivator(LogicalKeyboardKey.keyS, control: true): salva,
          const SingleActivator(LogicalKeyboardKey.keyS, meta: true): salva,
          const SingleActivator(LogicalKeyboardKey.keyS, control: true, shift: true): () => salva(comeCopia: true),
          const SingleActivator(LogicalKeyboardKey.keyS, meta: true, shift: true): () => salva(comeCopia: true),
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true): doc.annulla,
          const SingleActivator(LogicalKeyboardKey.keyZ, meta: true): doc.annulla,
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true, shift: true): doc.ripeti,
          const SingleActivator(LogicalKeyboardKey.keyZ, meta: true, shift: true): doc.ripeti,
          const SingleActivator(LogicalKeyboardKey.keyY, control: true): doc.ripeti,
          const SingleActivator(LogicalKeyboardKey.keyP, control: true): _stampa,
          const SingleActivator(LogicalKeyboardKey.keyP, meta: true): _stampa,
        },
        child: Scaffold(
          appBar: barra,
          body: Stack(children: [
            Positioned.fill(child: corpo),
            if (c.selezione != null && !c.selezione!.vuota && _modalita != Modalita.pagine)
              Positioned(
                right: 16,
                bottom: 16,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  FloatingActionButton.small(
                    heroTag: 'evidenzia',
                    tooltip: 'Evidenzia la selezione',
                    onPressed: () async {
                      final s = c.selezione!;
                      final t = doc.testo(s.pagina);
                      final quad = [for (final q in t.quadrilateri(s.inizio, s.fine)) quadDaPunti(q[0].x, q[0].y, q[1].x, q[1].y, q[2].x, q[2].y, q[3].x, q[3].y)];
                      c.selezione = null;
                      final st = _commenti.stile(TipoStrumento.evidenzia).stile;
                      await doc.modifica(
                          'Evidenzia',
                          () => doc.pdf.aggiungiMarcatura(s.pagina, 'Highlight', quad, st,
                              autore: Impostazioni.istanza.autore.value, testoMarcato: t.testo.substring(s.inizio, s.fine.clamp(0, t.testo.length))),
                          testoCambiato: false);
                    },
                    child: const Icon(Icons.border_color_outlined),
                  ),
                  const SizedBox(width: 10),
                  FloatingActionButton.extended(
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
                ]),
              ),
            if (_modalita == Modalita.commenti && _commenti.selezionata != null)
              Positioned(
                left: 16,
                bottom: 16,
                child: _AzioniCommento(
                  a: _commenti.selezionata!,
                  suModifica: () => _commenti.modificaTesto(_commenti.selezionata!),
                  suElimina: () {
                    final a = _commenti.selezionata!;
                    _commenti.selezionata = null;
                    doc.modifica('Elimina commento', () => doc.pdf.eliminaAnnotazione(a), testoCambiato: false);
                  },
                  suAllegato: _commenti.selezionata!.tipo == 'FileAttachment' ? () => _salvaAllegato(_commenti.selezionata!) : null,
                  suTesto: _commenti.selezionata!.tipo == 'Ink'
                      ? () {
                          final a = _commenti.selezionata!;
                          _commenti.selezionata = null;
                          scritturaInTesto(context, doc, a);
                        }
                      : null,
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

class _AzioniCommento extends StatelessWidget {
  const _AzioniCommento({required this.a, required this.suModifica, required this.suElimina, this.suAllegato, this.suTesto});
  final Annotazione a;
  final VoidCallback suModifica, suElimina;
  final VoidCallback? suAllegato, suTesto;

  @override
  Widget build(BuildContext context) {
    return Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(14),
      color: Theme.of(context).colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Text(nomeTipo(a.tipo), style: Theme.of(context).textTheme.titleSmall)),
          IconButton(tooltip: a.tipo == 'FreeText' ? 'Modifica il testo' : 'Commento', icon: const Icon(Icons.edit_outlined), onPressed: suModifica),
          if (suAllegato != null) IconButton(tooltip: 'Salva l\'allegato', icon: const Icon(Icons.download_outlined), onPressed: suAllegato),
          if (suTesto != null) IconButton(tooltip: 'Trasforma la scrittura a mano in testo', icon: const Icon(Icons.text_fields), onPressed: suTesto),
          IconButton(tooltip: 'Elimina (Canc)', icon: const Icon(Icons.delete_outline), onPressed: suElimina),
        ]),
      ),
    );
  }
}

/// Campo di testo di un modulo, scritto direttamente sulla pagina.
class _EditorCampo extends StatefulWidget {
  const _EditorCampo({super.key, required this.campo, required this.dimensione, required this.suConferma});
  final Campo campo;
  final double dimensione;
  final Future<void> Function(String v, {bool successivo, bool precedente}) suConferma;

  @override
  State<_EditorCampo> createState() => _EditorCampoState();
}

class _EditorCampoState extends State<_EditorCampo> {
  late final _t = TextEditingController(text: widget.campo.valore);
  final _f = FocusNode();
  bool _fatto = false;

  @override
  void initState() {
    super.initState();
    _f.addListener(() {
      if (!_f.hasFocus) _chiudi();
    });
  }

  @override
  void dispose() {
    _t.dispose();
    _f.dispose();
    super.dispose();
  }

  void _chiudi({bool successivo = false, bool precedente = false}) {
    if (_fatto) return;
    _fatto = true;
    widget.suConferma(_t.text, successivo: successivo, precedente: precedente);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.campo;
    return Focus(
      onKeyEvent: (n, e) {
        if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.tab) {
          _chiudi(successivo: !HardwareKeyboard.instance.isShiftPressed, precedente: HardwareKeyboard.instance.isShiftPressed);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Material(
        color: const Color(0xFFF0F5FF),
        child: TextField(
          controller: _t,
          focusNode: _f,
          autofocus: true,
          obscureText: c.password,
          maxLength: c.lunghezzaMassima,
          maxLines: c.multiriga ? null : 1,
          expands: c.multiriga,
          textAlign: switch (c.allineamento) { 1 => TextAlign.center, 2 => TextAlign.right, _ => TextAlign.left },
          style: TextStyle(fontSize: widget.dimensione, color: Colors.black, fontFamily: 'Inter', height: 1.1),
          decoration: const InputDecoration(
            isDense: true,
            filled: false,
            counterText: '',
            contentPadding: EdgeInsets.symmetric(horizontal: 2, vertical: 1),
            border: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2E6BE6), width: 1.5), borderRadius: BorderRadius.zero),
            focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2E6BE6), width: 1.5), borderRadius: BorderRadius.zero),
          ),
          onSubmitted: (_) => _chiudi(successivo: true),
        ),
      ),
    );
  }
}
