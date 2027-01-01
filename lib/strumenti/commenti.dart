import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../motore.dart';
import '../motore/annotazioni.dart';
import '../servizi/biblioteca.dart';
import '../servizi/sessione.dart';
import '../widget/vista_pagine.dart';

enum TipoStrumento {
  seleziona,
  evidenzia,
  sottolinea,
  barra,
  ondulato,
  nota,
  testo,
  rettangolo,
  ellisse,
  linea,
  freccia,
  poligono,
  spezzata,
  matita,
  gomma,
  timbro,
  allegato,
}

const nomiStrumenti = {
  TipoStrumento.seleziona: 'Seleziona commenti',
  TipoStrumento.evidenzia: 'Evidenzia',
  TipoStrumento.sottolinea: 'Sottolinea',
  TipoStrumento.barra: 'Barra',
  TipoStrumento.ondulato: 'Sottolineatura ondulata',
  TipoStrumento.nota: 'Nota',
  TipoStrumento.testo: 'Casella di testo',
  TipoStrumento.rettangolo: 'Rettangolo',
  TipoStrumento.ellisse: 'Ellisse',
  TipoStrumento.linea: 'Linea',
  TipoStrumento.freccia: 'Freccia',
  TipoStrumento.poligono: 'Poligono',
  TipoStrumento.spezzata: 'Linea spezzata',
  TipoStrumento.matita: 'Matita',
  TipoStrumento.gomma: 'Gomma',
  TipoStrumento.timbro: 'Timbro',
  TipoStrumento.allegato: 'Allega file',
};

const iconeStrumenti = {
  TipoStrumento.seleziona: Icons.near_me_outlined,
  TipoStrumento.evidenzia: Icons.border_color_outlined,
  TipoStrumento.sottolinea: Icons.format_underline,
  TipoStrumento.barra: Icons.format_strikethrough,
  TipoStrumento.ondulato: Icons.waves,
  TipoStrumento.nota: Icons.sticky_note_2_outlined,
  TipoStrumento.testo: Icons.text_fields,
  TipoStrumento.rettangolo: Icons.crop_square,
  TipoStrumento.ellisse: Icons.circle_outlined,
  TipoStrumento.linea: Icons.horizontal_rule,
  TipoStrumento.freccia: Icons.arrow_right_alt,
  TipoStrumento.poligono: Icons.pentagon_outlined,
  TipoStrumento.spezzata: Icons.polyline_outlined,
  TipoStrumento.matita: Icons.draw_outlined,
  TipoStrumento.gomma: Icons.cleaning_services_outlined,
  TipoStrumento.timbro: Icons.approval_outlined,
  TipoStrumento.allegato: Icons.attach_file,
};

/// Stile scelto per uno strumento (ricordato tra una sessione e l'altra).
class StileStrumento {
  int colore;
  double opacita;
  double spessore;
  int? riempimento;
  double dimensioneTesto;
  String famiglia;
  bool tratteggio;
  StileStrumento({required this.colore, this.opacita = 1, this.spessore = 1.5, this.riempimento, this.dimensioneTesto = 12, this.famiglia = 'Helvetica', this.tratteggio = false});

  Map<String, dynamic> toJson() => {'c': colore, 'o': opacita, 's': spessore, 'r': riempimento, 'd': dimensioneTesto, 'f': famiglia, 't': tratteggio};
  static StileStrumento da(Map<String, dynamic> j, StileStrumento base) => StileStrumento(
        colore: (j['c'] as int?) ?? base.colore,
        opacita: (j['o'] as num?)?.toDouble() ?? base.opacita,
        spessore: (j['s'] as num?)?.toDouble() ?? base.spessore,
        riempimento: j['r'] as int?,
        dimensioneTesto: (j['d'] as num?)?.toDouble() ?? base.dimensioneTesto,
        famiglia: (j['f'] as String?) ?? base.famiglia,
        tratteggio: j['t'] == true,
      );

  Stile get stile => Stile(
        colore: Colore.argb(colore),
        opacita: opacita,
        spessore: spessore,
        riempimento: riempimento == null ? null : Colore.argb(riempimento!),
        tratteggio: tratteggio ? [spessore * 3, spessore * 2] : null,
      );
}

StileStrumento stilePredefinito(TipoStrumento t) => switch (t) {
      TipoStrumento.evidenzia => StileStrumento(colore: 0xFFFFE03A, opacita: 0.5),
      TipoStrumento.sottolinea || TipoStrumento.ondulato => StileStrumento(colore: 0xFF1E6FD9),
      TipoStrumento.barra => StileStrumento(colore: 0xFFD9261C),
      TipoStrumento.nota => StileStrumento(colore: 0xFFFFD83A),
      TipoStrumento.testo => StileStrumento(colore: 0xFF000000, dimensioneTesto: 12),
      TipoStrumento.matita => StileStrumento(colore: 0xFFD9261C, spessore: 2),
      TipoStrumento.timbro => StileStrumento(colore: 0xFFB8342A),
      _ => StileStrumento(colore: 0xFFD9261C, spessore: 1.5),
    };

/// Strumenti di commento sulle pagine (come la barra «Commenta» di Acrobat).
class GestoreCommenti extends GestoreInterazione {
  final DocumentoAperto doc;
  final BuildContext Function() contesto;
  final Future<String?> Function(String titolo, String iniziale, {bool multiriga}) chiediTesto;
  final Future<void> Function(int pagina, double x, double y) allega;
  final void Function(Annotazione? a) suSelezione;
  GestoreCommenti({required this.doc, required this.contesto, required this.chiediTesto, required this.allega, required this.suSelezione});

  TipoStrumento strumento = TipoStrumento.seleziona;
  final Map<TipoStrumento, StileStrumento> _stili = {};

  /// Testo e sottotitolo del timbro scelto.
  String timbro = 'APPROVATO';
  bool timbroConData = true;

  Annotazione? selezionata;
  Offset _spostamento = Offset.zero;

  // stato del gesto in corso
  int? _pagina;
  (double, double)? _da;
  (double, double)? _a;
  List<(double, double)> _tratto = [];
  final List<(double, double)> _vertici = [];
  int? _carattereInizio, _carattereFine;

  StileStrumento stile(TipoStrumento t) {
    return _stili.putIfAbsent(t, () {
      final salvato = Impostazioni.istanza.stiliStrumenti.value[t.name];
      return salvato is Map ? StileStrumento.da(Map<String, dynamic>.from(salvato), stilePredefinito(t)) : stilePredefinito(t);
    });
  }

  void salvaStile(TipoStrumento t) {
    final m = Map<String, dynamic>.from(Impostazioni.istanza.stiliStrumenti.value);
    m[t.name] = stile(t).toJson();
    Impostazioni.istanza.stiliStrumenti.value = m;
    notifyListeners();
  }

  String get _autore => Impostazioni.istanza.autore.value;

  void scegli(TipoStrumento t) {
    strumento = t;
    _vertici.clear();
    _annullaGesto();
    if (t != TipoStrumento.seleziona) _seleziona(null);
    notifyListeners();
  }

  bool get _suTesto => const {TipoStrumento.evidenzia, TipoStrumento.sottolinea, TipoStrumento.barra, TipoStrumento.ondulato}.contains(strumento);

  @override
  MouseCursor get cursore => switch (strumento) {
        TipoStrumento.seleziona => SystemMouseCursors.basic,
        TipoStrumento.evidenzia || TipoStrumento.sottolinea || TipoStrumento.barra || TipoStrumento.ondulato => SystemMouseCursors.text,
        _ => SystemMouseCursors.precise,
      };

  @override
  bool get catturaTrascinamento => !(strumento == TipoStrumento.seleziona && selezionata == null) &&
      strumento != TipoStrumento.nota && strumento != TipoStrumento.timbro && strumento != TipoStrumento.allegato && strumento != TipoStrumento.poligono && strumento != TipoStrumento.spezzata;

  Future<void> _esegui(String descrizione, void Function() f) async {
    await doc.modifica(descrizione, f, testoCambiato: false);
  }

  void _annullaGesto() {
    _pagina = null;
    _da = null;
    _a = null;
    _tratto = [];
    _carattereInizio = null;
    _carattereFine = null;
    _spostamento = Offset.zero;
  }

  @override
  void annullaGesto() {
    _annullaGesto();
    notifyListeners();
  }

  void _seleziona(Annotazione? a) {
    selezionata = a;
    suSelezione(a);
    notifyListeners();
  }

  /// Annotazione sotto il punto (la più in alto, cioè l'ultima disegnata).
  Annotazione? annotazioneIn(int pagina, double x, double y) {
    final l = doc.pdf.annotazioni(pagina).where((a) => a.eCommento && !a.nascosta && a.tipo != 'Popup').toList();
    for (final a in l.reversed) {
      final r = a.rettangolo.allarga(3);
      if (r.contiene(x, y)) return a;
    }
    return null;
  }

  @override
  void tocco(int pagina, double x, double y) async {
    switch (strumento) {
      case TipoStrumento.seleziona:
        _seleziona(annotazioneIn(pagina, x, y));
      case TipoStrumento.nota:
        final t = await chiediTesto('Nota', '', multiriga: true);
        if (t == null) return;
        final s = stile(strumento);
        await _esegui('Nota', () => doc.pdf.aggiungiNota(pagina, x, y, t, colore: Colore.argb(s.colore), autore: _autore));
      case TipoStrumento.testo:
        await _casellaTesto(pagina, Rettangolo(x, y - 40, x + 200, y));
      case TipoStrumento.timbro:
        final data = timbroConData ? '${_autore.isEmpty ? '' : '$_autore, '}${_oggi()}' : null;
        await _esegui('Timbro', () => doc.pdf.aggiungiTimbro(pagina, Rettangolo(x - 80, y - 24, x + 80, y + 24), timbro,
            colore: Colore.argb(stile(strumento).colore), sottotitolo: data, autore: _autore));
      case TipoStrumento.allegato:
        await allega(pagina, x, y);
      case TipoStrumento.poligono:
      case TipoStrumento.spezzata:
        if (_pagina != null && _pagina != pagina) _vertici.clear();
        _pagina = pagina;
        _vertici.add((x, y));
        notifyListeners();
      case TipoStrumento.gomma:
        final a = annotazioneIn(pagina, x, y);
        if (a != null) await _esegui('Cancella commento', () => doc.pdf.eliminaAnnotazione(a));
      default:
        break;
    }
  }

  @override
  void doppioTocco(int pagina, double x, double y) async {
    if (strumento == TipoStrumento.poligono || strumento == TipoStrumento.spezzata) {
      await chiudiPoligono();
      return;
    }
    final a = annotazioneIn(pagina, x, y);
    if (a != null) await modificaTesto(a);
  }

  Future<void> chiudiPoligono() async {
    final pg = _pagina;
    final v = List.of(_vertici);
    _vertici.clear();
    _pagina = null;
    notifyListeners();
    if (pg == null || v.length < 2) return;
    final chiuso = strumento == TipoStrumento.poligono;
    await _esegui(chiuso ? 'Poligono' : 'Linea spezzata', () => doc.pdf.aggiungiPoligono(pg, v, stile(strumento).stile, chiuso: chiuso, autore: _autore));
  }

  Future<void> modificaTesto(Annotazione a) async {
    final t = await chiediTesto(a.tipo == 'FreeText' ? 'Modifica testo' : 'Commento', a.contenuto, multiriga: true);
    if (t == null) return;
    if (a.tipo == 'FreeText') {
      // la casella si ridisegna con il nuovo testo e lo stesso stile
      final info = _stileCasella(a);
      await _esegui('Modifica testo', () {
        doc.pdf.eliminaAnnotazione(a);
        doc.pdf.aggiungiTesto(a.pagina, a.rettangolo, t,
            dimensione: info.$1, famiglia: info.$2, grassetto: info.$3, corsivo: info.$4, colore: info.$5, bordo: (doc.pdf.dizionario(a.d['BS'])?['W'].reale ?? 0) > 0 ? a.colore : null, autore: a.autore);
      });
      _seleziona(null);
    } else {
      await _esegui('Modifica commento', () => doc.pdf.modificaContenuto(a, t));
    }
  }

  (double, String, bool, bool, Colore) _stileCasella(Annotazione a) {
    final da = doc.pdf.risolvi(a.d['DA']);
    var dim = 12.0;
    var colore = Colore.nero;
    if (da is PdfStringa) {
      final ops = leggiContenuto(da.byte);
      for (final o in ops) {
        if (o.operatore == 'Tf') dim = o.d(1);
        if (o.operatore == 'rg') colore = Colore(o.d(0), o.d(1), o.d(2));
        if (o.operatore == 'g') colore = Colore(o.d(0), o.d(0), o.d(0));
      }
    }
    var famiglia = 'Helvetica';
    var g = false, c = false;
    final f = doc.pdf.risolvi(a.d['Codex:Font']);
    if (f is PdfStringa) {
      final p = f.latino.split('|');
      if (p.length == 3) {
        famiglia = p[0];
        g = p[1] == '1';
        c = p[2] == '1';
      }
    }
    return (dim <= 0 ? 12 : dim, famiglia, g, c, colore);
  }

  Future<void> _casellaTesto(int pagina, Rettangolo r) async {
    final t = await chiediTesto('Casella di testo', '', multiriga: true);
    if (t == null || t.trim().isEmpty) return;
    final s = stile(TipoStrumento.testo);
    // altezza adatta al testo
    final font = nomeStandard(s.famiglia);
    final righe = righeStandard(t, font, s.dimensioneTesto, r.larghezza - 4);
    final h = math.max(r.altezza, righe.length * s.dimensioneTesto * 1.18 + 6);
    final rr = Rettangolo(r.x0, r.y1 - h, r.x1, r.y1);
    await _esegui('Casella di testo', () => doc.pdf.aggiungiTesto(pagina, rr, t,
        dimensione: s.dimensioneTesto, famiglia: s.famiglia, colore: Colore.argb(s.colore), bordo: s.riempimento == null ? null : Colore.argb(s.riempimento!), autore: _autore));
  }

  String _oggi() {
    final d = DateTime.now();
    String d2(int v) => v.toString().padLeft(2, '0');
    return '${d2(d.day)}/${d2(d.month)}/${d.year} ${d2(d.hour)}:${d2(d.minute)}';
  }

  @override
  void inizio(int pagina, double x, double y) {
    _pagina = pagina;
    _da = (x, y);
    _a = (x, y);
    if (strumento == TipoStrumento.seleziona) {
      final a = annotazioneIn(pagina, x, y);
      if (a == null || (selezionata != null && a.rif != selezionata!.rif)) {
        _seleziona(a);
      }
      _spostamento = Offset.zero;
    } else if (strumento == TipoStrumento.matita) {
      _tratto = [(x, y)];
    } else if (_suTesto) {
      final t = doc.testo(pagina);
      final i = t.carattereVicino(x, y);
      _carattereInizio = i >= 0 ? i : null;
      _carattereFine = _carattereInizio;
    } else if (strumento == TipoStrumento.gomma) {
      _cancellaSotto(pagina, x, y);
    }
    notifyListeners();
  }

  final Set<int> _cancellate = {};
  void _cancellaSotto(int pagina, double x, double y) {
    final a = annotazioneIn(pagina, x, y);
    if (a != null && _cancellate.add(a.rif.numero)) {
      _esegui('Cancella commento', () => doc.pdf.eliminaAnnotazione(a));
    }
  }

  @override
  void movimento(int pagina, double x, double y) {
    if (_pagina != pagina) return;
    _a = (x, y);
    if (strumento == TipoStrumento.seleziona && selezionata != null && _da != null) {
      _spostamento = Offset(x - _da!.$1, y - _da!.$2);
    } else if (strumento == TipoStrumento.matita) {
      final u = _tratto.last;
      if ((u.$1 - x).abs() + (u.$2 - y).abs() > 0.8) _tratto.add((x, y));
    } else if (_suTesto && _carattereInizio != null) {
      final i = doc.testo(pagina).carattereVicino(x, y);
      if (i >= 0) _carattereFine = i;
    } else if (strumento == TipoStrumento.gomma) {
      _cancellaSotto(pagina, x, y);
    }
    notifyListeners();
  }

  @override
  void fine() async {
    final pg = _pagina, da = _da, a = _a;
    final tratto = _tratto;
    final ci = _carattereInizio, cf = _carattereFine;
    final sposta = _spostamento;
    _cancellate.clear();
    _annullaGesto();
    notifyListeners();
    if (pg == null || da == null || a == null) return;
    final s = stile(strumento).stile;
    final r = Rettangolo(da.$1, da.$2, a.$1, a.$2);
    final piccolo = r.larghezza < 3 && r.altezza < 3;
    switch (strumento) {
      case TipoStrumento.seleziona:
        final sel = selezionata;
        if (sel != null && sposta.distance > 0.5 && !sel.bloccata) {
          await _esegui('Sposta commento', () => doc.pdf.spostaAnnotazione(sel, sposta.dx, sposta.dy));
          _seleziona(Annotazione(doc.pdf, sel.rif, sel.pagina));
        }
      case TipoStrumento.evidenzia:
      case TipoStrumento.sottolinea:
      case TipoStrumento.barra:
      case TipoStrumento.ondulato:
        final tipo = switch (strumento) {
          TipoStrumento.evidenzia => 'Highlight',
          TipoStrumento.sottolinea => 'Underline',
          TipoStrumento.barra => 'StrikeOut',
          _ => 'Squiggly',
        };
        List<List<double>> quad;
        String? testoMarcato;
        if (ci != null && cf != null && ci != cf) {
          final t = doc.testo(pg);
          final x0 = math.min(ci, cf), x1 = math.max(ci, cf);
          quad = [for (final q in t.quadrilateri(x0, x1)) quadDaPunti(q[0].x, q[0].y, q[1].x, q[1].y, q[2].x, q[2].y, q[3].x, q[3].y)];
          testoMarcato = t.testo.substring(x0, x1.clamp(0, t.testo.length));
        } else if (!piccolo) {
          // pagina senza testo (scansione): si marca l'area trascinata
          quad = [quadDaPunti(r.x0, r.y0, r.x1, r.y0, r.x1, r.y1, r.x0, r.y1)];
        } else {
          return;
        }
        if (quad.isEmpty) return;
        await _esegui(nomeTipo(tipo), () => doc.pdf.aggiungiMarcatura(pg, tipo, quad, s, autore: _autore, testoMarcato: testoMarcato, testo: testoMarcato));
      case TipoStrumento.testo:
        await _casellaTesto(pg, piccolo ? Rettangolo(da.$1, da.$2 - 40, da.$1 + 200, da.$2) : r);
      case TipoStrumento.rettangolo:
      case TipoStrumento.ellisse:
        if (piccolo) return;
        await _esegui(strumento == TipoStrumento.rettangolo ? 'Rettangolo' : 'Ellisse',
            () => doc.pdf.aggiungiForma(pg, strumento == TipoStrumento.rettangolo ? 'Square' : 'Circle', r, s, autore: _autore));
      case TipoStrumento.linea:
      case TipoStrumento.freccia:
        if (piccolo) return;
        await _esegui(strumento == TipoStrumento.linea ? 'Linea' : 'Freccia',
            () => doc.pdf.aggiungiLinea(pg, da.$1, da.$2, a.$1, a.$2, s, fine: strumento == TipoStrumento.freccia ? Estremita.frecciaPiena : Estremita.nessuna, autore: _autore));
      case TipoStrumento.matita:
        if (tratto.isEmpty) return;
        await _esegui('Disegno a mano', () => doc.pdf.aggiungiInchiostro(pg, [tratto], s, autore: _autore));
      default:
        break;
    }
  }

  @override
  KeyEventResult tasto(KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final sel = selezionata;
    if (sel != null && (e.logicalKey == LogicalKeyboardKey.delete || e.logicalKey == LogicalKeyboardKey.backspace)) {
      _seleziona(null);
      _esegui('Elimina commento', () => doc.pdf.eliminaAnnotazione(sel));
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.enter && _vertici.isNotEmpty) {
      chiudiPoligono();
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.escape) {
      if (_vertici.isNotEmpty) {
        _vertici.clear();
        notifyListeners();
        return KeyEventResult.handled;
      }
      if (sel != null) {
        _seleziona(null);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  void disegna(Canvas canvas, int pagina, Matrice m) {
    Offset o((double, double) p) {
      final (x, y) = m.applica(p.$1, p.$2);
      return Offset(x, y);
    }

    final colore = Color(stile(strumento).colore);
    final tratto = Paint()
      ..color = colore
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1, stile(strumento).spessore * m.scalaMedia)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    // commento selezionato
    final sel = selezionata;
    if (sel != null && sel.pagina == pagina) {
      final r = sel.rettangolo;
      final a = o((r.x0 + _spostamento.dx, r.y0 + _spostamento.dy)), b = o((r.x1 + _spostamento.dx, r.y1 + _spostamento.dy));
      final rect = Rect.fromPoints(a, b).inflate(3);
      canvas.drawRect(rect, Paint()
        ..color = const Color(0xFF2E6BE6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2);
      for (final p in [rect.topLeft, rect.topRight, rect.bottomLeft, rect.bottomRight]) {
        canvas.drawRect(Rect.fromCenter(center: p, width: 7, height: 7), Paint()..color = Colors.white);
        canvas.drawRect(Rect.fromCenter(center: p, width: 7, height: 7), Paint()
          ..color = const Color(0xFF2E6BE6)
          ..style = PaintingStyle.stroke);
      }
    }
    if (_vertici.isNotEmpty && _pagina == pagina) {
      final path = Path()..moveTo(o(_vertici.first).dx, o(_vertici.first).dy);
      for (final v in _vertici.skip(1)) {
        path.lineTo(o(v).dx, o(v).dy);
      }
      canvas.drawPath(path, tratto);
      for (final v in _vertici) {
        canvas.drawCircle(o(v), 3, Paint()..color = colore);
      }
    }
    if (_pagina != pagina || _da == null || _a == null) return;
    switch (strumento) {
      case TipoStrumento.matita:
        if (_tratto.length > 1) {
          final path = Path()..moveTo(o(_tratto.first).dx, o(_tratto.first).dy);
          for (final p in _tratto.skip(1)) {
            path.lineTo(o(p).dx, o(p).dy);
          }
          canvas.drawPath(path, tratto);
        }
      case TipoStrumento.rettangolo:
      case TipoStrumento.testo:
        canvas.drawRect(Rect.fromPoints(o(_da!), o(_a!)), tratto);
      case TipoStrumento.ellisse:
        canvas.drawOval(Rect.fromPoints(o(_da!), o(_a!)), tratto);
      case TipoStrumento.linea:
      case TipoStrumento.freccia:
        canvas.drawLine(o(_da!), o(_a!), tratto);
      case TipoStrumento.evidenzia:
      case TipoStrumento.sottolinea:
      case TipoStrumento.barra:
      case TipoStrumento.ondulato:
        final ci = _carattereInizio, cf = _carattereFine;
        final riemp = Paint()..color = colore.withValues(alpha: 0.35);
        if (ci != null && cf != null && ci != cf) {
          for (final q in doc.testo(pagina).quadrilateri(math.min(ci, cf), math.max(ci, cf))) {
            final path = Path()..moveTo(o((q[0].x, q[0].y)).dx, o((q[0].x, q[0].y)).dy);
            for (final p in q.skip(1)) {
              path.lineTo(o((p.x, p.y)).dx, o((p.x, p.y)).dy);
            }
            canvas.drawPath(path..close(), riemp);
          }
        } else {
          canvas.drawRect(Rect.fromPoints(o(_da!), o(_a!)), riemp);
        }
      default:
        break;
    }
  }
}
