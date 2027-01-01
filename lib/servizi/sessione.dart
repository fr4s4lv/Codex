import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:pdf_nativo/pdf_nativo.dart';

import '../motore.dart';
import 'biblioteca.dart';
import 'versioni.dart';

/// Un documento aperto: il motore di Codex (struttura, testo, modifiche) e il
/// visualizzatore del sistema (disegno delle pagine), tenuti allineati.
class DocumentoAperto extends ChangeNotifier {
  String percorso;
  PdfDocumento pdf;
  DocumentoNativo nativo;
  String password;

  /// Pagine del motore e loro misure visualizzate (in punti, già ruotate).
  List<PdfPagina> pagine;
  List<ui.Size> misure;
  List<String> etichette;

  /// Cresce a ogni modifica: le immagini disegnate con una versione precedente non valgono più.
  int versione = 0;
  bool modificato = false;
  final Map<int, TestoPagina> _testi = {};
  EstrattoreTesto _estrattore;

  DocumentoAperto._(this.percorso, this.pdf, this.nativo, this.password, this.pagine, this.misure, this.etichette)
      : _estrattore = EstrattoreTesto(pdf) {
    aperti.add(percorso);
  }

  /// Documenti aperti in questo momento (la sincronizzazione non li sostituisce mentre si lavora).
  static final Set<String> aperti = {};

  String get titolo {
    final t = pdf.proprieta()['Title']?.trim();
    return (t != null && t.isNotEmpty) ? t : p.basenameWithoutExtension(percorso);
  }

  String get nomeFile => p.basename(percorso);

  /// Apre il file. Lancia [PasswordRichiesta] se serve la password.
  static Future<DocumentoAperto> apri(String percorso, {String password = ''}) async {
    final dati = await File(percorso).readAsBytes();
    return daByte(percorso, dati, password: password);
  }

  static Future<DocumentoAperto> daByte(String percorso, Uint8List dati, {String password = ''}) async {
    final pdf = PdfDocumento.apri(dati, password: password);
    final nativo = await DocumentoNativo.apri(_perIlDisegno(pdf, dati));
    final pagine = pdf.pagine();
    return DocumentoAperto._(percorso, pdf, nativo, password, pagine, _misure(pagine), pdf.etichettePagine(pagine.length));
  }

  static List<ui.Size> _misure(List<PdfPagina> pagine) => [for (final pg in pagine) ui.Size(pg.larghezza, pg.altezza)];

  /// Byte da dare al visualizzatore: i documenti cifrati (o ricostruiti perché danneggiati)
  /// si passano già decifrati e riparati dal motore, così il disegno corrisponde a ciò che Codex legge.
  static Uint8List _perIlDisegno(PdfDocumento pdf, Uint8List originali) {
    if (pdf.sicurezza != null || pdf.ricostruito) return pdf.salvaCompleto(senzaCifratura: true);
    if (pdf.modificato) return pdf.salvaIncrementale();
    return originali;
  }

  /// Testo della pagina (calcolato una volta sola).
  TestoPagina testo(int i) => _testi.putIfAbsent(i, () {
        try {
          return _estrattore.estrai(pagine[i]);
        } catch (_) {
          return TestoPagina(const [], const [], '', const []);
        }
      });

  bool testoPronto(int i) => _testi.containsKey(i);

  // ---------------------------------------------------------------------------
  // Annulla e ripeti

  final List<(String, StatoModifiche)> _annulla = [];
  final List<(String, StatoModifiche)> _ripeti = [];
  int _salvataA = 0;

  bool get puoAnnullare => _annulla.isNotEmpty;
  bool get puoRipetere => _ripeti.isNotEmpty;
  String? get cosaAnnullare => _annulla.isEmpty ? null : _annulla.last.$1;
  String? get cosaRipetere => _ripeti.isEmpty ? null : _ripeti.last.$1;

  /// Esegue una modifica con il motore, la rende annullabile e aggiorna il disegno.
  Future<T> modifica<T>(String descrizione, T Function() f, {bool testoCambiato = true}) async {
    final prima = pdf.fotografa();
    final T r;
    try {
      r = f();
    } catch (e) {
      pdf.ripristina(prima);
      rethrow;
    }
    _annulla.add((descrizione, prima));
    if (_annulla.length > 100) _annulla.removeAt(0);
    _ripeti.clear();
    await aggiornaDopoModifica(testoCambiato: testoCambiato);
    return r;
  }

  Future<void> annulla() async {
    if (_annulla.isEmpty) return;
    final (d, s) = _annulla.removeLast();
    _ripeti.add((d, pdf.fotografa()));
    pdf.ripristina(s);
    await aggiornaDopoModifica();
  }

  Future<void> ripeti() async {
    if (_ripeti.isEmpty) return;
    final (d, s) = _ripeti.removeLast();
    _annulla.add((d, pdf.fotografa()));
    pdf.ripristina(s);
    await aggiornaDopoModifica();
  }

  /// Da chiamare dopo ogni modifica fatta con il motore: aggiorna il disegno.
  Future<void> aggiornaDopoModifica({bool testoCambiato = true}) async {
    modificato = _annulla.length != _salvataA || _daSalvare;
    final dati = _perIlDisegno(pdf, pdf.dati);
    final nuovo = await DocumentoNativo.apri(dati);
    final vecchio = nativo;
    nativo = nuovo;
    unawaited(vecchio.chiudi());
    pagine = pdf.pagine();
    misure = _misure(pagine);
    etichette = pdf.etichettePagine(pagine.length);
    if (testoCambiato) {
      _testi.clear();
      _estrattore = EstrattoreTesto(pdf);
    }
    versione++;
    notifyListeners();
  }

  /// Modifiche fatte fuori da [modifica] (es. documenti creati da zero) che vanno comunque salvate.
  bool _daSalvare = false;
  void segnaDaSalvare() {
    _daSalvare = true;
    modificato = true;
    notifyListeners();
  }

  /// Salva sul file. Il documento resta aperto con le sue modifiche (e si possono ancora annullare):
  /// il salvataggio incrementale riscrive ogni volta il file originale con tutte le modifiche in coda.
  /// Dopo una redazione o la pulizia dei dati nascosti il file va riscritto per intero:
  /// un salvataggio incrementale lascerebbe nel file le versioni precedenti.
  bool salvaPerIntero = false;

  Future<void> salva({String? come, bool completo = false}) async {
    final intero = completo || salvaPerIntero;
    final dati = intero ? pdf.salvaCompleto() : pdf.salvaIncrementale();
    final dest = come ?? percorso;
    // cronologia: si tiene la versione che sta per essere sovrascritta
    final descrizione = [for (var i = _salvataA; i < _annulla.length; i++) if (i >= 0) _annulla[i].$1].toSet().join(', ');
    if (come != null && come != percorso) await Versioni.istanza.sposta(percorso, come);
    await Versioni.istanza.conserva(dest, descrizione: descrizione.isEmpty ? 'Versione precedente' : 'Prima di: $descrizione');
    final tmp = File('$dest.codex-tmp');
    await tmp.writeAsBytes(dati, flush: true);
    await tmp.rename(dest);
    aperti.remove(percorso);
    percorso = dest;
    aperti.add(dest);
    _salvataA = _annulla.length;
    _daSalvare = false;
    modificato = false;
    if (intero) {
      // il motore riparte dal file riscritto, così i salvataggi successivi non riportano il contenuto tolto
      pdf = PdfDocumento.apri(dati, password: password);
      _annulla.clear();
      _ripeti.clear();
      _salvataA = 0;
      salvaPerIntero = false;
      await aggiornaDopoModifica();
    }
    Biblioteca.istanza.registra(dest, titolo: titolo, pagine: pagine.length);
    try {
      await File(Biblioteca.istanza.miniatura(dest)).delete();
      Biblioteca.istanza.miniaturaCambiata();
    } catch (_) {}
    notifyListeners();
  }

  /// Sostituisce tutto il documento con [dati] (dopo una firma digitale o un cambio di protezione):
  /// il motore riparte da questi byte, che vanno salvati così come sono. Annulla e ripeti ripartono da zero.
  /// Riscrive il documento per intero in memoria (prima di una firma, dopo una redazione).
  Future<void> riscriviPerIntero() async {
    await sostituisci(pdf.salvaCompleto(), password: password);
    salvaPerIntero = false;
  }

  Future<void> sostituisci(Uint8List dati, {String password = ''}) async {
    final nuovoPdf = PdfDocumento.apri(dati, password: password);
    pdf = nuovoPdf;
    this.password = password;
    _annulla.clear();
    _ripeti.clear();
    _salvataA = 0;
    _daSalvare = true;
    await aggiornaDopoModifica();
  }

  /// Byte attuali del documento (per condividere o esportare senza salvare sul file).
  Uint8List byteAttuali() => pdf.modificato ? pdf.salvaIncrementale() : pdf.dati;

  Future<void> chiudi() async {
    aperti.remove(percorso);
    await nativo.chiudi();
  }

  @override
  void dispose() {
    nativo.chiudi();
    super.dispose();
  }
}
