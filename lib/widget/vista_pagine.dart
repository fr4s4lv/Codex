import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../motore.dart';
import '../servizi/disegno.dart';
import '../servizi/sessione.dart';
import '../tema.dart';

/// Punti tipografici → pixel logici al 100% (un punto è 1/72 di pollice, un pixel logico 1/96).
const double puntiInPixel = 96 / 72;
const double _margine = 16;
const double _spazio = 14;

enum Adattamento { larghezza, pagina, libero }

enum Strumento { selezione, mano }

/// Strumento che lavora sulle pagine (commenti, forme, firme…): riceve i gesti in coordinate PDF.
abstract class GestoreInterazione extends ChangeNotifier {
  MouseCursor get cursore => SystemMouseCursors.precise;

  /// true se il trascinamento con un dito deve disegnare invece di scorrere.
  bool get catturaTrascinamento => true;
  void inizio(int pagina, double x, double y) {}
  void movimento(int pagina, double x, double y) {}
  void fine() {}
  void annullaGesto() {}
  void tocco(int pagina, double x, double y) {}
  void doppioTocco(int pagina, double x, double y) {}

  /// Passaggio del mouse (per mostrare dove si agirà).
  void sopra(int pagina, double x, double y) {}

  /// Anteprima sopra la pagina: [m] porta dallo spazio PDF ai pixel logici della pagina.
  void disegna(Canvas canvas, int pagina, Matrice m) {}
  KeyEventResult tasto(KeyEvent e) => KeyEventResult.ignored;

  void aggiorna() => notifyListeners();
}

class Selezione {
  final int pagina, inizio, fine;
  const Selezione(this.pagina, this.inizio, this.fine);
  bool get vuota => fine <= inizio;
}

/// Stato condiviso tra la vista e le barre: ingrandimento, pagina corrente, ricerca, selezione.
class ControlloVista extends ChangeNotifier {
  double zoom = 1;
  Adattamento adattamento = Adattamento.larghezza;
  int paginaCorrente = 0;
  String disposizione = 'continua';
  Strumento strumento = Strumento.selezione;
  bool notte = false;

  /// Rotazione della sola vista (non cambia il file), in gradi.
  int rotazioneVista = 0;

  GestoreInterazione? gestore;

  /// Si disegna solo con la penna (Apple Pencil): il dito scorre e ingrandisce anche con uno strumento attivo.
  bool soloPenna = false;

  /// Chiamato la prima volta che si usa una penna sulla pagina.
  void Function()? suPenna;

  List<Corrispondenza> risultati = const [];
  int risultatoCorrente = -1;
  Selezione? selezione;

  void Function(int pagina, {Offset? punto, bool animato})? _vai;
  void Function(double zoom, {Offset? fuoco})? _zoom;

  void vaiA(int pagina, {Offset? punto, bool animato = false}) => _vai?.call(pagina, punto: punto, animato: animato);

  /// Per le viste diverse da [VistaPagine] (modalità libro): ricevono loro le richieste di andare a una pagina.
  void collegaNavigazione(void Function(int pagina, {Offset? punto, bool animato}) f) => _vai = f;

  bool get orizzontale => disposizione == 'orizzontale';

  void impostaZoom(double z, {Offset? fuoco}) {
    adattamento = Adattamento.libero;
    _zoom?.call(z.clamp(0.1, 64.0), fuoco: fuoco);
  }

  void adatta(Adattamento a) {
    adattamento = a;
    notifyListeners();
  }

  void zoomPiu() => impostaZoom(_passo(zoom, 1));
  void zoomMeno() => impostaZoom(_passo(zoom, -1));

  static const _passi = [0.1, 0.25, 0.33, 0.5, 0.67, 0.75, 0.8, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0, 4.0, 6.0, 8.0, 12.0, 16.0, 24.0, 32.0, 64.0];
  static double _passo(double z, int dir) {
    if (dir > 0) return _passi.firstWhere((p) => p > z + 0.001, orElse: () => _passi.last);
    return _passi.lastWhere((p) => p < z - 0.001, orElse: () => _passi.first);
  }

  void aggiorna() => notifyListeners();
}

class _Riga {
  final List<int> pagine;
  final double y, altezza, larghezza;
  _Riga(this.pagine, this.y, this.altezza, this.larghezza);
}

class VistaPagine extends StatefulWidget {
  const VistaPagine({super.key, required this.doc, required this.disegnatore, required this.controllo, this.mostraCollegamenti = true, this.suCollegamento, this.sovrapposizione});
  final DocumentoAperto doc;
  final Disegnatore disegnatore;
  final ControlloVista controllo;
  final bool mostraCollegamenti;
  final void Function(String uri)? suCollegamento;

  /// Widget da mettere sopra una pagina (es. campi dei moduli in modifica), posizionati con la matrice data.
  final Widget? Function(int pagina, Matrice vista, Size misura)? sovrapposizione;

  @override
  State<VistaPagine> createState() => _VistaPagineState();
}

class _VistaPagineState extends State<VistaPagine> {
  final _v = ScrollController();
  final _o = ScrollController();
  final _fuoco = FocusNode(debugLabel: 'pagine');
  Size _vista = Size.zero;
  List<_Riga> _righe = [];
  double _larghezzaContenuto = 0, _altezzaContenuto = 0;
  double _scala = puntiInPixel; // pixel logici per punto

  // pizzico con due dita
  final Map<int, Offset> _puntatori = {};
  double? _distanzaIniziale;
  double _fattore = 1;
  Offset _fuocoPizzico = Offset.zero;
  Offset _ultimoFuoco = Offset.zero;

  ControlloVista get c => widget.controllo;
  DocumentoAperto get doc => widget.doc;

  @override
  void initState() {
    super.initState();
    c._vai = _vaiA;
    c._zoom = _applicaZoom;
    c.addListener(_cambiato);
    doc.addListener(_cambiato);
    _v.addListener(_scorrimento);
    _o.addListener(_scorrimento);
    widget.disegnatore.addListener(_ridisegna);
  }

  @override
  void dispose() {
    c.removeListener(_cambiato);
    doc.removeListener(_cambiato);
    widget.disegnatore.removeListener(_ridisegna);
    _v.dispose();
    _o.dispose();
    _fuoco.dispose();
    super.dispose();
  }

  void _cambiato() {
    if (mounted) setState(() {});
  }

  void _ridisegna() {
    if (mounted) setState(() {});
  }

  // ---------------------------------------------------------------------------
  // Impaginazione

  Size _misura(int i) {
    final m = doc.misure[i];
    return c.rotazioneVista % 180 == 0 ? m : Size(m.height, m.width);
  }

  List<List<int>> _gruppi() {
    final n = doc.misure.length;
    switch (c.disposizione) {
      case 'doppia':
        return [for (var i = 0; i < n; i += 2) [i, if (i + 1 < n) i + 1]];
      case 'doppiaCopertina':
        return [if (n > 0) [0], for (var i = 1; i < n; i += 2) [i, if (i + 1 < n) i + 1]];
      case 'singola':
        return [if (n > 0) [c.paginaCorrente.clamp(0, n - 1)]];
      case 'orizzontale':
        // tutte le pagine una accanto all'altra, da scorrere in orizzontale
        return [if (n > 0) [for (var i = 0; i < n; i++) i]];
      default:
        return [for (var i = 0; i < n; i++) [i]];
    }
  }

  void _impagina() {
    final gruppi = _gruppi();
    // adattamento: calcolato sulle misure in punti
    var maxL = 1.0, maxA = 1.0;
    for (final g in gruppi) {
      var l = 0.0, a = 0.0;
      for (final i in g) {
        final m = _misura(i);
        l += m.width;
        a = math.max(a, m.height);
      }
      l += (g.length - 1) * _spazio / puntiInPixel;
      maxL = math.max(maxL, l);
      maxA = math.max(maxA, a);
    }
    final disponibileL = math.max(50.0, _vista.width - 2 * _margine);
    final disponibileA = math.max(50.0, _vista.height - 2 * _margine);
    if (c.orizzontale && c.adattamento != Adattamento.libero) {
      // in orizzontale le pagine si adattano all'altezza (o intere, se più larghe dello schermo)
      var maxLPagina = 1.0;
      for (var i = 0; i < doc.misure.length; i++) {
        maxLPagina = math.max(maxLPagina, _misura(i).width);
      }
      c.zoom = c.adattamento == Adattamento.pagina
          ? math.min(disponibileL / (maxLPagina * puntiInPixel), disponibileA / (maxA * puntiInPixel))
          : disponibileA / (maxA * puntiInPixel);
    } else if (c.adattamento == Adattamento.larghezza) {
      c.zoom = disponibileL / (maxL * puntiInPixel);
    } else if (c.adattamento == Adattamento.pagina) {
      var l = 1.0, a = 1.0;
      final g = gruppi.isEmpty ? <int>[] : gruppi[_gruppoDi(gruppi, c.paginaCorrente)];
      for (final i in g) {
        final m = _misura(i);
        l += m.width;
        a = math.max(a, m.height);
      }
      c.zoom = math.min(disponibileL / (l * puntiInPixel), disponibileA / (a * puntiInPixel));
    }
    _scala = c.zoom * puntiInPixel;
    final righe = <_Riga>[];
    var y = _margine;
    var maxW = 0.0;
    for (final g in gruppi) {
      var l = 0.0, a = 0.0;
      for (final i in g) {
        final m = _misura(i);
        l += m.width * _scala;
        a = math.max(a, m.height * _scala);
      }
      l += (g.length - 1) * _spazio;
      righe.add(_Riga(g, y, a, l));
      y += a + _spazio;
      maxW = math.max(maxW, l);
    }
    _righe = righe;
    _altezzaContenuto = y - _spazio + _margine;
    _larghezzaContenuto = maxW + 2 * _margine;
    _xOrizzontale = null;
    if (c.orizzontale && righe.isNotEmpty) {
      final xs = <double>[];
      var x = 0.0;
      for (final i in righe.first.pagine) {
        xs.add(x);
        x += _misura(i).width * _scala + _spazio;
      }
      _xOrizzontale = xs;
    }
  }

  /// In orizzontale: posizione di ogni pagina nella riga (calcolata una volta per impaginazione).
  List<double>? _xOrizzontale;

  int _gruppoDi(List<List<int>> gruppi, int pagina) {
    for (var i = 0; i < gruppi.length; i++) {
      if (gruppi[i].contains(pagina)) return i;
    }
    return 0;
  }

  int _rigaDi(int pagina) {
    for (var i = 0; i < _righe.length; i++) {
      if (_righe[i].pagine.contains(pagina)) return i;
    }
    return 0;
  }

  /// Posizione (nel contenuto) dell'angolo in alto a sinistra della pagina.
  Offset _origine(int pagina) {
    final xo = _xOrizzontale;
    if (xo != null && pagina < xo.length) {
      final r = _righe.first;
      final larghezza = math.max(_larghezzaContenuto, _vista.width);
      final m = _misura(pagina);
      return Offset((larghezza - r.larghezza) / 2 + xo[pagina], r.y + (r.altezza - m.height * _scala) / 2);
    }
    final r = _righe[_rigaDi(pagina)];
    final larghezza = math.max(_larghezzaContenuto, _vista.width);
    var x = (larghezza - r.larghezza) / 2;
    for (final i in r.pagine) {
      final m = _misura(i);
      if (i == pagina) return Offset(x, r.y + (r.altezza - m.height * _scala) / 2);
      x += m.width * _scala + _spazio;
    }
    return Offset(x, r.y);
  }

  // ---------------------------------------------------------------------------
  // Coordinate: punto della pagina (spazio PDF) ⇄ pixel logici

  Matrice _matriceVista(int pagina) {
    var m = doc.pagine[pagina].matriceVista;
    final w = doc.misure[pagina].width, h = doc.misure[pagina].height;
    switch (c.rotazioneVista % 360) {
      case 90:
        m = m.per(Matrice(0, 1, -1, 0, h, 0));
      case 180:
        m = m.per(Matrice(-1, 0, 0, -1, w, h));
      case 270:
        m = m.per(Matrice(0, -1, 1, 0, 0, w));
    }
    return m.per(Matrice.scala(_scala, _scala));
  }

  /// Pagina e punto PDF sotto un punto della vista.
  (int, double, double)? _puntoPdf(Offset vista) {
    final contenuto = Offset(vista.dx + (_o.hasClients ? _o.offset : 0), vista.dy + (_v.hasClients ? _v.offset : 0));
    for (final r in _righe) {
      if (contenuto.dy < r.y - _spazio / 2 || contenuto.dy > r.y + r.altezza + _spazio / 2) continue;
      for (final i in r.pagine) {
        final o = _origine(i);
        final m = _misura(i);
        if (contenuto.dx >= o.dx - _spazio / 2 && contenuto.dx <= o.dx + m.width * _scala + _spazio / 2) {
          final inv = _matriceVista(i).inversa();
          if (inv == null) return null;
          final (x, y) = inv.applica(contenuto.dx - o.dx, contenuto.dy - o.dy);
          return (i, x, y);
        }
      }
    }
    return null;
  }

  (double, double)? _puntoSuPagina(int pg, Offset vista) {
    final contenuto = Offset(vista.dx + (_o.hasClients ? _o.offset : 0), vista.dy + (_v.hasClients ? _v.offset : 0));
    final o = _origine(pg);
    final inv = _matriceVista(pg).inversa();
    if (inv == null) return null;
    return inv.applica(contenuto.dx - o.dx, contenuto.dy - o.dy);
  }

  int? _paginaGesto;

  void _gestoInizio(Offset v) {
    final g = c.gestore;
    final p = _puntoPdf(v);
    if (g == null || p == null) return;
    _paginaGesto = p.$1;
    g.inizio(p.$1, p.$2, p.$3);
  }

  void _gestoMovimento(Offset v) {
    final g = c.gestore, pg = _paginaGesto;
    if (g == null || pg == null) return;
    final p = _puntoSuPagina(pg, v);
    if (p != null) g.movimento(pg, p.$1, p.$2);
  }

  void _gestoFine() {
    final g = c.gestore;
    if (g == null || _paginaGesto == null) return;
    _paginaGesto = null;
    g.fine();
  }

  // ---------------------------------------------------------------------------
  // Navigazione e ingrandimento

  void _scorrimento() {
    if (c.orizzontale) {
      if (_righe.isEmpty || !_o.hasClients || _xOrizzontale == null) return;
      final centro = _o.offset + _vista.width * 0.5;
      var p = c.paginaCorrente;
      for (final i in _righe.first.pagine) {
        final o = _origine(i);
        if (o.dx + _misura(i).width * _scala >= centro) {
          p = i;
          break;
        }
      }
      if (p != c.paginaCorrente) {
        c.paginaCorrente = p;
        c.aggiorna();
      }
      return;
    }
    if (_righe.isEmpty || !_v.hasClients || c.disposizione == 'singola') return;
    final centro = _v.offset + _vista.height * 0.35;
    var p = c.paginaCorrente;
    for (final r in _righe) {
      if (r.y + r.altezza >= centro) {
        p = r.pagine.first;
        break;
      }
    }
    if (p != c.paginaCorrente) {
      c.paginaCorrente = p;
      c.aggiorna();
    }
  }

  void _vaiA(int pagina, {Offset? punto, bool animato = false}) {
    if (_righe.isEmpty) return;
    pagina = pagina.clamp(0, doc.misure.length - 1);
    c.paginaCorrente = pagina;
    _impagina();
    var o = _origine(pagina);
    double y = o.dy - _margine;
    double? x;
    if (punto != null) {
      final (vx, vy) = _matriceVista(pagina).applica(punto.dx, punto.dy);
      y = o.dy + vy - 40;
      x = o.dx + vx - _vista.width / 3;
    }
    if (c.orizzontale) {
      x = o.dx - math.max(_margine, (_vista.width - _misura(pagina).width * _scala) / 2);
      if (punto != null) {
        final (vx, _) = _matriceVista(pagina).applica(punto.dx, punto.dy);
        x = o.dx + vx - _vista.width / 3;
      }
    }
    void salta() {
      if (c.orizzontale) {
        if (!_o.hasClients) return;
        final dest = x!.clamp(0.0, _o.position.maxScrollExtent);
        if (animato) {
          _o.animateTo(dest, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
        } else {
          _o.jumpTo(dest);
        }
        if (_v.hasClients && punto != null) _v.jumpTo(y.clamp(0.0, _v.position.maxScrollExtent));
        return;
      }
      if (!_v.hasClients) return;
      final maxV = _v.position.maxScrollExtent;
      final dest = y.clamp(0.0, maxV);
      if (animato) {
        _v.animateTo(dest, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
      } else {
        _v.jumpTo(dest);
      }
      if (x != null && _o.hasClients) _o.jumpTo(x.clamp(0.0, _o.position.maxScrollExtent));
    }

    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) => salta());
    c.aggiorna();
  }

  void _applicaZoom(double z, {Offset? fuoco}) {
    final f = fuoco ?? Offset(_vista.width / 2, _vista.height / 2);
    final sotto = _puntoPdf(f);
    c.zoom = z;
    setState(_impagina);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (sotto == null || !_v.hasClients) return;
      final (pg, x, y) = sotto;
      final o = _origine(pg);
      final (vx, vy) = _matriceVista(pg).applica(x, y);
      _v.jumpTo((o.dy + vy - f.dy).clamp(0.0, _v.position.maxScrollExtent));
      if (_o.hasClients) _o.jumpTo((o.dx + vx - f.dx).clamp(0.0, _o.position.maxScrollExtent));
    });
    c.aggiorna();
  }

  void _puntatoreGiu(PointerDownEvent e) {
    if (e.kind == PointerDeviceKind.stylus || e.kind == PointerDeviceKind.invertedStylus) c.suPenna?.call();
    if (e.kind != PointerDeviceKind.touch && e.kind != PointerDeviceKind.stylus) return;
    // con la sola penna, il dito non disegna: i puntatori del dito servono solo per scorrere e ingrandire
    if (c.soloPenna && c.gestore != null && e.kind == PointerDeviceKind.stylus) return;
    _puntatori[e.pointer] = e.localPosition;
    if (_puntatori.length == 2) {
      final p = _puntatori.values.toList();
      _distanzaIniziale = (p[0] - p[1]).distance;
      _fuocoPizzico = (p[0] + p[1]) / 2;
      _ultimoFuoco = _fuocoPizzico;
      _fattore = 1;
      if (_paginaGesto != null) {
        _paginaGesto = null;
        c.gestore?.annullaGesto();
      }
      setState(() {});
    }
  }

  void _puntatoreMosso(PointerMoveEvent e) {
    if (!_puntatori.containsKey(e.pointer)) return;
    _puntatori[e.pointer] = e.localPosition;
    if (_puntatori.length == 2 && _distanzaIniziale != null && _distanzaIniziale! > 0) {
      final p = _puntatori.values.toList();
      final fuoco = (p[0] + p[1]) / 2;
      final d = fuoco - _ultimoFuoco;
      _ultimoFuoco = fuoco;
      // con due dita si scorre anche (utile quando uno strumento usa il dito singolo per disegnare)
      if (_v.hasClients) _v.jumpTo((_v.offset - d.dy).clamp(0.0, _v.position.maxScrollExtent));
      if (_o.hasClients) _o.jumpTo((_o.offset - d.dx).clamp(0.0, _o.position.maxScrollExtent));
      setState(() {
        _fattore = ((p[0] - p[1]).distance / _distanzaIniziale!).clamp(0.2, 8.0);
      });
    }
  }

  void _puntatoreSu(PointerEvent e) {
    final eraPizzico = _puntatori.length == 2 && _distanzaIniziale != null;
    _puntatori.remove(e.pointer);
    if (eraPizzico) {
      final z = c.zoom * _fattore;
      _distanzaIniziale = null;
      _fattore = 1;
      c.adattamento = Adattamento.libero;
      _applicaZoom(z.clamp(0.1, 64.0), fuoco: _fuocoPizzico);
    }
  }

  double _fattorePannello = 1;
  void _segnale(PointerSignalEvent e) {
    if (e is PointerScrollEvent) {
      final ctrl = HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed;
      if (ctrl) {
        GestureBinding.instance.pointerSignalResolver.register(e, (ev) {
          final d = (ev as PointerScrollEvent).scrollDelta.dy;
          c.impostaZoom(c.zoom * math.pow(0.998, d).toDouble(), fuoco: ev.localPosition);
        });
      }
    } else if (e is PointerScaleEvent) {
      c.impostaZoom(c.zoom * e.scale, fuoco: e.localPosition);
    }
  }

  // pizzico sul trackpad (Mac, Windows Precision Touchpad)
  void _trackpadInizio(PointerPanZoomStartEvent e) {
    _fattorePannello = 1;
    _fuocoPizzico = e.localPosition;
  }

  void _trackpadMosso(PointerPanZoomUpdateEvent e) {
    if ((e.scale - 1).abs() > 0.01) {
      setState(() {
        _fattorePannello = e.scale;
        _fattore = e.scale;
        _distanzaIniziale = 1;
      });
    }
  }

  void _trackpadFine(PointerPanZoomEndEvent e) {
    if (_distanzaIniziale != null && (_fattorePannello - 1).abs() > 0.01) {
      final z = c.zoom * _fattorePannello;
      _distanzaIniziale = null;
      _fattore = 1;
      _applicaZoom(z.clamp(0.1, 64.0), fuoco: _fuocoPizzico);
    } else {
      _distanzaIniziale = null;
      _fattore = 1;
      setState(() {});
    }
  }

  KeyEventResult _tasto(FocusNode n, KeyEvent e) {
    if (c.gestore != null && c.gestore!.tasto(e) == KeyEventResult.handled) return KeyEventResult.handled;
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    final ctrl = HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed;
    double passo(double f) => _vista.height * f;
    void scorri(double d) {
      if (_v.hasClients) _v.jumpTo((_v.offset + d).clamp(0.0, _v.position.maxScrollExtent));
    }

    if (ctrl && (k == LogicalKeyboardKey.equal || k == LogicalKeyboardKey.add || k == LogicalKeyboardKey.numpadAdd)) {
      c.zoomPiu();
    } else if (ctrl && (k == LogicalKeyboardKey.minus || k == LogicalKeyboardKey.numpadSubtract)) {
      c.zoomMeno();
    } else if (ctrl && (k == LogicalKeyboardKey.digit0 || k == LogicalKeyboardKey.numpad0)) {
      c.adatta(Adattamento.pagina);
    } else if (ctrl && k == LogicalKeyboardKey.keyC) {
      _copia();
    } else if (k == LogicalKeyboardKey.arrowDown) {
      scorri(60);
    } else if (k == LogicalKeyboardKey.arrowUp) {
      scorri(-60);
    } else if (k == LogicalKeyboardKey.arrowRight && _o.hasClients && _o.position.maxScrollExtent > 0) {
      _o.jumpTo((_o.offset + 60).clamp(0.0, _o.position.maxScrollExtent));
    } else if (k == LogicalKeyboardKey.arrowLeft && _o.hasClients && _o.position.maxScrollExtent > 0) {
      _o.jumpTo((_o.offset - 60).clamp(0.0, _o.position.maxScrollExtent));
    } else if (k == LogicalKeyboardKey.arrowRight || (c.disposizione == 'singola' && k == LogicalKeyboardKey.pageDown)) {
      c.vaiA(c.paginaCorrente + (c.disposizione.startsWith('doppia') ? 2 : 1));
    } else if (k == LogicalKeyboardKey.arrowLeft || (c.disposizione == 'singola' && k == LogicalKeyboardKey.pageUp)) {
      c.vaiA(c.paginaCorrente - (c.disposizione.startsWith('doppia') ? 2 : 1));
    } else if (k == LogicalKeyboardKey.pageDown || k == LogicalKeyboardKey.space) {
      scorri(passo(HardwareKeyboard.instance.isShiftPressed ? -0.9 : 0.9));
    } else if (k == LogicalKeyboardKey.pageUp) {
      scorri(-passo(0.9));
    } else if (k == LogicalKeyboardKey.home) {
      c.vaiA(0);
    } else if (k == LogicalKeyboardKey.end) {
      c.vaiA(doc.misure.length - 1);
    } else if (k == LogicalKeyboardKey.escape && c.selezione != null) {
      c.selezione = null;
      c.aggiorna();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  // ---------------------------------------------------------------------------
  // Selezione del testo

  int? _ancora;
  int? _paginaSelezione;

  void _iniziaSelezione(Offset vista) {
    final p = _puntoPdf(vista);
    if (p == null) return;
    final t = doc.testo(p.$1);
    final i = t.carattereVicino(p.$2, p.$3);
    if (i < 0) return;
    _ancora = i;
    _paginaSelezione = p.$1;
    c.selezione = Selezione(p.$1, i, i);
    c.aggiorna();
  }

  void _estendiSelezione(Offset vista) {
    final a = _ancora, pg = _paginaSelezione;
    if (a == null || pg == null) return;
    final contenuto = Offset(vista.dx + (_o.hasClients ? _o.offset : 0), vista.dy + (_v.hasClients ? _v.offset : 0));
    final o = _origine(pg);
    final inv = _matriceVista(pg).inversa();
    if (inv == null) return;
    final (x, y) = inv.applica(contenuto.dx - o.dx, contenuto.dy - o.dy);
    final i = doc.testo(pg).carattereVicino(x, y);
    if (i < 0) return;
    c.selezione = Selezione(pg, math.min(a, i), math.max(a, i));
    c.aggiorna();
    // scorrimento automatico vicino ai bordi
    if (_v.hasClients) {
      if (vista.dy > _vista.height - 30) _v.jumpTo((_v.offset + 12).clamp(0.0, _v.position.maxScrollExtent));
      if (vista.dy < 30) _v.jumpTo((_v.offset - 12).clamp(0.0, _v.position.maxScrollExtent));
    }
  }

  void _selezionaParola(Offset vista) {
    final p = _puntoPdf(vista);
    if (p == null) return;
    final t = doc.testo(p.$1);
    final i = t.carattereVicino(p.$2, p.$3);
    if (i < 0) return;
    final (a, b) = t.parola(math.min(i, math.max(0, t.testo.length - 1)));
    c.selezione = Selezione(p.$1, a, b);
    _ancora = a;
    _paginaSelezione = p.$1;
    c.aggiorna();
  }

  void _copia() {
    final s = c.selezione;
    if (s == null || s.vuota) return;
    final t = doc.testo(s.pagina).testo;
    Clipboard.setData(ClipboardData(text: t.substring(s.inizio, math.min(s.fine, t.length))));
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Testo copiato'), duration: Duration(seconds: 1)));
  }

  void _tocco(TapUpDetails d) {
    _fuoco.requestFocus();
    final p = _puntoPdf(d.localPosition);
    if (c.gestore != null) {
      if (p != null) c.gestore!.tocco(p.$1, p.$2, p.$3);
      return;
    }
    if (c.selezione != null) {
      c.selezione = null;
      c.aggiorna();
    }
    if (p == null || !widget.mostraCollegamenti) return;
    final pagine = doc.pagine;
    for (final (r, dest, uri) in doc.pdf.collegamenti(pagine[p.$1], pagine)) {
      if (r.contiene(p.$2, p.$3)) {
        if (dest != null) {
          c.vaiA(dest.pagina, punto: (dest.x != null || dest.y != null) ? Offset(dest.x ?? 0, dest.y ?? doc.pagine[dest.pagina].cropBox.y1) : null, animato: true);
        } else if (uri != null) {
          widget.suCollegamento?.call(uri);
        }
        return;
      }
    }
  }

  bool get _touch => Platform.isIOS || Platform.isAndroid;

  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, vincoli) {
      final nuova = Size(vincoli.maxWidth, vincoli.maxHeight);
      if (nuova != _vista) {
        _vista = nuova;
      }
      _impagina();
      final scuro = Theme.of(context).brightness == Brightness.dark;
      final pizzico = _distanzaIniziale != null && _fattore != 1;
      final fisica = _puntatori.length >= 2 ? const NeverScrollableScrollPhysics() : null;
      final larghezza = math.max(_larghezzaContenuto, _vista.width);
      Widget contenuto = SizedBox(
        width: larghezza,
        height: math.max(_altezzaContenuto, _vista.height),
        child: AnimatedBuilder(
          animation: Listenable.merge([_v, _o]),
          builder: (context, _) => Stack(children: _pagineVisibili()),
        ),
      );
      Widget vista = Scrollbar(
        controller: _v,
        child: SingleChildScrollView(
          controller: _v,
          physics: fisica,
          child: Scrollbar(
            controller: _o,
            notificationPredicate: (n) => n.depth == 0,
            child: SingleChildScrollView(
              controller: _o,
              scrollDirection: Axis.horizontal,
              physics: fisica,
              child: contenuto,
            ),
          ),
        ),
      );
      if (pizzico) {
        vista = Transform(
          transform: Matrix4.translationValues(_fuocoPizzico.dx, _fuocoPizzico.dy, 0)
              .multiplied(Matrix4.diagonal3Values(_fattore, _fattore, 1))
              .multiplied(Matrix4.translationValues(-_fuocoPizzico.dx, -_fuocoPizzico.dy, 0)),
          child: vista,
        );
      }
      final mouse = {PointerDeviceKind.mouse, PointerDeviceKind.trackpad};
      return Focus(
        focusNode: _fuoco,
        autofocus: true,
        onKeyEvent: _tasto,
        child: Listener(
          onPointerDown: _puntatoreGiu,
          onPointerMove: _puntatoreMosso,
          onPointerUp: _puntatoreSu,
          onPointerCancel: _puntatoreSu,
          onPointerSignal: _segnale,
          onPointerPanZoomStart: _trackpadInizio,
          onPointerPanZoomUpdate: _trackpadMosso,
          onPointerPanZoomEnd: _trackpadFine,
          child: ColoredBox(
            color: scuro ? Colori.tavoloScuro : Colori.tavoloChiaro,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: _tocco,
              onDoubleTapDown: (d) {
                if (c.gestore != null) {
                  final p = _puntoPdf(d.localPosition);
                  if (p != null) c.gestore!.doppioTocco(p.$1, p.$2, p.$3);
                } else {
                  _selezionaParola(d.localPosition);
                }
              },
              onDoubleTap: () {},
              onLongPressStart: c.gestore != null ? null : (d) => _touch ? _selezionaParola(d.localPosition) : _iniziaSelezione(d.localPosition),
              onLongPressMoveUpdate: c.gestore != null ? null : (d) => _estendiSelezione(d.localPosition),
              onHorizontalDragEnd: c.disposizione == 'singola' && _larghezzaContenuto <= _vista.width + 1
                  ? (d) {
                      final v = d.primaryVelocity ?? 0;
                      if (v < -300) c.vaiA(c.paginaCorrente + 1);
                      if (v > 300) c.vaiA(c.paginaCorrente - 1);
                    }
                  : null,
              child: c.gestore != null
                  ? GestureDetector(
                      supportedDevices: c.soloPenna ? const {PointerDeviceKind.stylus, PointerDeviceKind.invertedStylus, PointerDeviceKind.mouse} : null,
                      onPanStart: c.gestore!.catturaTrascinamento ? (d) => _gestoInizio(d.localPosition) : null,
                      onPanUpdate: c.gestore!.catturaTrascinamento ? (d) => _gestoMovimento(d.localPosition) : null,
                      onPanEnd: c.gestore!.catturaTrascinamento ? (_) => _gestoFine() : null,
                      onPanCancel: c.gestore!.catturaTrascinamento ? () => c.gestore?.annullaGesto() : null,
                      child: MouseRegion(
                        cursor: c.gestore!.cursore,
                        onHover: (e) {
                          final p = _puntoPdf(e.localPosition);
                          if (p != null) c.gestore?.sopra(p.$1, p.$2, p.$3);
                        },
                        child: ScrollConfiguration(
                          behavior: ScrollConfiguration.of(context).copyWith(dragDevices: c.gestore!.catturaTrascinamento ? (c.soloPenna ? const {PointerDeviceKind.touch, PointerDeviceKind.trackpad} : <PointerDeviceKind>{}) : null),
                          child: ClipRect(child: vista),
                        ),
                      ),
                    )
                  : c.strumento == Strumento.selezione
                  ? GestureDetector(
                      supportedDevices: mouse,
                      onPanStart: (d) => _iniziaSelezione(d.localPosition),
                      onPanUpdate: (d) => _estendiSelezione(d.localPosition),
                      child: MouseRegion(cursor: SystemMouseCursors.text, child: ClipRect(child: vista)),
                    )
                  : GestureDetector(
                      supportedDevices: mouse,
                      onPanUpdate: (d) {
                        if (_v.hasClients) _v.jumpTo((_v.offset - d.delta.dy).clamp(0.0, _v.position.maxScrollExtent));
                        if (_o.hasClients) _o.jumpTo((_o.offset - d.delta.dx).clamp(0.0, _o.position.maxScrollExtent));
                      },
                      child: MouseRegion(cursor: SystemMouseCursors.grab, child: ClipRect(child: vista)),
                    ),
            ),
          ),
        ),
      );
    });
  }

  List<Widget> _pagineVisibili() {
    final y0 = _v.hasClients ? _v.offset : 0.0;
    final x0 = _o.hasClients ? _o.offset : 0.0;
    final finestra = Rect.fromLTWH(x0, y0, _vista.width, _vista.height);
    final anticipo = finestra.inflate(_vista.height * 0.5);
    final out = <Widget>[];
    final dpr = MediaQuery.devicePixelRatioOf(context);
    for (final r in _righe) {
      if (r.y + r.altezza < anticipo.top || r.y > anticipo.bottom) continue;
      for (final i in r.pagine) {
        final o = _origine(i);
        final m = _misura(i);
        final rect = Rect.fromLTWH(o.dx, o.dy, m.width * _scala, m.height * _scala);
        if (rect.right < anticipo.left - _vista.width * 0.5 || rect.left > anticipo.right + _vista.width * 0.5) continue;
        final visibile = rect.intersect(finestra).shift(-rect.topLeft);
        out.add(Positioned.fromRect(
          rect: rect,
          child: _Pagina(
            key: ValueKey('p$i'),
            indice: i,
            doc: doc,
            disegnatore: widget.disegnatore,
            controllo: c,
            scala: _scala,
            dpr: dpr,
            visibile: visibile.width > 0 && visibile.height > 0 ? visibile : null,
            matrice: _matriceVista(i),
            sovrapposizione: widget.sovrapposizione?.call(i, _matriceVista(i), rect.size),
          ),
        ));
      }
    }
    return out;
  }
}

/// Una pagina: sfondo a bassa risoluzione, tessere nitide dove si vede, evidenziazioni sopra.
class _Pagina extends StatelessWidget {
  const _Pagina({
    super.key,
    required this.indice,
    required this.doc,
    required this.disegnatore,
    required this.controllo,
    required this.scala,
    required this.dpr,
    required this.visibile,
    required this.matrice,
    this.sovrapposizione,
  });
  final int indice;
  final DocumentoAperto doc;
  final Disegnatore disegnatore;
  final ControlloVista controllo;
  final double scala, dpr;
  final Rect? visibile;
  final Matrice matrice;
  final Widget? sovrapposizione;

  @override
  Widget build(BuildContext context) {
    final m = doc.misure[indice];
    // miniatura di base (sempre), larga al massimo 600 pixel
    final base = disegnatore.chiaveMiniatura(indice, math.min(600, m.width * scala * dpr));
    disegnatore.chiedi(base, utile: () => true, priorita: visibile != null ? 5 : 1);
    final tessere = <(ChiaveTessera, Rect)>[];
    final livello = livelloPerScala(scala * dpr);
    final s = scalaLivello(livello);
    if (visibile != null && livello > base.livello) {
      // area visibile in pixel al livello scelto (la vista può essere ruotata: si usano le misure non ruotate)
      final ruotata = controllo.rotazioneVista % 180 != 0;
      final larghezzaLog = (ruotata ? m.height : m.width) * scala;
      final altezzaLog = (ruotata ? m.width : m.height) * scala;
      Rect v = visibile!;
      // riporta l'area visibile nel riferimento della pagina non ruotata dalla vista
      switch (controllo.rotazioneVista % 360) {
        case 90:
          v = Rect.fromLTRB(v.top, larghezzaLog - v.right, v.bottom, larghezzaLog - v.left);
        case 180:
          v = Rect.fromLTRB(larghezzaLog - v.right, altezzaLog - v.bottom, larghezzaLog - v.left, altezzaLog - v.top);
        case 270:
          v = Rect.fromLTRB(altezzaLog - v.bottom, v.left, altezzaLog - v.top, v.right);
      }
      final f = s / scala;
      final px = Rect.fromLTRB(v.left * f, v.top * f, v.right * f, v.bottom * f);
      final maxX = ((m.width * s) / latoTessera).ceil() - 1, maxY = ((m.height * s) / latoTessera).ceil() - 1;
      for (var ty = math.max(0, (px.top / latoTessera).floor()); ty <= math.min(maxY, (px.bottom / latoTessera).floor()); ty++) {
        for (var tx = math.max(0, (px.left / latoTessera).floor()); tx <= math.min(maxX, (px.right / latoTessera).floor()); tx++) {
          final k = ChiaveTessera(doc.versione, indice, livello, tx, ty);
          disegnatore.chiedi(k, utile: () => true, priorita: 10);
          tessere.add((k, Rect.fromLTWH(tx * latoTessera / s, ty * latoTessera / s, latoTessera / s, latoTessera / s)));
        }
      }
    }
    Widget pagina = CustomPaint(
      painter: _PitturaPagina(disegnatore, base, tessere, m, indice, scala),
      size: Size.infinite,
    );
    if (controllo.rotazioneVista % 360 != 0) {
      pagina = RotatedBox(quarterTurns: controllo.rotazioneVista ~/ 90, child: pagina);
    }
    if (controllo.notte) {
      pagina = ColorFiltered(
        colorFilter: const ColorFilter.matrix([
          // inversione della luminosità che conserva le tinte
          0.574, -1.43, -0.144, 0, 255,
          -0.426, -0.43, -0.144, 0, 255,
          -0.426, -1.43, 0.856, 0, 255,
          0, 0, 0, 1, 0,
        ]),
        child: pagina,
      );
    }
    return DecoratedBox(
      decoration: const BoxDecoration(boxShadow: [BoxShadow(color: Color(0x40000000), blurRadius: 10, offset: Offset(0, 3))]),
      child: Stack(fit: StackFit.expand, children: [
        pagina,
        IgnorePointer(child: CustomPaint(painter: _PitturaEvidenze(doc, controllo, indice, matrice))),
        if (sovrapposizione != null) sovrapposizione!,
      ]),
    );
  }
}

class _PitturaPagina extends CustomPainter {
  _PitturaPagina(this.d, this.base, this.tessere, this.misura, this.indice, this.scala);
  final Disegnatore d;
  final ChiaveTessera base;
  final List<(ChiaveTessera, Rect)> tessere;
  final Size misura;
  final int indice;
  final double scala;

  @override
  void paint(Canvas canvas, Size size) {
    final pagina = Offset.zero & size;
    canvas.drawRect(pagina, Paint()..color = Colors.white);
    final pennello = Paint()
      ..filterQuality = FilterQuality.medium
      ..isAntiAlias = true;
    final b = d.immagine(base) ?? d.immagineVecchia(indice, base.livello, -1, -1);
    if (b != null) {
      canvas.drawImageRect(b, Rect.fromLTWH(0, 0, b.width.toDouble(), b.height.toDouble()), pagina, pennello);
    }
    // le tessere sono in punti della pagina non ruotata: si scalano al disegno
    final sx = size.width / misura.width, sy = size.height / misura.height;
    for (final (k, r) in tessere) {
      final img = d.immagine(k) ?? d.immagineVecchia(indice, k.livello, k.tx, k.ty);
      if (img == null) continue;
      final dest = Rect.fromLTWH(r.left * sx, r.top * sy, img.width / scalaLivello(k.livello) * sx, img.height / scalaLivello(k.livello) * sy);
      canvas.drawImageRect(img, Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()), dest, pennello);
    }
  }

  @override
  bool shouldRepaint(covariant _PitturaPagina o) => true;
}

class _PitturaEvidenze extends CustomPainter {
  _PitturaEvidenze(this.doc, this.c, this.indice, this.m) : super(repaint: c.gestore);
  final DocumentoAperto doc;
  final ControlloVista c;
  final int indice;
  final Matrice m;

  Path _percorso(List<Punto> q) {
    final p = Path();
    for (var i = 0; i < q.length; i++) {
      final (x, y) = m.applica(q[i].x, q[i].y);
      if (i == 0) {
        p.moveTo(x, y);
      } else {
        p.lineTo(x, y);
      }
    }
    return p..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final risultati = c.risultati;
    final ricerca = risultati.isNotEmpty && doc.testoPronto(indice);
    if (ricerca) {
      final t = doc.testo(indice);
      for (var i = 0; i < risultati.length; i++) {
        final r = risultati[i];
        if (r.pagina != indice) continue;
        final corrente = i == c.risultatoCorrente;
        final colore = corrente ? const Color(0x99FF8A00) : const Color(0x66FFD400);
        for (final q in t.quadrilateri(r.inizio, r.fine)) {
          final path = _percorso(q);
          canvas.drawPath(path, Paint()..color = colore);
          if (corrente) {
            canvas.drawPath(path, Paint()
              ..color = const Color(0xFFE65100)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.5);
          }
        }
      }
    }
    final s = c.selezione;
    if (s != null && s.pagina == indice && !s.vuota) {
      final t = doc.testo(indice);
      for (final q in t.quadrilateri(s.inizio, s.fine)) {
        canvas.drawPath(_percorso(q), Paint()..color = const Color(0x552E6BE6));
      }
    }
    c.gestore?.disegna(canvas, indice, m);
  }

  @override
  bool shouldRepaint(covariant _PitturaEvidenze o) => true;
}
