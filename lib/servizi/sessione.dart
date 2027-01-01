import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:pdf_nativo/pdf_nativo.dart';

import '../motore.dart';
import 'biblioteca.dart';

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
      : _estrattore = EstrattoreTesto(pdf);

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

  /// Da chiamare dopo ogni modifica fatta con il motore: aggiorna il disegno.
  Future<void> aggiornaDopoModifica({bool testoCambiato = true}) async {
    modificato = true;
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

  /// Salva sul file (incrementale se possibile) e riapre il documento dai byte salvati.
  Future<void> salva({String? come, bool completo = false}) async {
    final dati = completo ? pdf.salvaCompleto() : pdf.salvaIncrementale();
    final dest = come ?? percorso;
    final tmp = File('$dest.codex-tmp');
    await tmp.writeAsBytes(dati, flush: true);
    await tmp.rename(dest);
    percorso = dest;
    pdf = PdfDocumento.apri(dati, password: password);
    _estrattore = EstrattoreTesto(pdf);
    _testi.clear();
    pagine = pdf.pagine();
    modificato = false;
    Biblioteca.istanza.registra(dest, titolo: titolo, pagine: pagine.length);
    notifyListeners();
  }

  /// Byte attuali del documento (per condividere o esportare senza salvare sul file).
  Uint8List byteAttuali() => pdf.modificato ? pdf.salvaIncrementale() : pdf.dati;

  Future<void> chiudi() async {
    await nativo.chiudi();
  }

  @override
  void dispose() {
    nativo.chiudi();
    super.dispose();
  }
}
