import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

class ErrorePdfNativo implements Exception {
  final String codice;
  final String messaggio;
  ErrorePdfNativo(this.codice, this.messaggio);
  bool get password => codice == 'password';
  @override
  String toString() => messaggio;
}

/// Documento aperto dal visualizzatore del sistema.
class DocumentoNativo {
  final int id;
  final int pagine;
  bool _chiuso = false;
  DocumentoNativo._(this.id, this.pagine);

  static const _c = MethodChannel('codex/pdf_nativo');

  static Future<DocumentoNativo> apri(Uint8List dati, {String password = ''}) async {
    try {
      final r = await _c.invokeMapMethod<String, dynamic>('apri', {'dati': dati, 'password': password});
      return DocumentoNativo._(r!['id'] as int, r['pagine'] as int);
    } on PlatformException catch (e) {
      throw ErrorePdfNativo(e.code, e.message ?? e.code);
    }
  }

  /// Disegna l'area [area] (x, y, larghezza, altezza in frazioni della pagina visualizzata)
  /// in un'immagine di [larghezza]×[altezza] pixel.
  Future<ui.Image> disegna(int pagina, int larghezza, int altezza,
      {List<double> area = const [0, 0, 1, 1], bool annotazioni = true}) async {
    if (_chiuso) throw ErrorePdfNativo('documento', 'documento chiuso');
    Map<String, dynamic>? r;
    try {
      r = await _c.invokeMapMethod<String, dynamic>('disegna', {
        'id': id,
        'pagina': pagina,
        'larghezza': larghezza,
        'altezza': altezza,
        'area': area,
        'annotazioni': annotazioni,
      });
    } on PlatformException catch (e) {
      throw ErrorePdfNativo(e.code, e.message ?? e.code);
    }
    final w = r!['larghezza'] as int, h = r['altezza'] as int;
    if (r['png'] != null) {
      final codec = await ui.instantiateImageCodec(r['png'] as Uint8List);
      final f = await codec.getNextFrame();
      return f.image;
    }
    final rgba = r['rgba'] as Uint8List;
    final c = Completer<ui.Image>();
    ui.decodeImageFromPixels(rgba, w, h, ui.PixelFormat.rgba8888, c.complete);
    return c.future;
  }

  /// Finestra di stampa del sistema per i byte PDF dati. true se la stampa è partita.
  static Future<bool> stampa(Uint8List dati, {String nome = 'Documento', int pagine = 1}) async {
    try {
      return await _c.invokeMethod<bool>('stampa', {'dati': dati, 'nome': nome, 'pagine': pagine}) ?? false;
    } on PlatformException catch (e) {
      throw ErrorePdfNativo(e.code, e.message ?? e.code);
    }
  }

  /// Immagine (o PDF, sul Mac) negli appunti del sistema: (tipo, byte) oppure null.
  static Future<(String, Uint8List)?> appunti() async {
    try {
      final r = await _c.invokeMapMethod<String, dynamic>('appunti');
      if (r == null || r.isEmpty) return null;
      final k = r.keys.first;
      return (k, r[k] as Uint8List);
    } catch (_) {
      return null;
    }
  }

  /// Scansione con la fotocamera (iPhone e iPad): pagine JPEG già raddrizzate e ritagliate.
  static Future<List<Uint8List>> scansione() async {
    try {
      final r = await _c.invokeListMethod<Uint8List>('scansione');
      return r ?? const [];
    } on PlatformException catch (e) {
      throw ErrorePdfNativo(e.code, e.message ?? e.code);
    } on MissingPluginException {
      return const [];
    }
  }

  /// Pagina web salvata in PDF dal motore del browser del sistema (WebKit, WebView, Edge): (byte, titolo).
  /// Su iPhone, iPad e Mac è una pagina continua; su Windows e Android è già divisa in fogli.
  static Future<(Uint8List, String)> paginaWeb(String url, {int larghezza = 820}) async {
    try {
      final r = await _c.invokeMapMethod<String, dynamic>('paginaWeb', {'url': url, 'larghezza': larghezza});
      return (r!['pdf'] as Uint8List, (r['titolo'] as String?) ?? '');
    } on PlatformException catch (e) {
      throw ErrorePdfNativo(e.code, e.message ?? e.code);
    } on MissingPluginException {
      throw ErrorePdfNativo('web', 'Non disponibile su questo sistema');
    }
  }

  /// Riconoscimento del testo di un'immagine (PNG o JPEG) con il sistema, sul dispositivo:
  /// parole con il riquadro in frazioni dell'immagine (origine in alto a sinistra).
  static Future<List<(String, double, double, double, double)>> riconosciTesto(Uint8List immagine, {List<String> lingue = const ['it-IT', 'en-US']}) async {
    try {
      final r = await _c.invokeListMethod<dynamic>('ocr', {'immagine': immagine, 'lingue': lingue});
      double n(Object? v) => (v as num).toDouble();
      return [
        for (final p in r ?? const [])
          if (p is List && p.length >= 5) (p[0] as String, n(p[1]), n(p[2]), n(p[3]), n(p[4])),
      ];
    } on PlatformException catch (e) {
      throw ErrorePdfNativo(e.code, e.message ?? e.code);
    } on MissingPluginException {
      throw ErrorePdfNativo('ocr', 'Riconoscimento del testo non disponibile su questo sistema');
    }
  }

  Future<void> chiudi() async {
    if (_chiuso) return;
    _chiuso = true;
    try {
      await _c.invokeMethod('chiudi', {'id': id});
    } catch (_) {}
  }
}
