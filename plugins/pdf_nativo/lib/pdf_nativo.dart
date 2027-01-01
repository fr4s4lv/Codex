import 'dart:async';
import 'dart:typed_data';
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

  Future<void> chiudi() async {
    if (_chiuso) return;
    _chiuso = true;
    try {
      await _c.invokeMethod('chiudi', {'id': id});
    } catch (_) {}
  }
}
