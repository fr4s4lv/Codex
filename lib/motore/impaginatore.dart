// Impaginatore: trasforma testo formattato (paragrafi, titoli, elenchi, tabelle, immagini)
// in pagine PDF. Lo usano la creazione di PDF da testo, Markdown, HTML, RTF e Word.

import 'dart:math' as math;
import 'dart:typed_data';

import 'annotazioni.dart' show Colore;
import 'documento.dart';
import 'font/testo_standard.dart';
import 'immagini.dart';
import 'oggetti.dart';
import 'pagine.dart';
import 'scrittore.dart';

class Segmento {
  final String testo;
  final bool grassetto, corsivo, sottolineato, barrato;
  final double? dimensione;
  final Colore? colore;
  final String? famiglia;
  final String? collegamento;
  final bool apice, pedice;
  const Segmento(this.testo,
      {this.grassetto = false,
      this.corsivo = false,
      this.sottolineato = false,
      this.barrato = false,
      this.dimensione,
      this.colore,
      this.famiglia,
      this.collegamento,
      this.apice = false,
      this.pedice = false});

  Segmento conTesto(String t) => Segmento(t,
      grassetto: grassetto,
      corsivo: corsivo,
      sottolineato: sottolineato,
      barrato: barrato,
      dimensione: dimensione,
      colore: colore,
      famiglia: famiglia,
      collegamento: collegamento,
      apice: apice,
      pedice: pedice);
}

enum Allineamento { sinistra, centro, destra, giustificato }

abstract class Blocco {}

class Paragrafo extends Blocco {
  final List<Segmento> segmenti;
  final Allineamento allineamento;

  /// 0 = testo normale, 1–6 = titoli.
  final int titolo;

  /// Elenco: null = nessuno; '•' o '1.' ecc. è il segno da mostrare.
  final String? segno;
  final int livello;
  final bool citazione, codice;
  final double spazioPrima, spazioDopo;
  final double? interlinea;
  final double rientroPrimaRiga;
  Paragrafo(this.segmenti,
      {this.allineamento = Allineamento.sinistra,
      this.titolo = 0,
      this.segno,
      this.livello = 0,
      this.citazione = false,
      this.codice = false,
      this.spazioPrima = -1,
      this.spazioDopo = -1,
      this.interlinea,
      this.rientroPrimaRiga = 0});

  String get testo => segmenti.map((s) => s.testo).join();
}

class BloccoImmagine extends Blocco {
  final Uint8List? dati;

  /// Pixel RGBA già decodificati (per i formati che il motore non legge da solo).
  final (int, int, Uint8List)? rgba;
  final double? larghezzaPunti;
  final Allineamento allineamento;
  BloccoImmagine({this.dati, this.rgba, this.larghezzaPunti, this.allineamento = Allineamento.centro});
}

class Tabella extends Blocco {
  final List<List<List<Paragrafo>>> righe; // righe → celle → paragrafi
  final bool intestazione;
  final List<double>? larghezze; // frazioni
  Tabella(this.righe, {this.intestazione = false, this.larghezze});
}

class InterruzionePagina extends Blocco {}

class LineaOrizzontale extends Blocco {}

class ImpostazioniPagina {
  final double larghezza, altezza;
  final double margineSu, margineGiu, margineSinistro, margineDestro;
  final String famiglia;
  final double dimensione;
  final double interlinea;
  final bool numeriPagina;
  final String? intestazione;
  const ImpostazioniPagina({
    this.larghezza = 595.28,
    this.altezza = 841.89,
    this.margineSu = 64,
    this.margineGiu = 64,
    this.margineSinistro = 64,
    this.margineDestro = 64,
    this.famiglia = 'Times',
    this.dimensione = 11.5,
    this.interlinea = 1.35,
    this.numeriPagina = false,
    this.intestazione,
  });
}

class _Parola {
  final String testo;
  final String font;
  final double dimensione;
  final Colore colore;
  final bool sottolineato, barrato;
  final String? collegamento;
  final double alzata;
  final double larghezza;
  final bool spazioDopo;
  _Parola(this.testo, this.font, this.dimensione, this.colore, this.sottolineato, this.barrato, this.collegamento, this.alzata, this.larghezza, this.spazioDopo);
}

class _RigaComposta {
  final List<_Parola> parole;
  final double altezza, ascesa;
  _RigaComposta(this.parole, this.altezza, this.ascesa);
}

/// Crea pagine a partire dai blocchi.
class Impaginatore {
  final PdfDocumento doc;
  final ImpostazioniPagina imp;
  Impaginatore(this.doc, [this.imp = const ImpostazioniPagina()]);

  late PdfPagina _pagina;
  StringBuffer _c = StringBuffer();
  final Map<String, String> _fontUsati = {}; // nome PostScript → nome risorsa
  final Map<int, String> _immaginiUsate = {};
  final List<(Rettangolo, String)> _collegamenti = [];
  double _y = 0;
  int _numero = 0;
  final List<PdfPagina> create = [];

  double get _larghezzaUtile => imp.larghezza - imp.margineSinistro - imp.margineDestro;

  void _nuovaPagina() {
    if (create.isNotEmpty) _chiudiPagina();
    _pagina = doc.inserisciPaginaVuota(doc.pagine().length, larghezza: imp.larghezza, altezza: imp.altezza);
    create.add(_pagina);
    _c = StringBuffer();
    _fontUsati.clear();
    _immaginiUsate.clear();
    _collegamenti.clear();
    _numero++;
    _y = imp.altezza - imp.margineSu;
  }

  String _risorsaFont(String nome) {
    return _fontUsati.putIfAbsent(nome, () => 'F${_fontUsati.length + 1}');
  }

  void _chiudiPagina() {
    if (imp.numeriPagina) {
      final t = '$_numero';
      final f = _risorsaFont('Helvetica');
      final w = larghezzaStandard('Helvetica', t, 9);
      _c.writeln('BT /$f 9 Tf 0.35 g ${formatoNumero((imp.larghezza - w) / 2)} ${formatoNumero(imp.margineGiu / 2)} Td ${stringaPdf(t)} Tj ET');
    }
    if (imp.intestazione != null) {
      final f = _risorsaFont('Helvetica');
      _c.writeln('BT /$f 8.5 Tf 0.45 g ${formatoNumero(imp.margineSinistro)} ${formatoNumero(imp.altezza - imp.margineSu / 2)} Td ${stringaPdf(imp.intestazione!)} Tj ET');
    }
    final fonts = PdfDizionario();
    _fontUsati.forEach((nome, ris) {
      fonts[ris] = PdfDizionario({
        'Type': const PdfNome('Font'),
        'Subtype': const PdfNome('Type1'),
        'BaseFont': PdfNome(nome),
        'Encoding': const PdfNome('WinAnsiEncoding'),
      });
    });
    final xo = PdfDizionario();
    _immaginiUsate.forEach((num, ris) => xo[ris] = PdfRif(num));
    final risorse = PdfDizionario({'Font': fonts, if (xo.voci.isNotEmpty) 'XObject': xo});
    _pagina.modifica((d) => d['Resources'] = risorse);
    _pagina.impostaContenuto(Uint8List.fromList(_c.toString().codeUnits));
    if (_collegamenti.isNotEmpty) {
      final annots = <PdfOggetto>[];
      for (final (r, uri) in _collegamenti) {
        annots.add(doc.aggiungi(PdfDizionario({
          'Type': const PdfNome('Annot'),
          'Subtype': const PdfNome('Link'),
          'Rect': r.comeArray(),
          'Border': PdfArray.numeri([0, 0, 0]),
          'A': PdfDizionario({'S': const PdfNome('URI'), 'URI': PdfStringa.ascii(uri)}),
        })));
      }
      _pagina.modifica((d) => d['Annots'] = PdfArray(annots));
    }
  }

  /// Impagina i blocchi in pagine nuove, aggiunte in fondo al documento.
  List<PdfPagina> impagina(List<Blocco> blocchi) {
    _nuovaPagina();
    for (final b in blocchi) {
      if (b is Paragrafo) {
        _paragrafo(b, imp.margineSinistro, _larghezzaUtile);
      } else if (b is BloccoImmagine) {
        _immagine(b);
      } else if (b is Tabella) {
        _tabella(b);
      } else if (b is InterruzionePagina) {
        _nuovaPagina();
      } else if (b is LineaOrizzontale) {
        _spazio(8);
        _c.writeln('0.6 G 0.6 w ${formatoNumero(imp.margineSinistro)} ${formatoNumero(_y)} m ${formatoNumero(imp.larghezza - imp.margineDestro)} ${formatoNumero(_y)} l S');
        _y -= 10;
      }
    }
    _chiudiPagina();
    return create;
  }

  void _spazio(double h) {
    if (_y - h < imp.margineGiu) {
      _nuovaPagina();
    } else {
      _y -= h;
    }
  }

  double _dimTitolo(int t) => imp.dimensione * const [1, 2.0, 1.6, 1.35, 1.18, 1.05, 1.0][t.clamp(0, 6)];

  List<_RigaComposta> _componi(Paragrafo p, double larghezza) {
    final base = p.titolo > 0 ? _dimTitolo(p.titolo) : (p.codice ? imp.dimensione * 0.9 : imp.dimensione);
    final parole = <_Parola>[];
    for (final s in p.segmenti) {
      final fam = p.codice ? 'Courier' : (s.famiglia ?? (p.titolo > 0 ? 'Helvetica' : imp.famiglia));
      final font = nomeStandard(fam, grassetto: s.grassetto || p.titolo > 0, corsivo: s.corsivo || p.citazione);
      var dim = s.dimensione ?? base;
      var alzata = 0.0;
      if (s.apice) {
        dim *= 0.65;
        alzata = base * 0.35;
      } else if (s.pedice) {
        dim *= 0.65;
        alzata = -base * 0.15;
      }
      final colore = s.colore ?? (s.collegamento != null ? Colore.blu : Colore.nero);
      // a capo forzati e parole
      final pezzi = s.testo.split('\n');
      for (var k = 0; k < pezzi.length; k++) {
        if (k > 0) parole.add(_Parola('\n', font, dim, colore, false, false, null, 0, 0, false));
        final re = RegExp(r'(\S+)(\s*)');
        for (final m in re.allMatches(pezzi[k])) {
          final t = m.group(1)!;
          parole.add(_Parola(t, font, dim, colore, s.sottolineato || s.collegamento != null, s.barrato, s.collegamento, alzata,
              larghezzaStandard(font, t, dim), m.group(2)!.isNotEmpty));
        }
        if (pezzi[k].startsWith(RegExp(r'\s')) && parole.isNotEmpty && k == 0) {
          // spazio iniziale del segmento: appartiene alla parola precedente
          final i = parole.length - (re.allMatches(pezzi[k]).length) - 1;
          if (i >= 0 && parole[i].testo != '\n') {
            final q = parole[i];
            parole[i] = _Parola(q.testo, q.font, q.dimensione, q.colore, q.sottolineato, q.barrato, q.collegamento, q.alzata, q.larghezza, true);
          }
        }
      }
    }
    final righe = <_RigaComposta>[];
    var corrente = <_Parola>[];
    var w = 0.0;
    var primaRiga = true;
    void chiudi() {
      var dim = base;
      for (final q in corrente) {
        dim = math.max(dim, q.dimensione);
      }
      final inter = p.interlinea ?? (p.titolo > 0 ? 1.2 : imp.interlinea);
      righe.add(_RigaComposta(corrente, dim * inter, dim * 0.8));
      corrente = <_Parola>[];
      w = 0;
      primaRiga = false;
    }

    for (final q in parole) {
      if (q.testo == '\n') {
        chiudi();
        continue;
      }
      final disponibile = larghezza - (primaRiga ? p.rientroPrimaRiga : 0);
      final spazio = corrente.isEmpty ? 0.0 : (corrente.last.spazioDopo ? larghezzaStandard(corrente.last.font, ' ', corrente.last.dimensione) : 0.0);
      if (corrente.isNotEmpty && w + spazio + q.larghezza > disponibile) {
        chiudi();
        w = q.larghezza;
        corrente.add(q);
      } else {
        w += spazio + q.larghezza;
        corrente.add(q);
      }
    }
    if (corrente.isNotEmpty || righe.isEmpty) chiudi();
    return righe;
  }

  void _paragrafo(Paragrafo p, double x0, double larghezza, {bool inCella = false}) {
    final rientro = p.livello * 18.0 + (p.segno != null ? 18 : 0) + (p.citazione ? 18 : 0);
    final lx = x0 + rientro;
    final lw = larghezza - rientro - (p.citazione ? 12 : 0);
    final righe = _componi(p, lw);
    final prima = p.spazioPrima >= 0 ? p.spazioPrima : (p.titolo > 0 ? imp.dimensione * (p.titolo <= 2 ? 1.2 : 0.9) : 0.0);
    final dopo = p.spazioDopo >= 0 ? p.spazioDopo : (p.titolo > 0 ? imp.dimensione * 0.5 : (p.segno != null ? imp.dimensione * 0.2 : imp.dimensione * 0.6));
    if (!inCella && prima > 0 && _y < imp.altezza - imp.margineSu - 1) _spazio(prima);
    // i titoli non restano soli in fondo alla pagina
    if (!inCella && p.titolo > 0 && righe.isNotEmpty && _y - righe.first.altezza * 3 < imp.margineGiu) _nuovaPagina();
    final inizioY = _y;
    for (var i = 0; i < righe.length; i++) {
      final r = righe[i];
      if (!inCella && _y - r.altezza < imp.margineGiu) _nuovaPagina();
      final base = _y - r.ascesa - (r.altezza - r.ascesa / 0.8) * 0.3;
      if (i == 0 && p.segno != null) {
        final f = nomeStandard(imp.famiglia);
        final fr = _risorsaFont(f);
        final sw = larghezzaStandard(f, p.segno!, imp.dimensione);
        _c.writeln('BT /$fr ${formatoNumero(imp.dimensione)} Tf 0 g ${formatoNumero(lx - 6 - sw)} ${formatoNumero(base)} Td ${stringaPdf(p.segno!)} Tj ET');
      }
      final rx = lx + (i == 0 ? p.rientroPrimaRiga : 0);
      final rw = lw - (i == 0 ? p.rientroPrimaRiga : 0);
      _riga(r, rx, base, rw, p.allineamento, ultima: i == righe.length - 1);
      _y -= r.altezza;
    }
    if (p.citazione && !inCella) {
      _c.writeln('0.75 G 2 w ${formatoNumero(x0 + 6)} ${formatoNumero(inizioY)} m ${formatoNumero(x0 + 6)} ${formatoNumero(math.max(_y, imp.margineGiu))} l S');
    }
    if (!inCella && dopo > 0) _spazio(dopo);
  }

  void _riga(_RigaComposta r, double x, double base, double larghezza, Allineamento al, {required bool ultima}) {
    if (r.parole.isEmpty) return;
    var totale = 0.0;
    var spazi = 0;
    for (var i = 0; i < r.parole.length; i++) {
      totale += r.parole[i].larghezza;
      if (i < r.parole.length - 1 && r.parole[i].spazioDopo) {
        totale += larghezzaStandard(r.parole[i].font, ' ', r.parole[i].dimensione);
        spazi++;
      }
    }
    var cx = x;
    var extra = 0.0;
    switch (al) {
      case Allineamento.centro:
        cx = x + (larghezza - totale) / 2;
      case Allineamento.destra:
        cx = x + larghezza - totale;
      case Allineamento.giustificato:
        if (!ultima && spazi > 0) extra = (larghezza - totale) / spazi;
      case Allineamento.sinistra:
        break;
    }
    for (var i = 0; i < r.parole.length; i++) {
      final q = r.parole[i];
      final fr = _risorsaFont(q.font);
      final y = base + q.alzata;
      _c.writeln('BT /$fr ${formatoNumero(q.dimensione)} Tf ${q.colore.riempimento} ${formatoNumero(cx)} ${formatoNumero(y)} Td ${stringaPdf(q.testo)} Tj ET');
      var fine = cx + q.larghezza;
      final spazio = i < r.parole.length - 1 && q.spazioDopo ? larghezzaStandard(q.font, ' ', q.dimensione) + extra : 0.0;
      // sottolineatura e barrato continuano sotto lo spazio se anche la parola dopo li ha
      final prossima = i + 1 < r.parole.length ? r.parole[i + 1] : null;
      if (q.sottolineato) {
        final e = prossima != null && prossima.sottolineato ? fine + spazio : fine;
        _c.writeln('${q.colore.tratto} ${formatoNumero(q.dimensione / 16)} w ${formatoNumero(cx)} ${formatoNumero(y - q.dimensione * 0.12)} m ${formatoNumero(e)} ${formatoNumero(y - q.dimensione * 0.12)} l S');
      }
      if (q.barrato) {
        final e = prossima != null && prossima.barrato ? fine + spazio : fine;
        _c.writeln('${q.colore.tratto} ${formatoNumero(q.dimensione / 16)} w ${formatoNumero(cx)} ${formatoNumero(y + q.dimensione * 0.28)} m ${formatoNumero(e)} ${formatoNumero(y + q.dimensione * 0.28)} l S');
      }
      if (q.collegamento != null) {
        _collegamenti.add((Rettangolo(cx, y - q.dimensione * 0.25, fine, y + q.dimensione * 0.8), q.collegamento!));
      }
      fine += spazio;
      cx = fine;
    }
  }

  void _immagine(BloccoImmagine b) {
    ImmaginePdf? im;
    if (b.dati != null) im = doc.immagineDaFile(b.dati!);
    if (im == null && b.rgba != null) im = doc.immagineRgba(b.rgba!.$1, b.rgba!.$2, b.rgba!.$3);
    if (im == null) return;
    var w = b.larghezzaPunti ?? math.min(_larghezzaUtile, im.larghezza * 0.75);
    w = math.min(w, _larghezzaUtile);
    var h = w / im.proporzione;
    final massima = imp.altezza - imp.margineSu - imp.margineGiu;
    if (h > massima) {
      h = massima;
      w = h * im.proporzione;
    }
    if (_y - h < imp.margineGiu) _nuovaPagina();
    final x = switch (b.allineamento) {
      Allineamento.centro => imp.margineSinistro + (_larghezzaUtile - w) / 2,
      Allineamento.destra => imp.larghezza - imp.margineDestro - w,
      _ => imp.margineSinistro,
    };
    final nome = _immaginiUsate.putIfAbsent(im.rif.numero, () => 'Im${_immaginiUsate.length + 1}');
    _c.writeln('q ${formatoNumero(w)} 0 0 ${formatoNumero(h)} ${formatoNumero(x)} ${formatoNumero(_y - h)} cm /$nome Do Q');
    _y -= h;
    _spazio(imp.dimensione * 0.6);
  }

  void _tabella(Tabella t) {
    if (t.righe.isEmpty) return;
    final colonne = t.righe.map((r) => r.length).reduce(math.max);
    if (colonne == 0) return;
    final frazioni = t.larghezze != null && t.larghezze!.length == colonne ? t.larghezze! : List.filled(colonne, 1.0 / colonne);
    final somma = frazioni.reduce((a, b) => a + b);
    final larghezze = [for (final f in frazioni) _larghezzaUtile * f / somma];
    const pad = 4.0;
    _spazio(4);
    for (var ri = 0; ri < t.righe.length; ri++) {
      final riga = t.righe[ri];
      // altezza della riga: la cella più alta
      var h = 0.0;
      final composte = <List<List<_RigaComposta>>>[];
      for (var ci = 0; ci < colonne; ci++) {
        final cella = ci < riga.length ? riga[ci] : <Paragrafo>[];
        final pc = [for (final p in cella) _componi(p, larghezze[ci] - 2 * pad)];
        composte.add(pc);
        var hc = 0.0;
        for (final righe in pc) {
          for (final r in righe) {
            hc += r.altezza;
          }
        }
        h = math.max(h, hc + 2 * pad);
      }
      if (_y - h < imp.margineGiu) _nuovaPagina();
      var x = imp.margineSinistro;
      final testa = t.intestazione && ri == 0;
      for (var ci = 0; ci < colonne; ci++) {
        if (testa) _c.writeln('0.92 g ${formatoNumero(x)} ${formatoNumero(_y - h)} ${formatoNumero(larghezze[ci])} ${formatoNumero(h)} re f');
        _c.writeln('0.55 G 0.5 w ${formatoNumero(x)} ${formatoNumero(_y - h)} ${formatoNumero(larghezze[ci])} ${formatoNumero(h)} re S');
        var y = _y - pad;
        final cella = ci < riga.length ? riga[ci] : <Paragrafo>[];
        for (var pi = 0; pi < composte[ci].length; pi++) {
          final righe = composte[ci][pi];
          for (var k = 0; k < righe.length; k++) {
            final r = righe[k];
            final base = y - r.ascesa - (r.altezza - r.ascesa / 0.8) * 0.3;
            _riga(r, x + pad, base, larghezze[ci] - 2 * pad, cella[pi].allineamento, ultima: k == righe.length - 1);
            y -= r.altezza;
          }
        }
        x += larghezze[ci];
      }
      _y -= h;
    }
    _spazio(imp.dimensione * 0.8);
  }
}

/// Paragrafi da testo semplice: ogni riga vuota separa i paragrafi.
List<Blocco> blocchiDaTesto(String testo, {bool monospaziato = false}) {
  final out = <Blocco>[];
  final righe = testo.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
  if (monospaziato) {
    for (final r in righe) {
      out.add(Paragrafo([Segmento(r.replaceAll('\t', '    '))], codice: true, spazioDopo: 0, interlinea: 1.2));
    }
    return out;
  }
  final buf = <String>[];
  void chiudi() {
    if (buf.isEmpty) return;
    out.add(Paragrafo([Segmento(buf.join('\n'))]));
    buf.clear();
  }

  for (final r in righe) {
    if (r.trim().isEmpty) {
      chiudi();
    } else if (r.contains('\f')) {
      chiudi();
      out.add(InterruzionePagina());
    } else {
      buf.add(r);
    }
  }
  chiudi();
  return out;
}

/// Pagina con un'immagine che la riempie (con margini), per "PDF da immagini" e scansioni.
PdfPagina paginaImmagine(PdfDocumento doc, ImmaginePdf im,
    {double? larghezza, double? altezza, double margine = 0, bool adatta = true}) {
  final w0 = larghezza ?? im.larghezza * 72 / 150;
  final h0 = altezza ?? im.altezza * 72 / 150;
  final p = doc.inserisciPaginaVuota(doc.pagine().length, larghezza: w0, altezza: h0);
  final ww = w0 - 2 * margine, hh = h0 - 2 * margine;
  var w = ww, h = ww / im.proporzione;
  if (h > hh) {
    h = hh;
    w = hh * im.proporzione;
  }
  final x = (w0 - w) / 2, y = (h0 - h) / 2;
  p.modifica((d) => d['Resources'] = PdfDizionario({'XObject': PdfDizionario({'Im1': im.rif})}));
  p.impostaContenuto(Uint8List.fromList('q ${formatoNumero(w)} 0 0 ${formatoNumero(h)} ${formatoNumero(x)} ${formatoNumero(y)} cm /Im1 Do Q'.codeUnits));
  return p;
}
