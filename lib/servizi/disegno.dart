import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'sessione.dart';

/// Lato delle tessere in pixel: ogni pagina si disegna a pezzi, solo dove si vede.
const latoTessera = 512;

/// Chiave di un'immagine disegnata: pagina, scala (pixel per punto, arrotondata) e tessera.
@immutable
class ChiaveTessera {
  final int versione, pagina, livello, tx, ty;
  const ChiaveTessera(this.versione, this.pagina, this.livello, this.tx, this.ty);
  @override
  bool operator ==(Object o) =>
      o is ChiaveTessera && o.versione == versione && o.pagina == pagina && o.livello == livello && o.tx == tx && o.ty == ty;
  @override
  int get hashCode => Object.hash(versione, pagina, livello, tx, ty);
}

/// Scale disponibili: potenze di 2^(1/2), così le tessere si riusano tra ingrandimenti vicini.
double scalaLivello(int livello) => math.pow(2, livello / 2).toDouble();
int livelloPerScala(double pixelPerPunto) => (math.log(pixelPerPunto) / math.log(2) * 2).ceil().clamp(-8, 12);

class _Richiesta {
  final ChiaveTessera chiave;
  final bool Function() utile;
  final int priorita;
  final Completer<void> fatto = Completer<void>();
  _Richiesta(this.chiave, this.utile, this.priorita);
}

/// Disegno e memoria delle pagine e delle miniature di un documento.
class Disegnatore extends ChangeNotifier {
  final DocumentoAperto doc;
  Disegnatore(this.doc);

  final LinkedHashMap<ChiaveTessera, ui.Image> _immagini = LinkedHashMap();
  int _pixel = 0;

  /// Limite di memoria per le immagini (pixel): circa 250 MB.
  static const _limitePixel = 64 * 1024 * 1024;
  final List<_Richiesta> _coda = [];
  final Set<ChiaveTessera> _inCorso = {};
  int _attive = 0;
  bool _chiuso = false;

  ui.Image? immagine(ChiaveTessera k) {
    final i = _immagini.remove(k);
    if (i != null) _immagini[k] = i; // usata di recente
    return i;
  }

  /// Chiede una tessera; [utile] dice se serve ancora quando arriva il suo turno.
  void chiedi(ChiaveTessera k, {required bool Function() utile, int priorita = 0}) {
    if (_chiuso || _immagini.containsKey(k) || _inCorso.contains(k)) return;
    if (_coda.any((r) => r.chiave == k)) return;
    _coda.add(_Richiesta(k, utile, priorita));
    _avanza();
  }

  /// Miniatura (pagina intera) larga circa [larghezza] pixel.
  ChiaveTessera chiaveMiniatura(int pagina, double larghezzaPixel) {
    final m = doc.misure[pagina];
    final livello = livelloPerScala(larghezzaPixel / math.max(1, m.width));
    return ChiaveTessera(doc.versione, pagina, livello, -1, -1);
  }

  void _avanza() {
    while (_attive < 3 && _coda.isNotEmpty && !_chiuso) {
      _coda.sort((a, b) => b.priorita.compareTo(a.priorita));
      final r = _coda.removeAt(0);
      if (!r.utile() || r.chiave.versione != doc.versione) continue;
      _attive++;
      _inCorso.add(r.chiave);
      _esegui(r.chiave).whenComplete(() {
        _attive--;
        _inCorso.remove(r.chiave);
        _avanza();
      });
    }
  }

  Future<void> _esegui(ChiaveTessera k) async {
    final m = doc.misure[k.pagina];
    final s = scalaLivello(k.livello);
    final pw = (m.width * s).ceil(), ph = (m.height * s).ceil();
    int w, h;
    List<double> area;
    if (k.tx < 0) {
      w = math.max(1, pw);
      h = math.max(1, ph);
      area = const [0, 0, 1, 1];
    } else {
      final x0 = k.tx * latoTessera, y0 = k.ty * latoTessera;
      w = math.min(latoTessera, pw - x0);
      h = math.min(latoTessera, ph - y0);
      if (w <= 0 || h <= 0) return;
      area = [x0 / (m.width * s), y0 / (m.height * s), w / (m.width * s), h / (m.height * s)];
    }
    try {
      final nativo = doc.nativo;
      final img = await nativo.disegna(k.pagina, w, h, area: area);
      if (_chiuso || k.versione != doc.versione) {
        img.dispose();
        return;
      }
      _immagini[k] = img;
      _pixel += img.width * img.height;
      _libera();
      notifyListeners();
    } catch (_) {}
  }

  void _libera() {
    while (_pixel > _limitePixel && _immagini.length > 8) {
      final k = _immagini.keys.first;
      final i = _immagini.remove(k)!;
      _pixel -= i.width * i.height;
      i.dispose();
    }
  }

  /// Dopo una modifica: le immagini vecchie si tengono finché non arrivano le nuove (niente lampeggi).
  ui.Image? immagineVecchia(int pagina, int livello, int tx, int ty) {
    for (var v = doc.versione - 1; v >= doc.versione - 3 && v >= 0; v--) {
      final i = _immagini[ChiaveTessera(v, pagina, livello, tx, ty)];
      if (i != null) return i;
    }
    return null;
  }

  @override
  void dispose() {
    _chiuso = true;
    for (final i in _immagini.values) {
      i.dispose();
    }
    _immagini.clear();
    super.dispose();
  }
}
