// Intestazioni e piè di pagina, numeri di pagina, numerazione Bates, filigrane, sfondi;
// collegamenti; segnalibri modificabili.
//
// Ciò che Codex aggiunge alle pagine è racchiuso in un contenuto marcato
// (/Artifact con /Subtype /Codex:…) così si può aggiornare o togliere in seguito.

import 'dart:math' as math;
import 'dart:typed_data';

import 'annotazioni.dart' show Colore;
import 'contenuto.dart';
import 'documento.dart';
import 'font/testo_standard.dart';
import 'oggetti.dart';
import 'pagine.dart';
import 'scrittore.dart';
import 'struttura.dart';

enum PosizioneTesto { sinistra, centro, destra }

class Intestazione {
  /// Testi delle sei posizioni: in alto e in basso, a sinistra, al centro, a destra.
  /// Segnaposto: <<n>> numero di pagina, <<N>> totale, <<data>> data di oggi, <<file>> nome del file, <<titolo>> titolo.
  final String sopraSinistra, sopraCentro, sopraDestra, sottoSinistra, sottoCentro, sottoDestra;
  final String famiglia;
  final double dimensione;
  final Colore colore;
  final double margineVerticale, margineOrizzontale;

  /// Prima pagina e intervallo (0 = tutte)
  final int daPagina, aPagina;
  final int numeroIniziale;
  const Intestazione({
    this.sopraSinistra = '',
    this.sopraCentro = '',
    this.sopraDestra = '',
    this.sottoSinistra = '',
    this.sottoCentro = '',
    this.sottoDestra = '',
    this.famiglia = 'Helvetica',
    this.dimensione = 9,
    this.colore = Colore.nero,
    this.margineVerticale = 28,
    this.margineOrizzontale = 36,
    this.daPagina = 0,
    this.aPagina = 0,
    this.numeroIniziale = 1,
  });
}

class Filigrana {
  final String? testo;
  final PdfRif? immagine;
  final double proporzioneImmagine;
  final String famiglia;
  final double dimensione; // 0 = adattata alla pagina
  final Colore colore;
  final double opacita;
  final double rotazione; // gradi
  final bool sotto; // dietro il contenuto
  final double scala; // per le immagini: frazione della larghezza della pagina
  const Filigrana({this.testo, this.immagine, this.proporzioneImmagine = 1, this.famiglia = 'Helvetica', this.dimensione = 0, this.colore = const Colore(0.75, 0.1, 0.1), this.opacita = 0.25, this.rotazione = 45, this.sotto = false, this.scala = 0.5});
}

String _n(double v) => formatoNumero(v);

extension Decorazioni on PdfDocumento {
  /// Matrice che porta dallo spazio "come si vede" (origine in basso a sinistra della pagina visualizzata) allo spazio della pagina.
  Matrice _vistaAPagina(PdfPagina p) {
    final c = p.cropBox;
    switch (p.rotazione) {
      case 90:
        return Matrice(0, 1, -1, 0, c.x1, c.y0).perNulla();
      case 180:
        return Matrice(-1, 0, 0, -1, c.x1, c.y1);
      case 270:
        return Matrice(0, -1, 1, 0, c.x0, c.y1);
      default:
        return Matrice(1, 0, 0, 1, c.x0, c.y0);
    }
  }

  void _aggiungiMarcato(PdfPagina p, String tipo, String contenuto, {bool sotto = false, PdfDizionario? risorse}) {
    if (risorse != null) {
      risorse.voci.forEach((cat, v) {
        if (v is PdfDizionario) {
          v.voci.forEach((nome, o) {
            final ris = p.risorse.copia();
            final d = dizionario(ris[cat])?.copia() ?? PdfDizionario();
            d[nome] = o;
            ris[cat] = d;
            p.modifica((x) => x['Resources'] = ris);
          });
        }
      });
    }
    final m = _vistaAPagina(p);
    final s = '/Artifact <</Type /Pagination /Subtype /Codex:$tipo>> BDC q ${m.comeOperandi().map((o) => _n((o as PdfNumero).comeReale)).join(' ')} cm\n$contenuto\nQ EMC\n';
    p.aggiungiContenuto(Uint8List.fromList(s.codeUnits), sotto: sotto);
  }

  /// Toglie da tutte le pagine (o da quelle indicate) gli elementi aggiunti da Codex del tipo dato.
  void togliDecorazioni(String tipo, {Iterable<int>? indici}) {
    final pg = pagine();
    for (final i in indici ?? List.generate(pg.length, (i) => i)) {
      final p = pg[i];
      final ops = p.operazioni();
      final out = <Operazione>[];
      var profondita = 0;
      var cancella = -1;
      for (final op in ops) {
        if (op.operatore == 'BDC' || op.operatore == 'BMC') {
          profondita++;
          final prop = op.operandi.length > 1 ? op.operandi[1] : null;
          if (cancella < 0 && prop is PdfDizionario && prop.nome('Subtype') == 'Codex:$tipo') {
            cancella = profondita;
            continue;
          }
        }
        if (op.operatore == 'EMC') {
          if (cancella == profondita) {
            cancella = -1;
            profondita--;
            continue;
          }
          profondita--;
        }
        if (cancella < 0) out.add(op);
      }
      if (out.length != ops.length) p.impostaOperazioni(out);
    }
  }

  bool haDecorazioni(String tipo) {
    for (final p in pagine()) {
      if (String.fromCharCodes(p.contenuto()).contains('/Codex:$tipo')) return true;
    }
    return false;
  }

  String _sostituisci(String t, int n, int totale, String file, String titolo) {
    final oggi = DateTime.now();
    String d2(int v) => v.toString().padLeft(2, '0');
    return t
        .replaceAll('<<n>>', '$n')
        .replaceAll('<<N>>', '$totale')
        .replaceAll('<<data>>', '${d2(oggi.day)}/${d2(oggi.month)}/${oggi.year}')
        .replaceAll('<<file>>', file)
        .replaceAll('<<titolo>>', titolo);
  }

  /// Intestazioni e piè di pagina (sostituiscono quelli messi prima da Codex).
  void aggiungiIntestazioni(Intestazione h, {String nomeFile = '', String tipo = 'Intestazione'}) {
    togliDecorazioni(tipo);
    final pg = pagine();
    final titolo = proprieta()['Title'] ?? nomeFile;
    final font = nomeStandard(h.famiglia);
    final totale = pg.length;
    final da = h.daPagina <= 0 ? 0 : h.daPagina - 1;
    final a = h.aPagina <= 0 ? totale - 1 : math.min(totale, h.aPagina) - 1;
    for (var i = da; i <= a; i++) {
      final p = pg[i];
      final w = p.larghezza, alt = p.altezza;
      final n = h.numeroIniziale + i - da;
      final b = StringBuffer('BT /CxH ${_n(h.dimensione)} Tf ${h.colore.riempimento}\n');
      void scrivi(String t, PosizioneTesto pos, double y) {
        if (t.isEmpty) return;
        final s = _sostituisci(t, n, totale, nomeFile, titolo);
        final lw = larghezzaStandard(font, s, h.dimensione);
        final x = switch (pos) { PosizioneTesto.sinistra => h.margineOrizzontale, PosizioneTesto.centro => (w - lw) / 2, PosizioneTesto.destra => w - h.margineOrizzontale - lw };
        b.write('1 0 0 1 ${_n(x)} ${_n(y)} Tm ${stringaPdf(s)} Tj\n');
      }

      final ySopra = alt - h.margineVerticale - h.dimensione * 0.75, ySotto = h.margineVerticale;
      scrivi(h.sopraSinistra, PosizioneTesto.sinistra, ySopra);
      scrivi(h.sopraCentro, PosizioneTesto.centro, ySopra);
      scrivi(h.sopraDestra, PosizioneTesto.destra, ySopra);
      scrivi(h.sottoSinistra, PosizioneTesto.sinistra, ySotto);
      scrivi(h.sottoCentro, PosizioneTesto.centro, ySotto);
      scrivi(h.sottoDestra, PosizioneTesto.destra, ySotto);
      b.write('ET');
      _aggiungiMarcato(p, tipo, b.toString(),
          risorse: PdfDizionario({
            'Font': PdfDizionario({
              'CxH': PdfDizionario({'Type': const PdfNome('Font'), 'Subtype': const PdfNome('Type1'), 'BaseFont': PdfNome(font), 'Encoding': const PdfNome('WinAnsiEncoding')})
            })
          }));
    }
  }

  /// Numerazione Bates: prefisso + numero a [cifre] cifre + suffisso, in basso a destra (o dove indicato).
  void aggiungiBates({String prefisso = '', String suffisso = '', int inizio = 1, int cifre = 6, PosizioneTesto posizione = PosizioneTesto.destra, double dimensione = 9, Colore colore = Colore.nero}) {
    final pg = pagine();
    togliDecorazioni('Bates');
    for (var i = 0; i < pg.length; i++) {
      final t = '$prefisso${(inizio + i).toString().padLeft(cifre, '0')}$suffisso';
      final h = Intestazione(
        sottoSinistra: posizione == PosizioneTesto.sinistra ? t : '',
        sottoCentro: posizione == PosizioneTesto.centro ? t : '',
        sottoDestra: posizione == PosizioneTesto.destra ? t : '',
        dimensione: dimensione,
        colore: colore,
        daPagina: i + 1,
        aPagina: i + 1,
      );
      // ogni pagina ha il suo numero: si aggiunge senza togliere quelli delle altre
      final p = pg[i];
      final font = nomeStandard(h.famiglia);
      final lw = larghezzaStandard(font, t, dimensione);
      final x = switch (posizione) { PosizioneTesto.sinistra => h.margineOrizzontale, PosizioneTesto.centro => (p.larghezza - lw) / 2, PosizioneTesto.destra => p.larghezza - h.margineOrizzontale - lw };
      _aggiungiMarcato(p, 'Bates', 'BT /CxB ${_n(dimensione)} Tf ${colore.riempimento} 1 0 0 1 ${_n(x)} ${_n(h.margineVerticale * 0.6)} Tm ${stringaPdf(t)} Tj ET',
          risorse: PdfDizionario({
            'Font': PdfDizionario({
              'CxB': PdfDizionario({'Type': const PdfNome('Font'), 'Subtype': const PdfNome('Type1'), 'BaseFont': PdfNome(font), 'Encoding': const PdfNome('WinAnsiEncoding')})
            })
          }));
    }
  }

  /// Filigrana di testo o immagine su tutte le pagine indicate.
  void aggiungiFiligrana(Filigrana f, {Iterable<int>? indici}) {
    togliDecorazioni('Filigrana', indici: indici);
    final pg = pagine();
    for (final i in indici ?? List.generate(pg.length, (i) => i)) {
      final p = pg[i];
      final w = p.larghezza, h = p.altezza;
      final gs = PdfDizionario({'Type': const PdfNome('ExtGState'), 'CA': PdfNumero.reale(f.opacita), 'ca': PdfNumero.reale(f.opacita)});
      final ris = PdfDizionario({'ExtGState': PdfDizionario({'CxGS': gs})});
      final a = f.rotazione * math.pi / 180;
      final cos = math.cos(a), sin = math.sin(a);
      final b = StringBuffer('/CxGS gs 1 0 0 1 ${_n(w / 2)} ${_n(h / 2)} cm ${_n(cos)} ${_n(sin)} ${_n(-sin)} ${_n(cos)} 0 0 cm\n');
      if (f.testo != null && f.testo!.isNotEmpty) {
        final font = nomeStandard(f.famiglia, grassetto: true);
        var dim = f.dimensione;
        if (dim <= 0) {
          // la diagonale della pagina per il 75%
          final diag = math.sqrt(w * w + h * h) * 0.7;
          dim = diag / math.max(1, larghezzaStandard(font, f.testo!, 1));
          dim = math.min(dim, h * 0.3);
        }
        final lw = larghezzaStandard(font, f.testo!, dim);
        b.write('BT /CxW ${_n(dim)} Tf ${f.colore.riempimento} 1 0 0 1 ${_n(-lw / 2)} ${_n(-dim * 0.35)} Tm ${stringaPdf(f.testo!)} Tj ET');
        ris['Font'] = PdfDizionario({'CxW': PdfDizionario({'Type': const PdfNome('Font'), 'Subtype': const PdfNome('Type1'), 'BaseFont': PdfNome(font), 'Encoding': const PdfNome('WinAnsiEncoding')})});
      } else if (f.immagine != null) {
        final iw = w * f.scala, ih = iw / f.proporzioneImmagine;
        b.write('${_n(iw)} 0 0 ${_n(ih)} ${_n(-iw / 2)} ${_n(-ih / 2)} cm /CxWI Do');
        ris['XObject'] = PdfDizionario({'CxWI': f.immagine!});
      }
      _aggiungiMarcato(p, 'Filigrana', b.toString(), sotto: f.sotto, risorse: ris);
    }
  }

  /// Sfondo a colore (sotto il contenuto).
  void aggiungiSfondo(Colore colore, {Iterable<int>? indici, double opacita = 1}) {
    togliDecorazioni('Sfondo', indici: indici);
    final pg = pagine();
    for (final i in indici ?? List.generate(pg.length, (i) => i)) {
      final p = pg[i];
      final gs = PdfDizionario({'Type': const PdfNome('ExtGState'), 'ca': PdfNumero.reale(opacita)});
      _aggiungiMarcato(p, 'Sfondo', '/CxBG gs ${colore.riempimento} 0 0 ${_n(p.larghezza)} ${_n(p.altezza)} re f', sotto: true, risorse: PdfDizionario({'ExtGState': PdfDizionario({'CxBG': gs})}));
    }
  }

  // -------------------------------------------------------------------------
  // Collegamenti

  PdfRif aggiungiCollegamento(int pagina, Rettangolo r, {String? uri, int? paginaDestinazione, double? yDestinazione}) {
    final p = pagine()[pagina];
    final d = PdfDizionario({
      'Type': const PdfNome('Annot'),
      'Subtype': const PdfNome('Link'),
      'Rect': r.comeArray(),
      'Border': PdfArray.numeri([0, 0, 0]),
      'P': p.rif,
      'F': const PdfNumero(4),
    });
    if (uri != null) {
      d['A'] = PdfDizionario({'S': const PdfNome('URI'), 'URI': PdfStringa.ascii(uri)});
    } else if (paginaDestinazione != null) {
      final dp = pagine()[paginaDestinazione];
      d['Dest'] = PdfArray([dp.rif, const PdfNome('XYZ'), PdfNull.istanza, yDestinazione == null ? PdfNumero.reale(dp.cropBox.y1) : PdfNumero.reale(yDestinazione), PdfNull.istanza]);
    }
    final rif = aggiungi(d);
    final annots = array(p.diz['Annots']);
    p.modifica((x) => x['Annots'] = PdfArray([...?annots?.elementi, rif]));
    return rif;
  }

  // -------------------------------------------------------------------------
  // Segnalibri

  /// Riscrive tutti i segnalibri dal nuovo albero.
  void scriviSegnalibri(List<NuovoSegnalibro> voci) {
    final cat = radice!.copia();
    if (voci.isEmpty) {
      cat.rimuovi('Outlines');
      imposta(trailer['Root'] as PdfRif, cat);
      return;
    }
    final pg = pagine();
    final radiceOl = aggiungi(PdfDizionario({'Type': const PdfNome('Outlines')}));
    (PdfRif?, PdfRif?, int) scrivi(List<NuovoSegnalibro> l, PdfRif genitore) {
      final rifs = [for (final _ in l) aggiungi(PdfNull.istanza)];
      var totale = 0;
      for (var i = 0; i < l.length; i++) {
        final v = l[i];
        final d = PdfDizionario({'Title': PdfStringa.testo(v.titolo), 'Parent': genitore});
        if (i > 0) d['Prev'] = rifs[i - 1];
        if (i < l.length - 1) d['Next'] = rifs[i + 1];
        if (v.pagina >= 0 && v.pagina < pg.length) {
          d['Dest'] = PdfArray([pg[v.pagina].rif, const PdfNome('XYZ'), PdfNull.istanza, v.y == null ? PdfNull.istanza : PdfNumero.reale(v.y!), PdfNull.istanza]);
        } else if (v.uri != null) {
          d['A'] = PdfDizionario({'S': const PdfNome('URI'), 'URI': PdfStringa.ascii(v.uri!)});
        }
        if (v.grassetto || v.corsivo) d['F'] = PdfNumero((v.corsivo ? 1 : 0) | (v.grassetto ? 2 : 0));
        if (v.colore != null) d['C'] = v.colore!.array;
        if (v.figli.isNotEmpty) {
          final (primo, ultimo, n) = scrivi(v.figli, rifs[i]);
          d['First'] = primo!;
          d['Last'] = ultimo!;
          d['Count'] = PdfNumero(v.aperto ? n : -n);
          totale += v.aperto ? n : 0;
        }
        totale++;
        imposta(rifs[i], d);
      }
      return (rifs.isEmpty ? null : rifs.first, rifs.isEmpty ? null : rifs.last, totale);
    }

    final (primo, ultimo, n) = scrivi(voci, radiceOl);
    imposta(radiceOl, PdfDizionario({'Type': const PdfNome('Outlines'), 'First': primo!, 'Last': ultimo!, 'Count': PdfNumero(n)}));
    cat['Outlines'] = radiceOl;
    cat['PageMode'] ??= const PdfNome('UseOutlines');
    imposta(trailer['Root'] as PdfRif, cat);
  }
}

/// Segnalibro da scrivere (albero modificabile).
class NuovoSegnalibro {
  String titolo;
  int pagina;
  double? y;
  String? uri;
  bool aperto, grassetto, corsivo;
  Colore? colore;
  List<NuovoSegnalibro> figli;
  NuovoSegnalibro(this.titolo, this.pagina, {this.y, this.uri, this.aperto = true, this.grassetto = false, this.corsivo = false, this.colore, List<NuovoSegnalibro>? figli}) : figli = figli ?? [];

  static List<NuovoSegnalibro> da(List<Segnalibro> l) => [
        for (final s in l)
          NuovoSegnalibro(s.titolo, s.destinazione?.pagina ?? -1,
              y: s.destinazione?.y, uri: s.uri, aperto: s.aperto, grassetto: s.grassetto, corsivo: s.corsivo, colore: s.colore == null || s.colore!.length < 3 ? null : Colore(s.colore![0], s.colore![1], s.colore![2]), figli: da(s.figli)),
      ];
}

extension on Matrice {
  Matrice perNulla() => this;
}
