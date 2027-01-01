// Annotazioni e commenti (§12.5): lettura, creazione con il loro aspetto disegnato, modifica, eliminazione.
//
// Ogni annotazione creata da Codex ha il suo stream di aspetto (/AP /N), così appare identica
// in tutti i programmi, anche in quelli che non sanno disegnare da soli i commenti.

import 'dart:math' as math;
import 'dart:typed_data';

import 'contenuto.dart';
import 'documento.dart';
import 'font/testo_standard.dart';
import 'oggetti.dart';
import 'pagine.dart';
import 'scrittore.dart';
import 'struttura.dart';

class Colore {
  final double r, g, b;
  const Colore(this.r, this.g, this.b);
  static const giallo = Colore(1, 0.86, 0.1);
  static const rosso = Colore(0.86, 0.15, 0.12);
  static const blu = Colore(0.13, 0.36, 0.85);
  static const verde = Colore(0.16, 0.62, 0.27);
  static const nero = Colore(0, 0, 0);
  PdfArray get array => PdfArray.numeri([r, g, b]);
  String get riempimento => '${formatoNumero(r)} ${formatoNumero(g)} ${formatoNumero(b)} rg';
  String get tratto => '${formatoNumero(r)} ${formatoNumero(g)} ${formatoNumero(b)} RG';
  static Colore? da(PdfOggetto? o) {
    if (o is! PdfArray) return null;
    final v = [for (final e in o.elementi) e.reale ?? 0.0];
    if (v.length == 3) return Colore(v[0], v[1], v[2]);
    if (v.length == 1) return Colore(v[0], v[0], v[0]);
    if (v.length == 4) return Colore((1 - v[0]) * (1 - v[3]), (1 - v[1]) * (1 - v[3]), (1 - v[2]) * (1 - v[3]));
    return null;
  }

  int get argb => 0xFF000000 | ((r * 255).round() << 16) | ((g * 255).round() << 8) | (b * 255).round();
  factory Colore.argb(int v) => Colore(((v >> 16) & 0xFF) / 255, ((v >> 8) & 0xFF) / 255, (v & 0xFF) / 255);
}

const tipiMarcatura = {'Highlight', 'Underline', 'StrikeOut', 'Squiggly'};

/// Vista in lettura di un'annotazione.
class Annotazione {
  final PdfDocumento doc;
  final PdfRif rif;
  final int pagina;
  Annotazione(this.doc, this.rif, this.pagina);

  PdfDizionario get d => doc.dizionario(rif) ?? PdfDizionario();
  String get tipo => d.nome('Subtype') ?? '';
  Rettangolo get rettangolo => Rettangolo.da(doc.risolvi(d['Rect'])) ?? const Rettangolo(0, 0, 0, 0);
  String get contenuto {
    final c = doc.risolvi(d['Contents']);
    if (c is PdfStringa) return c.testo;
    final rc = doc.risolvi(d['RC']);
    if (rc is PdfStringa) return rc.testo.replaceAll(RegExp(r'<[^>]+>'), '');
    return '';
  }

  String get autore {
    final t = doc.risolvi(d['T']);
    return t is PdfStringa ? t.testo : '';
  }

  String get oggetto {
    final t = doc.risolvi(d['Subj']);
    return t is PdfStringa ? t.testo : nomeTipo(tipo);
  }

  DateTime? get data {
    final m = doc.risolvi(d['M']);
    return m is PdfStringa ? leggiDataPdf(m.latino) : null;
  }

  Colore? get colore => Colore.da(doc.risolvi(d['C']));
  double get opacita => doc.risolvi(d['CA']).reale ?? 1;
  int get flag => doc.risolvi(d['F']).intero ?? 0;
  bool get nascosta => (flag & 2) != 0;
  bool get bloccata => (flag & 128) != 0;
  PdfRif? get rispostaA {
    final r = d['IRT'];
    return r is PdfRif ? r : null;
  }

  /// Stato di revisione (Accettato, Rifiutato, Annullato, Completato, Nessuno).
  String? get stato => d.nome('State') ?? (doc.risolvi(d['State']) is PdfStringa ? (doc.risolvi(d['State']) as PdfStringa).testo : null);

  bool get eCommento => !const {'Link', 'Popup', 'Widget', 'PrinterMark', 'TrapNet', 'Watermark', '3D', 'Screen', 'Movie', 'Sound'}.contains(tipo);

  List<List<double>> get quadPoints {
    final q = doc.array(d['QuadPoints']);
    if (q == null) return const [];
    final v = [for (final e in q.elementi) doc.risolvi(e).reale ?? 0.0];
    return [for (var i = 0; i + 8 <= v.length; i += 8) v.sublist(i, i + 8)];
  }
}

String nomeTipo(String t) => const {
      'Text': 'Nota',
      'FreeText': 'Casella di testo',
      'Highlight': 'Evidenziazione',
      'Underline': 'Sottolineatura',
      'StrikeOut': 'Barrato',
      'Squiggly': 'Sottolineatura ondulata',
      'Square': 'Rettangolo',
      'Circle': 'Ellisse',
      'Line': 'Linea',
      'Polygon': 'Poligono',
      'PolyLine': 'Linea spezzata',
      'Ink': 'Disegno a mano',
      'Stamp': 'Timbro',
      'FileAttachment': 'File allegato',
      'Caret': 'Inserimento',
      'Redact': 'Redazione',
      'Link': 'Collegamento',
      'Widget': 'Campo del modulo',
    }[t] ??
    t;

/// Parametri di disegno comuni.
class Stile {
  final Colore colore;
  final double opacita;
  final double spessore;
  final Colore? riempimento;
  final List<double>? tratteggio;
  const Stile({this.colore = Colore.rosso, this.opacita = 1, this.spessore = 1.5, this.riempimento, this.tratteggio});
}

enum Estremita { nessuna, freccia, frecciaPiena, cerchio, quadrato, barra }

const _nomiEstremita = {
  Estremita.nessuna: 'None',
  Estremita.freccia: 'OpenArrow',
  Estremita.frecciaPiena: 'ClosedArrow',
  Estremita.cerchio: 'Circle',
  Estremita.quadrato: 'Square',
  Estremita.barra: 'Butt',
};

class _Aspetto {
  final StringBuffer b = StringBuffer();
  final PdfDizionario risorse = PdfDizionario();
  void op(String s) => b.writeln(s);

  /// Stato grafico con trasparenza (e fusione "moltiplica" per le evidenziazioni).
  void trasparenza(double alfa, {bool moltiplica = false}) {
    if (alfa >= 1 && !moltiplica) return;
    final gs = PdfDizionario({'Type': const PdfNome('ExtGState'), 'CA': PdfNumero.reale(alfa), 'ca': PdfNumero.reale(alfa)});
    if (moltiplica) gs['BM'] = const PdfNome('Multiply');
    risorse['ExtGState'] = PdfDizionario({'G0': gs});
    op('/G0 gs');
  }

  void font(String nomeRisorsa, String nomeFont) {
    final f = (risorse['Font'] as PdfDizionario?) ?? PdfDizionario();
    f[nomeRisorsa] = PdfDizionario({
      'Type': const PdfNome('Font'),
      'Subtype': const PdfNome('Type1'),
      'BaseFont': PdfNome(nomeFont),
      'Encoding': const PdfNome('WinAnsiEncoding'),
    });
    risorse['Font'] = f;
  }
}

String _n(double v) => formatoNumero(v);

extension Annotazioni on PdfDocumento {
  List<Annotazione> annotazioni(int indicePagina) {
    final pg = pagine();
    if (indicePagina < 0 || indicePagina >= pg.length) return const [];
    return [for (final r in pg[indicePagina].annotazioniRif) Annotazione(this, r, indicePagina)];
  }

  /// Tutti i commenti del documento, pagina per pagina.
  List<Annotazione> tuttiICommenti() {
    final pg = pagine();
    final out = <Annotazione>[];
    for (var i = 0; i < pg.length; i++) {
      for (final r in pg[i].annotazioniRif) {
        final a = Annotazione(this, r, i);
        if (a.eCommento) out.add(a);
      }
    }
    return out;
  }

  PdfRif _aggiungiAPagina(PdfPagina p, PdfDizionario annot) {
    annot['Type'] = const PdfNome('Annot');
    annot['P'] = p.rif;
    annot['NM'] ??= PdfStringa.ascii('codex-${DateTime.now().microsecondsSinceEpoch}-${math.Random().nextInt(1 << 30)}');
    annot['M'] = PdfStringa.ascii(dataPdf(DateTime.now()));
    annot['CreationDate'] ??= PdfStringa.ascii(dataPdf(DateTime.now()));
    annot['F'] ??= const PdfNumero(4); // stampa
    final r = aggiungi(annot);
    final annots = array(p.diz['Annots']);
    final elenco = PdfArray([...?annots?.elementi, r]);
    p.modifica((d) => d['Annots'] = elenco);
    return r;
  }

  PdfRif _flusso(_Aspetto a, Rettangolo bbox, {Matrice? matrice}) {
    final diz = PdfDizionario({
      'Type': const PdfNome('XObject'),
      'Subtype': const PdfNome('Form'),
      'BBox': bbox.comeArray(),
      'Resources': a.risorse,
    });
    if (matrice != null) diz['Matrix'] = PdfArray([for (final v in matrice.comeOperandi()) v]);
    return aggiungi(nuovoStream(Uint8List.fromList(a.b.toString().codeUnits), diz: diz));
  }

  void _comuni(PdfDizionario d, Stile s, {String? autore, String? testo, String? oggetto}) {
    d['C'] = s.colore.array;
    if (s.opacita < 1) d['CA'] = PdfNumero.reale(s.opacita);
    if (autore != null && autore.isNotEmpty) d['T'] = PdfStringa.testo(autore);
    if (testo != null && testo.isNotEmpty) d['Contents'] = PdfStringa.testo(testo);
    if (oggetto != null) d['Subj'] = PdfStringa.testo(oggetto);
  }

  /// Evidenziazione, sottolineatura, barrato, ondulato sopra i quadrilateri di testo (8 numeri ciascuno,
  /// nell'ordine di QuadPoints: alto-sinistra, alto-destra, basso-sinistra, basso-destra).
  PdfRif aggiungiMarcatura(int pagina, String tipo, List<List<double>> quad, Stile s, {String? autore, String? testo, String? testoMarcato}) {
    final p = pagine()[pagina];
    var rett = _riquadroQuad(quad);
    final a = _Aspetto();
    final evidenzia = tipo == 'Highlight';
    a.trasparenza(evidenzia ? s.opacita : s.opacita, moltiplica: evidenzia);
    for (final q in quad) {
      final (x1, y1, x2, y2, x3, y3, x4, y4) = (q[0], q[1], q[2], q[3], q[4], q[5], q[6], q[7]);
      // (x1,y1) alto-sin, (x2,y2) alto-des, (x3,y3) basso-sin, (x4,y4) basso-des
      final alt = math.sqrt(math.pow(x1 - x3, 2) + math.pow(y1 - y3, 2));
      switch (tipo) {
        case 'Highlight':
          a.op(s.colore.riempimento);
          a.op('${_n(x3)} ${_n(y3)} m ${_n(x4)} ${_n(y4)} l ${_n(x2)} ${_n(y2)} l ${_n(x1)} ${_n(y1)} l h f');
        case 'Underline':
        case 'StrikeOut':
          final t = math.max(0.5, alt / 14);
          final f = tipo == 'Underline' ? 0.1 : 0.42;
          final ax = x3 + (x1 - x3) * f, ay = y3 + (y1 - y3) * f, bx = x4 + (x2 - x4) * f, by = y4 + (y2 - y4) * f;
          a.op('${s.colore.tratto} ${_n(t)} w ${_n(ax)} ${_n(ay)} m ${_n(bx)} ${_n(by)} l S');
        case 'Squiggly':
          final t = math.max(0.5, alt / 18);
          final lung = math.sqrt(math.pow(x4 - x3, 2) + math.pow(y4 - y3, 2));
          final passo = math.max(1.5, alt / 6);
          final ux = (x4 - x3) / (lung == 0 ? 1 : lung), uy = (y4 - y3) / (lung == 0 ? 1 : lung);
          final nx = (x1 - x3) / (alt == 0 ? 1 : alt), ny = (y1 - y3) / (alt == 0 ? 1 : alt);
          final amp = alt / 14;
          final sb = StringBuffer('${s.colore.tratto} ${_n(t)} w 1 J 1 j ');
          var k = 0;
          for (var d = 0.0; d <= lung; d += passo, k++) {
            final su = k.isEven ? 0.0 : amp * 2;
            final x = x3 + ux * d + nx * (amp + su * 0.5), y = y3 + uy * d + ny * (amp + su * 0.5);
            sb.write('${_n(x)} ${_n(y)} ${k == 0 ? 'm' : 'l'} ');
          }
          sb.write('S');
          a.op(sb.toString());
      }
    }
    rett = rett.allarga(1);
    final d = PdfDizionario({
      'Subtype': PdfNome(tipo),
      'Rect': rett.comeArray(),
      'QuadPoints': PdfArray.numeri([for (final q in quad) ...q]),
      'AP': PdfDizionario({'N': _flusso(a, rett)}),
    });
    _comuni(d, s, autore: autore, testo: testo, oggetto: nomeTipo(tipo));
    if (evidenzia && s.opacita < 1) d['CA'] = PdfNumero.reale(s.opacita);
    if (testoMarcato != null) d['Codex:Testo'] = PdfStringa.testo(testoMarcato);
    return _aggiungiAPagina(p, d);
  }

  Rettangolo _riquadroQuad(List<List<double>> quad) {
    var r = Rettangolo(quad[0][0], quad[0][1], quad[0][0], quad[0][1]);
    for (final q in quad) {
      for (var i = 0; i + 1 < 8; i += 2) {
        r = r.unione(Rettangolo(q[i], q[i + 1], q[i], q[i + 1]));
      }
    }
    return r;
  }

  /// Rettangolo o ellisse.
  PdfRif aggiungiForma(int pagina, String tipo, Rettangolo r, Stile s, {String? autore, String? testo}) {
    final p = pagine()[pagina];
    final a = _Aspetto();
    a.trasparenza(s.opacita);
    final m = s.spessore / 2;
    final x0 = r.x0 + m, y0 = r.y0 + m, x1 = r.x1 - m, y1 = r.y1 - m;
    final dash = s.tratteggio == null ? '' : '[${s.tratteggio!.map(_n).join(' ')}] 0 d ';
    a.op('${s.colore.tratto} ${_n(s.spessore)} w $dash');
    if (s.riempimento != null) a.op(s.riempimento!.riempimento);
    final disegno = s.riempimento != null ? 'B' : 'S';
    if (tipo == 'Circle') {
      a.op('${_ellisse(x0, y0, x1, y1)} $disegno');
    } else {
      a.op('${_n(x0)} ${_n(y0)} ${_n(x1 - x0)} ${_n(y1 - y0)} re $disegno');
    }
    final d = PdfDizionario({
      'Subtype': PdfNome(tipo),
      'Rect': r.comeArray(),
      'BS': PdfDizionario({'W': PdfNumero.reale(s.spessore), if (s.tratteggio != null) 'S': const PdfNome('D'), if (s.tratteggio != null) 'D': PdfArray.numeri(s.tratteggio!)}),
      'AP': PdfDizionario({'N': _flusso(a, r)}),
    });
    if (s.riempimento != null) d['IC'] = s.riempimento!.array;
    _comuni(d, s, autore: autore, testo: testo, oggetto: nomeTipo(tipo));
    return _aggiungiAPagina(p, d);
  }

  String _ellisse(double x0, double y0, double x1, double y1) {
    const k = 0.5523;
    final cx = (x0 + x1) / 2, cy = (y0 + y1) / 2, rx = (x1 - x0) / 2, ry = (y1 - y0) / 2;
    return '${_n(cx + rx)} ${_n(cy)} m '
        '${_n(cx + rx)} ${_n(cy + ry * k)} ${_n(cx + rx * k)} ${_n(cy + ry)} ${_n(cx)} ${_n(cy + ry)} c '
        '${_n(cx - rx * k)} ${_n(cy + ry)} ${_n(cx - rx)} ${_n(cy + ry * k)} ${_n(cx - rx)} ${_n(cy)} c '
        '${_n(cx - rx)} ${_n(cy - ry * k)} ${_n(cx - rx * k)} ${_n(cy - ry)} ${_n(cx)} ${_n(cy - ry)} c '
        '${_n(cx + rx * k)} ${_n(cy - ry)} ${_n(cx + rx)} ${_n(cy - ry * k)} ${_n(cx + rx)} ${_n(cy)} c h';
  }

  String _estremita(Estremita e, double x, double y, double dx, double dy, double w, Stile s) {
    // (x,y) punta; (dx,dy) direzione verso la punta (unitaria)
    final l = math.max(6.0, w * 4.5);
    final px = -dy, py = dx;
    switch (e) {
      case Estremita.freccia:
      case Estremita.frecciaPiena:
        final bx = x - dx * l, by = y - dy * l;
        final ax = bx + px * l * 0.45, ay = by + py * l * 0.45, cx = bx - px * l * 0.45, cy = by - py * l * 0.45;
        return e == Estremita.freccia
            ? '${_n(ax)} ${_n(ay)} m ${_n(x)} ${_n(y)} l ${_n(cx)} ${_n(cy)} l S'
            : '${s.colore.riempimento} ${_n(ax)} ${_n(ay)} m ${_n(x)} ${_n(y)} l ${_n(cx)} ${_n(cy)} l h B';
      case Estremita.cerchio:
        final r = l * 0.3;
        return '${_ellisse(x - r, y - r, x + r, y + r)} S';
      case Estremita.quadrato:
        final r = l * 0.3;
        return '${_n(x - r)} ${_n(y - r)} ${_n(2 * r)} ${_n(2 * r)} re S';
      case Estremita.barra:
        final r = l * 0.4;
        return '${_n(x + px * r)} ${_n(y + py * r)} m ${_n(x - px * r)} ${_n(y - py * r)} l S';
      case Estremita.nessuna:
        return '';
    }
  }

  /// Linea o freccia.
  PdfRif aggiungiLinea(int pagina, double x1, double y1, double x2, double y2, Stile s,
      {Estremita inizio = Estremita.nessuna, Estremita fine = Estremita.nessuna, String? autore, String? testo}) {
    final p = pagine()[pagina];
    final a = _Aspetto();
    a.trasparenza(s.opacita);
    final dash = s.tratteggio == null ? '' : '[${s.tratteggio!.map(_n).join(' ')}] 0 d ';
    a.op('${s.colore.tratto} ${_n(s.spessore)} w 1 J 1 j $dash');
    a.op('${_n(x1)} ${_n(y1)} m ${_n(x2)} ${_n(y2)} l S');
    final lung = math.sqrt(math.pow(x2 - x1, 2) + math.pow(y2 - y1, 2));
    if (lung > 0) {
      final dx = (x2 - x1) / lung, dy = (y2 - y1) / lung;
      a.op('[] 0 d');
      a.op(_estremita(fine, x2, y2, dx, dy, s.spessore, s));
      a.op(_estremita(inizio, x1, y1, -dx, -dy, s.spessore, s));
    }
    final margine = math.max(6.0, s.spessore * 5);
    final r = Rettangolo(x1, y1, x2, y2).allarga(margine);
    final d = PdfDizionario({
      'Subtype': const PdfNome('Line'),
      'Rect': r.comeArray(),
      'L': PdfArray.numeri([x1, y1, x2, y2]),
      'LE': PdfArray([PdfNome(_nomiEstremita[inizio]!), PdfNome(_nomiEstremita[fine]!)]),
      'BS': PdfDizionario({'W': PdfNumero.reale(s.spessore)}),
      'AP': PdfDizionario({'N': _flusso(a, r)}),
    });
    _comuni(d, s, autore: autore, testo: testo, oggetto: fine != Estremita.nessuna || inizio != Estremita.nessuna ? 'Freccia' : 'Linea');
    return _aggiungiAPagina(p, d);
  }

  /// Poligono (chiuso) o linea spezzata.
  PdfRif aggiungiPoligono(int pagina, List<(double, double)> punti, Stile s, {bool chiuso = true, String? autore, String? testo}) {
    final p = pagine()[pagina];
    final a = _Aspetto();
    a.trasparenza(s.opacita);
    a.op('${s.colore.tratto} ${_n(s.spessore)} w 1 J 1 j');
    if (s.riempimento != null && chiuso) a.op(s.riempimento!.riempimento);
    final sb = StringBuffer();
    for (var i = 0; i < punti.length; i++) {
      sb.write('${_n(punti[i].$1)} ${_n(punti[i].$2)} ${i == 0 ? 'm' : 'l'} ');
    }
    sb.write(chiuso ? (s.riempimento != null ? 'h B' : 's') : 'S');
    a.op(sb.toString());
    var r = Rettangolo(punti.first.$1, punti.first.$2, punti.first.$1, punti.first.$2);
    for (final (x, y) in punti) {
      r = r.unione(Rettangolo(x, y, x, y));
    }
    r = r.allarga(s.spessore + 2);
    final d = PdfDizionario({
      'Subtype': PdfNome(chiuso ? 'Polygon' : 'PolyLine'),
      'Rect': r.comeArray(),
      'Vertices': PdfArray.numeri([for (final (x, y) in punti) ...[x, y]]),
      'BS': PdfDizionario({'W': PdfNumero.reale(s.spessore)}),
      'AP': PdfDizionario({'N': _flusso(a, r)}),
    });
    if (s.riempimento != null && chiuso) d['IC'] = s.riempimento!.array;
    _comuni(d, s, autore: autore, testo: testo, oggetto: nomeTipo(chiuso ? 'Polygon' : 'PolyLine'));
    return _aggiungiAPagina(p, d);
  }

  /// Disegno a mano libera (matita): tratti levigati con curve.
  PdfRif aggiungiInchiostro(int pagina, List<List<(double, double)>> tratti, Stile s, {String? autore, String? testo}) {
    final p = pagine()[pagina];
    final a = _Aspetto();
    a.trasparenza(s.opacita);
    a.op('${s.colore.tratto} ${_n(s.spessore)} w 1 J 1 j');
    Rettangolo? r;
    for (final t in tratti) {
      if (t.isEmpty) continue;
      a.op(percorsoLevigato(t));
      for (final (x, y) in t) {
        final q = Rettangolo(x, y, x, y);
        r = r == null ? q : r.unione(q);
      }
    }
    final rr = (r ?? const Rettangolo(0, 0, 1, 1)).allarga(s.spessore + 1);
    final d = PdfDizionario({
      'Subtype': const PdfNome('Ink'),
      'Rect': rr.comeArray(),
      'InkList': PdfArray([for (final t in tratti) PdfArray.numeri([for (final (x, y) in t) ...[x, y]])]),
      'BS': PdfDizionario({'W': PdfNumero.reale(s.spessore)}),
      'AP': PdfDizionario({'N': _flusso(a, rr)}),
    });
    _comuni(d, s, autore: autore, testo: testo, oggetto: nomeTipo('Ink'));
    return _aggiungiAPagina(p, d);
  }

  /// Casella di testo sulla pagina. [rett] è nello spazio della pagina; il testo resta diritto anche sulle pagine ruotate.
  PdfRif aggiungiTesto(int pagina, Rettangolo rett, String testo,
      {double dimensione = 12,
      String famiglia = 'Helvetica',
      bool grassetto = false,
      bool corsivo = false,
      Colore colore = Colore.nero,
      Colore? bordo,
      Colore? sfondo,
      double spessoreBordo = 1,
      int allineamento = 0,
      String? autore,
      String tipoIntento = 'FreeText'}) {
    final p = pagine()[pagina];
    final nomeFont = nomeStandard(famiglia, grassetto: grassetto, corsivo: corsivo);
    final rot = p.rotazione;
    final w = rot % 180 == 0 ? rett.larghezza : rett.altezza;
    final h = rot % 180 == 0 ? rett.altezza : rett.larghezza;
    final a = _Aspetto();
    a.font('Helv', nomeFont);
    if (sfondo != null) a.op('${sfondo.riempimento} 0 0 ${_n(w)} ${_n(h)} re f');
    if (bordo != null) a.op('${bordo.tratto} ${_n(spessoreBordo)} w ${_n(spessoreBordo / 2)} ${_n(spessoreBordo / 2)} ${_n(w - spessoreBordo)} ${_n(h - spessoreBordo)} re S');
    const margine = 2.0;
    final righe = righeStandard(testo, nomeFont, dimensione, math.max(1, w - 2 * margine - (bordo != null ? 2 * spessoreBordo : 0)));
    final interlinea = dimensione * 1.18;
    a.op('/Tx BMC q 0 0 ${_n(w)} ${_n(h)} re W n BT /Helv ${_n(dimensione)} Tf ${colore.riempimento}');
    var y = h - margine - (bordo != null ? spessoreBordo : 0) - dimensione * 0.93;
    for (final r in righe) {
      final lr = larghezzaStandard(nomeFont, r, dimensione);
      final x = switch (allineamento) { 1 => (w - lr) / 2, 2 => w - margine - lr - (bordo != null ? spessoreBordo : 0), _ => margine + (bordo != null ? spessoreBordo : 0) };
      a.op('1 0 0 1 ${_n(x)} ${_n(y)} Tm ${stringaPdf(r)} Tj');
      y -= interlinea;
    }
    a.op('ET Q EMC');
    final matrice = _matriceRotazione(rot, w, h);
    final ap = _flusso(a, Rettangolo(0, 0, w, h), matrice: matrice);
    final da = '/Helv ${_n(dimensione)} Tf ${colore.riempimento}';
    final d = PdfDizionario({
      'Subtype': const PdfNome('FreeText'),
      'Rect': rett.comeArray(),
      'Contents': PdfStringa.testo(testo),
      'DA': PdfStringa.ascii(da),
      'Q': PdfNumero(allineamento),
      'AP': PdfDizionario({'N': ap}),
      'DS': PdfStringa.ascii('font: ${famiglia == 'Times' ? 'Times New Roman' : famiglia} ${_n(dimensione)}pt; color: #${(colore.argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}'),
      'Codex:Font': PdfStringa.ascii('$famiglia|${grassetto ? 1 : 0}|${corsivo ? 1 : 0}'),
    });
    if (rot != 0) d['Rotate'] = PdfNumero(rot);
    d['C'] = (bordo ?? sfondo) != null ? (bordo ?? sfondo)!.array : PdfArray();
    d['BS'] = PdfDizionario({'W': PdfNumero.reale(bordo != null ? spessoreBordo : 0)});
    if (sfondo != null) d['IC'] = sfondo.array;
    if (autore != null && autore.isNotEmpty) d['T'] = PdfStringa.testo(autore);
    d['Subj'] = PdfStringa.testo(tipoIntento == 'FreeTextTypewriter' ? 'Testo' : nomeTipo('FreeText'));
    if (tipoIntento != 'FreeText') d['IT'] = PdfNome(tipoIntento);
    return _aggiungiAPagina(p, d);
  }

  /// Rotazione dell'aspetto perché appaia diritto su una pagina ruotata di [rot] gradi.
  Matrice? _matriceRotazione(int rot, double w, double h) {
    switch (rot) {
      case 90:
        return Matrice(0, 1, -1, 0, h, 0);
      case 180:
        return Matrice(-1, 0, 0, -1, w, h);
      case 270:
        return Matrice(0, -1, 1, 0, 0, w);
    }
    return null;
  }

  /// Nota adesiva (icona con commento).
  PdfRif aggiungiNota(int pagina, double x, double y, String testo, {Colore colore = Colore.giallo, String icona = 'Comment', String? autore}) {
    final p = pagine()[pagina];
    const lato = 20.0;
    final r = Rettangolo(x, y - lato, x + lato, y);
    final a = _Aspetto();
    // fumetto con tre righe
    a.op('${colore.riempimento} 0 0 0 RG 0.6 w');
    a.op('1.5 5 m 1.5 18.5 l 18.5 18.5 l 18.5 5 l 9 5 l 5 1.5 l 5.5 5 l h B');
    a.op('0 0 0 RG 0.9 w 4 14.5 m 16 14.5 l S 4 11.5 m 16 11.5 l S 4 8.5 m 12 8.5 l S');
    final ap = _flusso(a, const Rettangolo(0, 0, lato, lato));
    final d = PdfDizionario({
      'Subtype': const PdfNome('Text'),
      'Rect': r.comeArray(),
      'Contents': PdfStringa.testo(testo),
      'Name': PdfNome(icona),
      'C': colore.array,
      'F': const PdfNumero(4 | 8 | 16), // stampa, senza zoom, senza rotazione
      'AP': PdfDizionario({'N': ap}),
      'Subj': PdfStringa.testo('Nota'),
    });
    if (autore != null && autore.isNotEmpty) d['T'] = PdfStringa.testo(autore);
    return _aggiungiAPagina(p, d);
  }

  /// Risposta a un commento (una nota collegata con /IRT).
  PdfRif rispondi(Annotazione a, String testo, {String? autore}) {
    final p = pagine()[a.pagina];
    final r = a.rettangolo;
    final d = PdfDizionario({
      'Subtype': const PdfNome('Text'),
      'Rect': Rettangolo(r.x0, r.y1 - 20, r.x0 + 20, r.y1).comeArray(),
      'Contents': PdfStringa.testo(testo),
      'IRT': a.rif,
      'RT': const PdfNome('R'),
      'F': const PdfNumero(4 | 2 | 8 | 16), // nascosta: compare solo nell'elenco dei commenti
      'Subj': PdfStringa.testo('Risposta'),
    });
    if (autore != null && autore.isNotEmpty) d['T'] = PdfStringa.testo(autore);
    return _aggiungiAPagina(p, d);
  }

  /// Stato di revisione di un commento (come in Acrobat: Accettato, Rifiutato, Annullato, Completato, Nessuno).
  PdfRif impostaStato(Annotazione a, String stato, {String? autore}) {
    final p = pagine()[a.pagina];
    final r = a.rettangolo;
    final d = PdfDizionario({
      'Subtype': const PdfNome('Text'),
      'Rect': Rettangolo(r.x0, r.y1 - 20, r.x0 + 20, r.y1).comeArray(),
      'Contents': PdfStringa.testo(stato),
      'IRT': a.rif,
      'State': PdfStringa.testo(stato),
      'StateModel': PdfStringa.ascii('Review'),
      'F': const PdfNumero(4 | 2 | 8 | 16),
    });
    if (autore != null && autore.isNotEmpty) d['T'] = PdfStringa.testo(autore);
    return _aggiungiAPagina(p, d);
  }

  /// Timbro di testo (APPROVATO, BOZZA, RISERVATO…) con bordo arrotondato; facoltativamente con data e nome.
  PdfRif aggiungiTimbro(int pagina, Rettangolo rett, String testo, {Colore colore = Colore.rosso, String? sottotitolo, String? autore}) {
    final p = pagine()[pagina];
    final rot = p.rotazione;
    final w = rot % 180 == 0 ? rett.larghezza : rett.altezza;
    final h = rot % 180 == 0 ? rett.altezza : rett.larghezza;
    final a = _Aspetto();
    a.font('HB', 'Helvetica-Bold');
    a.font('H', 'Helvetica');
    final sp = math.max(1.5, h / 18);
    a.trasparenza(0.85);
    final raggio = math.min(h / 4, 8.0);
    a.op('${colore.tratto} ${_n(sp)} w');
    a.op(_rettangoloArrotondato(sp, sp, w - 2 * sp, h - 2 * sp, raggio));
    a.op('S');
    final principale = testo.toUpperCase();
    final spazioTesto = sottotitolo == null ? h * 0.58 : h * 0.42;
    var dim = spazioTesto;
    final lt = larghezzaStandard('Helvetica-Bold', principale, dim);
    if (lt > w * 0.86) dim = dim * (w * 0.86) / lt;
    final x = (w - larghezzaStandard('Helvetica-Bold', principale, dim)) / 2;
    final y = sottotitolo == null ? (h - dim * 0.72) / 2 : h * 0.47;
    a.op('BT /HB ${_n(dim)} Tf ${colore.riempimento} ${_n(x)} ${_n(y)} Td ${stringaPdf(principale)} Tj ET');
    if (sottotitolo != null) {
      var ds = h * 0.2;
      final ls = larghezzaStandard('Helvetica', sottotitolo, ds);
      if (ls > w * 0.9) ds = ds * (w * 0.9) / ls;
      final xs = (w - larghezzaStandard('Helvetica', sottotitolo, ds)) / 2;
      a.op('BT /H ${_n(ds)} Tf ${colore.riempimento} ${_n(xs)} ${_n(h * 0.18)} Td ${stringaPdf(sottotitolo)} Tj ET');
    }
    final ap = _flusso(a, Rettangolo(0, 0, w, h), matrice: _matriceRotazione(rot, w, h));
    final d = PdfDizionario({
      'Subtype': const PdfNome('Stamp'),
      'Rect': rett.comeArray(),
      'Name': PdfNome(_nomeTimbro(testo)),
      'Contents': PdfStringa.testo(sottotitolo == null ? testo : '$testo – $sottotitolo'),
      'C': colore.array,
      'AP': PdfDizionario({'N': ap}),
      'Subj': PdfStringa.testo('Timbro'),
    });
    if (autore != null && autore.isNotEmpty) d['T'] = PdfStringa.testo(autore);
    return _aggiungiAPagina(p, d);
  }

  String _nomeTimbro(String t) => const {
        'APPROVATO': 'Approved',
        'BOZZA': 'Draft',
        'RISERVATO': 'Confidential',
        'DEFINITIVO': 'Final',
        'SPERIMENTALE': 'Experimental',
        'SCADUTO': 'Expired',
        'NON APPROVATO': 'NotApproved',
        'PER INFORMAZIONE': 'ForComment',
        'VISTO': 'AsIs',
      }[t.toUpperCase()] ??
      'Codex';

  String _rettangoloArrotondato(double x, double y, double w, double h, double r) {
    const k = 0.5523;
    return '${_n(x + r)} ${_n(y)} m ${_n(x + w - r)} ${_n(y)} l '
        '${_n(x + w - r + r * k)} ${_n(y)} ${_n(x + w)} ${_n(y + r - r * k)} ${_n(x + w)} ${_n(y + r)} c '
        '${_n(x + w)} ${_n(y + h - r)} l '
        '${_n(x + w)} ${_n(y + h - r + r * k)} ${_n(x + w - r + r * k)} ${_n(y + h)} ${_n(x + w - r)} ${_n(y + h)} c '
        '${_n(x + r)} ${_n(y + h)} l '
        '${_n(x + r - r * k)} ${_n(y + h)} ${_n(x)} ${_n(y + h - r + r * k)} ${_n(x)} ${_n(y + h - r)} c '
        '${_n(x)} ${_n(y + r)} l '
        '${_n(x)} ${_n(y + r - r * k)} ${_n(x + r - r * k)} ${_n(y)} ${_n(x + r)} ${_n(y)} c h';
  }

  /// Timbro con un'immagine (firma, logo): [immagine] è un XObject immagine già aggiunto al documento.
  PdfRif aggiungiTimbroImmagine(int pagina, Rettangolo rett, PdfRif immagine, {String? testo, String? autore, String soggetto = 'Firma'}) {
    final p = pagine()[pagina];
    final rot = p.rotazione;
    final w = rot % 180 == 0 ? rett.larghezza : rett.altezza;
    final h = rot % 180 == 0 ? rett.altezza : rett.larghezza;
    final a = _Aspetto();
    a.risorse['XObject'] = PdfDizionario({'Im0': immagine});
    a.op('q ${_n(w)} 0 0 ${_n(h)} 0 0 cm /Im0 Do Q');
    final ap = _flusso(a, Rettangolo(0, 0, w, h), matrice: _matriceRotazione(rot, w, h));
    final d = PdfDizionario({
      'Subtype': const PdfNome('Stamp'),
      'Rect': rett.comeArray(),
      'Name': const PdfNome('Codex'),
      'AP': PdfDizionario({'N': ap}),
      'Subj': PdfStringa.testo(soggetto),
    });
    if (testo != null) d['Contents'] = PdfStringa.testo(testo);
    if (autore != null && autore.isNotEmpty) d['T'] = PdfStringa.testo(autore);
    return _aggiungiAPagina(p, d);
  }

  /// Firma o disegno vettoriale come timbro: i tratti (in coordinate 0..1 del riquadro, y verso il basso) restano vettoriali.
  PdfRif aggiungiTimbroTratti(int pagina, Rettangolo rett, List<List<(double, double)>> tratti,
      {Colore colore = Colore.nero, double spessore = 1.6, String? autore, String soggetto = 'Firma'}) {
    final p = pagine()[pagina];
    final rot = p.rotazione;
    final w = rot % 180 == 0 ? rett.larghezza : rett.altezza;
    final h = rot % 180 == 0 ? rett.altezza : rett.larghezza;
    final a = _Aspetto();
    a.op('${colore.tratto} ${_n(spessore)} w 1 J 1 j');
    for (final t in tratti) {
      if (t.isEmpty) continue;
      a.op(percorsoLevigato([for (final (x, y) in t) (x * w, (1 - y) * h)]));
    }
    final ap = _flusso(a, Rettangolo(0, 0, w, h), matrice: _matriceRotazione(rot, w, h));
    final d = PdfDizionario({
      'Subtype': const PdfNome('Stamp'),
      'Rect': rett.comeArray(),
      'Name': const PdfNome('Codex'),
      'C': colore.array,
      'AP': PdfDizionario({'N': ap}),
      'Subj': PdfStringa.testo(soggetto),
    });
    if (autore != null && autore.isNotEmpty) d['T'] = PdfStringa.testo(autore);
    return _aggiungiAPagina(p, d);
  }

  /// File allegato come commento (icona a graffetta).
  PdfRif aggiungiAllegato(int pagina, double x, double y, String nomeFile, Uint8List dati, {String? descrizione, String? autore}) {
    final p = pagine()[pagina];
    final emb = aggiungi(nuovoStream(dati, diz: PdfDizionario({
      'Type': const PdfNome('EmbeddedFile'),
      'Params': PdfDizionario({'Size': PdfNumero(dati.length), 'ModDate': PdfStringa.ascii(dataPdf(DateTime.now()))}),
    })));
    final fs = PdfDizionario({
      'Type': const PdfNome('Filespec'),
      'F': PdfStringa.testo(nomeFile),
      'UF': PdfStringa.testo(nomeFile),
      'EF': PdfDizionario({'F': emb}),
      if (descrizione != null) 'Desc': PdfStringa.testo(descrizione),
    });
    final a = _Aspetto();
    a.op('0.2 0.2 0.2 RG 1.2 w 1 J 1 j');
    a.op('11 4 m 11 15 l 11 17.5 9.5 18.5 8 18.5 c 6.5 18.5 5 17.5 5 15 c 5 6 l 5 3 7 1.5 9 1.5 c 11 1.5 13 3 13 6 c 13 14 l S');
    final r = Rettangolo(x, y - 20, x + 18, y);
    final d = PdfDizionario({
      'Subtype': const PdfNome('FileAttachment'),
      'Rect': r.comeArray(),
      'FS': aggiungi(fs),
      'Name': const PdfNome('Paperclip'),
      'Contents': PdfStringa.testo(descrizione ?? nomeFile),
      'C': const Colore(0.2, 0.2, 0.2).array,
      'F': const PdfNumero(4 | 8 | 16),
      'AP': PdfDizionario({'N': _flusso(a, const Rettangolo(0, 0, 18, 20))}),
      'Subj': PdfStringa.testo('File allegato'),
    });
    if (autore != null && autore.isNotEmpty) d['T'] = PdfStringa.testo(autore);
    return _aggiungiAPagina(p, d);
  }

  /// Dati del file allegato a un'annotazione FileAttachment (nome, byte).
  (String, Uint8List)? datiAllegato(Annotazione a) {
    final fs = dizionario(a.d['FS']);
    if (fs == null) return null;
    final nome = risolvi(fs['UF'] ?? fs['F']);
    final ef = dizionario(fs['EF']);
    final s = risolvi(ef?['F'] ?? ef?['UF']);
    if (s is! PdfStream) return null;
    return (nome is PdfStringa ? nome.testo : 'allegato', datiStream(s));
  }

  void eliminaAnnotazione(Annotazione a) {
    final p = pagine()[a.pagina];
    final annots = array(p.diz['Annots']);
    if (annots == null) return;
    // anche le risposte e il popup collegati
    final via = <int>{a.rif.numero};
    final pop = a.d['Popup'];
    if (pop is PdfRif) via.add(pop.numero);
    for (final e in annots.elementi) {
      final d = dizionario(e);
      final irt = d?['IRT'];
      if (e is PdfRif && irt is PdfRif && via.contains(irt.numero)) via.add(e.numero);
    }
    final restano = annots.elementi.where((e) => !(e is PdfRif && via.contains(e.numero))).toList();
    p.modifica((d) => d['Annots'] = PdfArray(restano));
    for (final n in via) {
      elimina(PdfRif(n, 0));
    }
  }

  /// Cambia il testo (Contents) di un commento; per le caselle di testo ridisegna anche l'aspetto.
  void modificaContenuto(Annotazione a, String testo) {
    final d = a.d.copia();
    d['Contents'] = PdfStringa.testo(testo);
    d['M'] = PdfStringa.ascii(dataPdf(DateTime.now()));
    imposta(a.rif, d);
  }

  /// Sposta un'annotazione di (dx, dy) punti: si spostano il riquadro e i punti che la descrivono.
  void spostaAnnotazione(Annotazione a, double dx, double dy) {
    final d = a.d.copia();
    final r = a.rettangolo;
    d['Rect'] = Rettangolo(r.x0 + dx, r.y0 + dy, r.x1 + dx, r.y1 + dy).comeArray();
    PdfArray sposta(PdfArray v) => PdfArray([for (var i = 0; i < v.length; i++) PdfNumero.reale((risolvi(v[i]).reale ?? 0) + (i.isEven ? dx : dy))]);
    for (final k in ['QuadPoints', 'Vertices', 'L', 'CL']) {
      final v = array(d[k]);
      if (v != null) d[k] = sposta(v);
    }
    final ink = array(d['InkList']);
    if (ink != null) d['InkList'] = PdfArray([for (final t in ink.elementi) sposta(array(t) ?? PdfArray())]);
    // l'aspetto segue il nuovo Rect da solo: il lettore adatta sempre il BBox dell'aspetto al Rect (§12.5.5)
    d['M'] = PdfStringa.ascii(dataPdf(DateTime.now()));
    imposta(a.rif, d);
  }

  /// Nasconde o mostra (flag Hidden).
  void nascondiAnnotazione(Annotazione a, bool nascosta) {
    final d = a.d.copia();
    final f = a.flag;
    d['F'] = PdfNumero(nascosta ? f | 2 : f & ~2);
    imposta(a.rif, d);
  }
}

/// Percorso PDF levigato per una sequenza di punti (curve di Bézier tra i punti medi).
String percorsoLevigato(List<(double, double)> t) {
  final b = StringBuffer();
  if (t.length == 1) {
    final (x, y) = t.first;
    return '${_n(x)} ${_n(y)} m ${_n(x + 0.01)} ${_n(y)} l S';
  }
  b.write('${_n(t[0].$1)} ${_n(t[0].$2)} m ');
  if (t.length == 2) {
    b.write('${_n(t[1].$1)} ${_n(t[1].$2)} l S');
    return b.toString();
  }
  for (var i = 1; i < t.length - 1; i++) {
    final (x0, y0) = t[i];
    final (x1, y1) = t[i + 1];
    final mx = (x0 + x1) / 2, my = (y0 + y1) / 2;
    final (px, py) = t[i - 1];
    final sx = i == 1 ? px : (px + x0) / 2, sy = i == 1 ? py : (py + y0) / 2;
    // quadratica (s → controllo (x0,y0) → m) espressa come cubica
    final c1x = sx + 2 / 3 * (x0 - sx), c1y = sy + 2 / 3 * (y0 - sy);
    final c2x = mx + 2 / 3 * (x0 - mx), c2y = my + 2 / 3 * (y0 - my);
    b.write('${_n(c1x)} ${_n(c1y)} ${_n(c2x)} ${_n(c2y)} ${_n(mx)} ${_n(my)} c ');
  }
  b.write('${_n(t.last.$1)} ${_n(t.last.$2)} l S');
  return b.toString();
}

/// Quadrilateri (formato QuadPoints) dai quadrilateri del testo selezionato (p0..p3 come in GlifoTesto).
List<double> quadDaPunti(double x0, double y0, double x1, double y1, double x2, double y2, double x3, double y3) =>
    // p0 basso-sin, p1 basso-des, p2 alto-des, p3 alto-sin → alto-sin, alto-des, basso-sin, basso-des
    [x3, y3, x2, y2, x0, y0, x1, y1];

// Serve al modulo dei contenuti per evitare un import circolare.
List<Operazione> operazioniAspetto(Uint8List d) => leggiContenuto(d);
