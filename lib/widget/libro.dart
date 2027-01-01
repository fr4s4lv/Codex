import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../servizi/sessione.dart';
import '../tema.dart';
import 'vista_pagine.dart';

/// Lettura come un libro: due pagine affiancate (una sola con lo schermo in verticale),
/// che si sfogliano trascinando con il dito o il mouse, toccando i bordi o con le frecce.
class VistaLibro extends StatefulWidget {
  const VistaLibro({super.key, required this.doc, required this.controllo});
  final DocumentoAperto doc;
  final ControlloVista controllo;

  @override
  State<VistaLibro> createState() => _VistaLibroState();
}

class _VistaLibroState extends State<VistaLibro> with SingleTickerProviderStateMixin {
  late final AnimationController _giro = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));
  final _fuoco = FocusNode();
  final LinkedHashMap<int, ui.Image> _immagini = LinkedHashMap();
  final Set<int> _inCorso = {};
  int _versione = -1;
  double _altezzaPx = 0;

  /// Prima pagina visibile (a sinistra nelle pagine affiancate; -1 = solo la copertina a destra).
  int _inizio = 0;
  int _direzione = 0; // 1 avanti, -1 indietro, 0 fermo
  bool _trascinando = false;
  Size _area = Size.zero;

  DocumentoAperto get doc => widget.doc;
  ControlloVista get c => widget.controllo;
  int get _n => doc.misure.length;

  @override
  void initState() {
    super.initState();
    c.collegaNavigazione(_vaiA);
    _giro.addListener(() => setState(() {}));
    doc.addListener(_cambiato);
  }

  @override
  void dispose() {
    doc.removeListener(_cambiato);
    _giro.dispose();
    _fuoco.dispose();
    for (final i in _immagini.values) {
      i.dispose();
    }
    super.dispose();
  }

  void _cambiato() {
    if (mounted) setState(() {});
  }

  bool _affiancate(Size s) => s.width > s.height * 1.05 && _n > 1;

  /// Pagine affiancate: la copertina da sola a destra, poi coppie (1,2), (3,4)…
  int _inizioDi(int pagina, bool affiancate) {
    if (!affiancate) return pagina.clamp(0, _n - 1);
    if (pagina <= 0) return -1;
    return pagina.isOdd ? pagina : pagina - 1;
  }

  int _passo(bool affiancate) => affiancate ? 2 : 1;

  bool _puoAvanti(bool aff) => _inizio + _passo(aff) <= _n - 1;
  bool _puoIndietro(bool aff) => aff ? _inizio > -1 : _inizio > 0;

  void _vaiA(int pagina, {Offset? punto, bool animato = false}) {
    final aff = _affiancate(_area);
    setState(() {
      _inizio = _inizioDi(pagina.clamp(0, _n - 1), aff);
      _giro.value = 0;
      _direzione = 0;
    });
    _segnala(aff);
  }

  void _segnala(bool aff) {
    final p = aff ? (_inizio < 0 ? 0 : _inizio) : _inizio;
    if (c.paginaCorrente != p) {
      c.paginaCorrente = p;
      c.aggiorna();
    }
  }

  // -- immagini delle pagine

  ui.Image? _immagine(int i) {
    if (i < 0 || i >= _n) return null;
    if (_versione != doc.versione) {
      _versione = doc.versione;
      for (final im in _immagini.values) {
        im.dispose();
      }
      _immagini.clear();
    }
    final im = _immagini.remove(i);
    if (im != null) {
      _immagini[i] = im;
      return im;
    }
    _carica(i);
    return null;
  }

  Future<void> _carica(int i) async {
    if (_inCorso.contains(i) || _altezzaPx <= 0) return;
    _inCorso.add(i);
    final versione = doc.versione;
    try {
      final m = doc.misure[i];
      final h = _altezzaPx.round().clamp(200, 3200);
      final w = (h * m.width / m.height).round().clamp(100, 3200);
      final im = await doc.nativo.disegna(i, w, h);
      if (!mounted || versione != doc.versione) {
        im.dispose();
        return;
      }
      _immagini[i] = im;
      while (_immagini.length > 10) {
        final k = _immagini.keys.first;
        _immagini.remove(k)?.dispose();
      }
      setState(() {});
    } catch (_) {
    } finally {
      _inCorso.remove(i);
    }
  }

  // -- sfogliare

  void _inizia(int dir, bool aff) {
    if (dir > 0 && !_puoAvanti(aff)) return;
    if (dir < 0 && !_puoIndietro(aff)) return;
    _direzione = dir;
    _giro.value = 0;
  }

  Future<void> _completa(bool aff, {double velocita = 0}) async {
    if (_direzione == 0) return;
    final avanti = _giro.value > 0.35 || velocita > 600;
    if (avanti) {
      await _giro.animateTo(1, curve: Curves.easeOutCubic);
      setState(() {
        _inizio += _direzione * _passo(aff);
        if (aff && _inizio < -1) _inizio = -1;
        _direzione = 0;
        _giro.value = 0;
      });
      _segnala(aff);
      HapticFeedback.selectionClick();
    } else {
      await _giro.animateTo(0, curve: Curves.easeOut);
      setState(() => _direzione = 0);
    }
  }

  Future<void> _sfoglia(int dir) async {
    final aff = _affiancate(_area);
    if (_direzione != 0) return;
    _inizia(dir, aff);
    if (_direzione == 0) return;
    _giro.value = 0.02;
    await _completa(aff, velocita: 1000);
  }

  KeyEventResult _tasto(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.pageDown || k == LogicalKeyboardKey.space) {
      _sfoglia(1);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.pageUp) {
      _sfoglia(-1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // -- disegno

  Widget _pagina(int i, Size misura, {bool ombraSinistra = false, bool ombraDestra = false}) {
    final scuro = c.notte;
    final im = _immagine(i);
    Widget contenuto;
    if (i < 0 || i >= _n) {
      contenuto = const SizedBox.shrink();
    } else if (im == null) {
      contenuto = ColoredBox(color: scuro ? Colori.notteCarta : Colors.white);
    } else {
      contenuto = RawImage(image: im, fit: BoxFit.fill);
      if (scuro) {
        contenuto = ColorFiltered(colorFilter: const ColorFilter.matrix([-0.9, 0, 0, 0, 235, 0, -0.9, 0, 0, 235, 0, 0, -0.9, 0, 235, 0, 0, 0, 1, 0]), child: contenuto);
      }
    }
    return SizedBox.fromSize(
      size: misura,
      child: Stack(fit: StackFit.expand, children: [
        ColoredBox(color: i < 0 || i >= _n ? Colors.transparent : (scuro ? Colori.notteCarta : Colors.white)),
        contenuto,
        // piega della rilegatura: leggera ombra verso il centro del libro
        if (ombraSinistra || ombraDestra)
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: ombraDestra ? Alignment.centerRight : Alignment.centerLeft,
                  end: ombraDestra ? Alignment.centerLeft : Alignment.centerRight,
                  colors: const [Color(0x33000000), Color(0x00000000)],
                  stops: const [0, 0.08],
                ),
              ),
            ),
          ),
      ]),
    );
  }

  /// Foglio che gira attorno al bordo [asse]: davanti [fronte], dietro [retro] (già riflesso).
  Widget _foglio(Widget fronte, Widget retro, double t, {required bool asseSinistro}) {
    final angolo = (asseSinistro ? -1 : 1) * math.pi * t;
    final mostraRetro = t > 0.5;
    final ombra = math.sin(math.pi * t) * 0.35;
    final faccia = mostraRetro ? Transform.flip(flipX: true, child: retro) : fronte;
    return Transform(
      alignment: asseSinistro ? Alignment.centerLeft : Alignment.centerRight,
      transform: Matrix4.identity()
        ..setEntry(3, 2, 0.0011)
        ..rotateY(angolo),
      child: Stack(children: [
        faccia,
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [Colors.black.withValues(alpha: ombra * (mostraRetro ? 0.6 : 1)), Colors.black.withValues(alpha: ombra * 0.2)],
                ),
              ),
            ),
          ),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, v) {
      final area = v.biggest;
      final primaVolta = _area == Size.zero;
      final aff = _affiancate(area);
      if (primaVolta || _affiancate(_area) != aff) {
        _inizio = _inizioDi(c.paginaCorrente, aff);
      }
      _area = area;
      // misura della pagina: la più grande che sta nell'area (con le pagine affiancate, due)
      final riferimento = doc.misure[(_inizio < 0 ? 0 : _inizio).clamp(0, _n - 1)];
      final margine = 24.0;
      final disponibileL = (area.width - 2 * margine) / (aff ? 2 : 1);
      final disponibileA = area.height - 2 * margine;
      final scala = math.min(disponibileL / riferimento.width, disponibileA / riferimento.height);
      final pagina = Size(riferimento.width * scala, riferimento.height * scala);
      _altezzaPx = pagina.height * MediaQuery.devicePixelRatioOf(context);
      final t = _giro.value;
      final larghezzaLibro = pagina.width * (aff ? 2 : 1);
      final sinistraLibro = (area.width - larghezzaLibro) / 2;
      final alto = (area.height - pagina.height) / 2;

      final livelli = <Widget>[];
      if (aff) {
        final sx = _inizio, dx = _inizio + 1; // pagine ora visibili
        if (_direzione > 0) {
          // sotto: a sinistra la pagina attuale, a destra quella dopo il foglio che gira
          livelli.add(Positioned(left: sinistraLibro, top: alto, child: _pagina(sx, pagina, ombraDestra: true)));
          livelli.add(Positioned(left: sinistraLibro + pagina.width, top: alto, child: _pagina(dx + 2, pagina, ombraSinistra: true)));
          livelli.add(Positioned(
            left: sinistraLibro + pagina.width,
            top: alto,
            child: _foglio(_pagina(dx, pagina, ombraSinistra: true), _pagina(dx + 1, pagina, ombraDestra: true), t, asseSinistro: true),
          ));
        } else if (_direzione < 0) {
          livelli.add(Positioned(left: sinistraLibro, top: alto, child: _pagina(sx - 2, pagina, ombraDestra: true)));
          livelli.add(Positioned(left: sinistraLibro + pagina.width, top: alto, child: _pagina(dx, pagina, ombraSinistra: true)));
          livelli.add(Positioned(
            left: sinistraLibro,
            top: alto,
            child: _foglio(_pagina(sx, pagina, ombraDestra: true), _pagina(sx - 1, pagina, ombraSinistra: true), t, asseSinistro: false),
          ));
        } else {
          livelli.add(Positioned(left: sinistraLibro, top: alto, child: _pagina(sx, pagina, ombraDestra: true)));
          livelli.add(Positioned(left: sinistraLibro + pagina.width, top: alto, child: _pagina(dx, pagina, ombraSinistra: true)));
        }
        // si preparano le pagine vicine
        for (final k in [sx - 2, sx - 1, dx + 1, dx + 2]) {
          _immagine(k);
        }
      } else {
        final i = _inizio;
        final retro = ColoredBox(color: c.notte ? Colori.notteChiara : const Color(0xFFF4F1EA), child: SizedBox.fromSize(size: pagina));
        if (_direzione > 0) {
          livelli.add(Positioned(left: sinistraLibro, top: alto, child: _pagina(i + 1, pagina)));
          livelli.add(Positioned(left: sinistraLibro, top: alto, child: _foglio(_pagina(i, pagina), retro, t, asseSinistro: true)));
        } else if (_direzione < 0) {
          livelli.add(Positioned(left: sinistraLibro, top: alto, child: _pagina(i, pagina)));
          livelli.add(Positioned(left: sinistraLibro, top: alto, child: _foglio(_pagina(i - 1, pagina), retro, 1 - t, asseSinistro: true)));
        } else {
          livelli.add(Positioned(left: sinistraLibro, top: alto, child: _pagina(i, pagina)));
        }
        _immagine(i + 1);
        _immagine(i - 1);
      }

      // ombra del libro sul tavolo
      final ombraLibro = Positioned(
        left: sinistraLibro + (aff && _inizio < 0 && _direzione == 0 ? pagina.width : 0),
        top: alto,
        width: aff && (_inizio < 0 || _inizio + 1 >= _n) && _direzione == 0 ? pagina.width : larghezzaLibro,
        height: pagina.height,
        child: const DecoratedBox(decoration: BoxDecoration(boxShadow: [BoxShadow(color: Color(0x55000000), blurRadius: 18, offset: Offset(0, 6))])),
      );

      final larghezzaFoglio = pagina.width;
      return Focus(
        focusNode: _fuoco,
        autofocus: true,
        onKeyEvent: _tasto,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (d) {
            _trascinando = true;
            _direzione = 0;
          },
          onHorizontalDragUpdate: (d) {
            if (!_trascinando) return;
            if (_direzione == 0) {
              if (d.delta.dx < 0) _inizia(1, aff);
              if (d.delta.dx > 0) _inizia(-1, aff);
              if (_direzione == 0) return;
            }
            final v = _giro.value + (-_direzione * d.delta.dx) / (aff ? larghezzaFoglio : larghezzaFoglio * 0.9);
            _giro.value = v.clamp(0.0, 1.0);
          },
          onHorizontalDragEnd: (d) {
            _trascinando = false;
            _completa(aff, velocita: -_direzione * (d.primaryVelocity ?? 0));
          },
          onTapUp: (d) {
            _fuoco.requestFocus();
            final x = d.localPosition.dx;
            if (x > area.width * 0.7) _sfoglia(1);
            if (x < area.width * 0.3) _sfoglia(-1);
          },
          child: ColoredBox(
            color: c.notte ? Colori.tavoloScuro : Colori.tavoloChiaro,
            child: Stack(children: [
              ombraLibro,
              ...livelli,
              Positioned(
                bottom: 8,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(10)),
                      child: Text(
                        aff ? (_inizio < 0 ? '1 di $_n' : '${_inizio + 1}${_inizio + 2 <= _n ? '–${_inizio + 2}' : ''} di $_n') : '${_inizio + 1} di $_n',
                        style: const TextStyle(color: Colors.white, fontSize: 12),
                      ),
                    ),
                  ),
                ),
              ),
            ]),
          ),
        ),
      );
    });
  }
}
