// Pagine web salvate in PDF: una pagina lunga divisa in fogli (senza tagliare le righe di testo)
// oppure più fogli riuniti in pagine continue.

import 'dart:math' as math;
import 'dart:typed_data';

import 'contenuto.dart';
import 'documento.dart';
import 'oggetti.dart';
import 'pagine.dart';
import 'scrittore.dart';
import 'testo.dart';

/// Lato massimo di una pagina PDF (14400 unità, circa 5 metri).
const _latoMassimo = 14400.0;

extension PagineWeb on PdfDocumento {
  /// Contenuto della pagina come XObject Form, da riusare in altre pagine dello stesso documento.
  PdfRif _comeForm(PdfPagina p) {
    final c = p.cropBox;
    final risorse = p.ereditato('Resources');
    final d = PdfDizionario({
      'Type': const PdfNome('XObject'),
      'Subtype': const PdfNome('Form'),
      'BBox': c.comeArray(),
      if (risorse != null) 'Resources': risorse,
    });
    return aggiungi(nuovoStream(p.contenuto(), diz: d));
  }

  /// Collegamenti della pagina sorgente che cadono nella fascia [y0, y1], portati nella nuova pagina.
  List<PdfOggetto> _collegamenti(PdfPagina sorgente, PdfPagina dest, double y0, double y1, (double, double) Function(double x, double y) porta) {
    final out = <PdfOggetto>[];
    final annots = array(sorgente.diz['Annots']);
    if (annots == null) return out;
    for (final e in annots.elementi) {
      final a = dizionario(e);
      if (a == null || a.nome('Subtype') != 'Link') continue;
      final r = Rettangolo.da(risolvi(a['Rect']));
      if (r == null || r.y1 < y0 || r.y0 > y1) continue;
      final (ax, ay) = porta(r.x0, math.max(r.y0, y0));
      final (bx, by) = porta(r.x1, math.min(r.y1, y1));
      final n = a.copia();
      n['Rect'] = Rettangolo(ax, ay, bx, by).comeArray();
      n['P'] = dest.rif;
      n.rimuovi('QuadPoints');
      n.rimuovi('Parent');
      out.add(aggiungi(n));
    }
    return out;
  }

  void _aggiungiAnnotazioni(PdfPagina p, List<PdfOggetto> nuove) {
    if (nuove.isEmpty) return;
    final a = array(p.diz['Annots']);
    p.modifica((d) => d['Annots'] = PdfArray([...?a?.elementi, ...nuove]));
  }

  /// Divide ogni pagina più alta di un foglio in fogli [larghezza]×[altezza], con il contenuto adattato
  /// alla larghezza. I tagli cadono negli spazi tra le righe di testo.
  void dividiInFogli({double larghezza = 595.28, double altezza = 841.89, double margine = 24}) {
    var i = 0;
    while (i < pagine().length) {
      final p = pagine()[i];
      final c = p.cropBox;
      final s = (larghezza - 2 * margine) / c.larghezza;
      final fascia = (altezza - 2 * margine) / s; // altezza della sorgente che sta in un foglio
      // fogli già di misura normale (da Android o Windows): restano come sono
      if (c.altezza / c.larghezza <= altezza / larghezza * 1.08) {
        i++;
        continue;
      }
      // fasce verticali occupate dal testo (non si taglia in mezzo a una riga)
      final righe = <(double, double)>[];
      final perOperazione = <int, List<double>>{}; // operazione di testo → centri verticali dei suoi glifi
      try {
        for (final g in EstrattoreTesto(this).estrai(p).glifi) {
          final r = g.riquadro;
          righe.add((r.y0, r.y1));
          if (g.operazione >= 0) perOperazione.putIfAbsent(g.operazione, () => []).add((r.y0 + r.y1) / 2);
        }
      } catch (_) {}
      bool libero(double y) => !righe.any((r) => r.$1 < y - 0.5 && r.$2 > y + 0.5);
      final tagli = <double>[c.y1];
      var alto = c.y1;
      while (alto - c.y0 > fascia * 1.001) {
        final ideale = alto - fascia;
        var taglio = ideale;
        // si cerca verso l'alto, fino a un quinto del foglio, uno spazio senza testo
        for (var y = ideale; y < ideale + fascia * 0.2; y += 1) {
          if (libero(y)) {
            taglio = y;
            break;
          }
        }
        tagli.add(taglio);
        alto = taglio;
      }
      tagli.add(c.y0);
      final ops = leggiContenuto(p.contenuto());
      final risorse = p.ereditato('Resources');
      for (var k = 0; k + 1 < tagli.length; k++) {
        final yAlto = tagli[k], yBasso = tagli[k + 1];
        // ogni foglio ha solo il testo della sua fascia: niente testo nascosto che si ritrova cercando o copiando
        final proprie = <Operazione>[];
        for (var o = 0; o < ops.length; o++) {
          final centri = perOperazione[o];
          if (centri != null && !centri.any((y) => y >= yBasso && y <= yAlto)) {
            final op = ops[o].operatore;
            if (op == "'") proprie.add(Operazione('T*'));
            if (op == '"' && ops[o].operandi.length >= 2) {
              proprie.add(Operazione('Tw', [ops[o].operandi[0]]));
              proprie.add(Operazione('Tc', [ops[o].operandi[1]]));
              proprie.add(Operazione('T*'));
            }
            continue;
          }
          proprie.add(ops[o]);
        }
        final np = inserisciPaginaVuota(i + 1 + k, larghezza: larghezza, altezza: altezza);
        if (risorse != null) np.modifica((d) => d['Resources'] = risorse);
        final e = margine - s * c.x0, f = (altezza - margine) - s * yAlto;
        final clip = '${formatoNumero(margine)} ${formatoNumero(altezza - margine - (yAlto - yBasso) * s)} ${formatoNumero(larghezza - 2 * margine)} ${formatoNumero((yAlto - yBasso) * s)} re W n';
        final contenuto = BytesBuilder(copy: false)
          ..add('q $clip ${formatoNumero(s)} 0 0 ${formatoNumero(s)} ${formatoNumero(e)} ${formatoNumero(f)} cm\n'.codeUnits)
          ..add(scriviContenuto(proprie))
          ..add('\nQ\n'.codeUnits);
        final dest = pagine()[i + 1 + k];
        dest.impostaContenuto(contenuto.toBytes());
        final dest2 = pagine()[i + 1 + k];
        _aggiungiAnnotazioni(dest2, _collegamenti(p, dest2, yBasso, yAlto, (x, y) => (s * x + e, s * y + f)));
      }
      final n = tagli.length - 1;
      eliminaPagine([i]);
      i += n;
    }
  }

  /// Riunisce i fogli in pagine continue (una sola, se non supera il lato massimo dei PDF).
  void uniscInPagineContinue() {
    final pg = pagine();
    if (pg.length < 2) return;
    final larghezza = pg.map((p) => p.cropBox.larghezza).reduce(math.max);
    // gruppi di fogli che stanno in una pagina
    final gruppi = <List<int>>[[]];
    var h = 0.0;
    for (var i = 0; i < pg.length; i++) {
      final a = pg[i].cropBox.altezza * larghezza / pg[i].cropBox.larghezza;
      if (h + a > _latoMassimo && gruppi.last.isNotEmpty) {
        gruppi.add([]);
        h = 0;
      }
      gruppi.last.add(i);
      h += a;
    }
    final forms = [for (final p in pg) _comeForm(p)];
    final totali = pg.length;
    for (var gi = 0; gi < gruppi.length; gi++) {
      final g = gruppi[gi];
      final altezze = [for (final i in g) pg[i].cropBox.altezza * larghezza / pg[i].cropBox.larghezza];
      final alt = altezze.reduce((a, b) => a + b);
      final np = inserisciPaginaVuota(totali + gi, larghezza: larghezza, altezza: alt);
      final b = StringBuffer();
      var y = alt;
      final annots = <PdfOggetto>[];
      for (var k = 0; k < g.length; k++) {
        final p = pg[g[k]];
        final c = p.cropBox;
        final s = larghezza / c.larghezza;
        y -= altezze[k];
        final nome = np.aggiungiRisorsa('XObject', forms[g[k]], prefisso: 'Web');
        final e = -s * c.x0, f = y - s * c.y0;
        b.write('q ${formatoNumero(s)} 0 0 ${formatoNumero(s)} ${formatoNumero(e)} ${formatoNumero(f)} cm /$nome Do Q\n');
        annots.addAll(_collegamenti(p, pagine()[totali + gi], c.y0, c.y1, (x, yy) => (s * x + e, s * yy + f)));
      }
      np.aggiungiContenuto(Uint8List.fromList(b.toString().codeUnits));
      _aggiungiAnnotazioni(pagine()[totali + gi], annots);
    }
    eliminaPagine([for (var i = 0; i < totali; i++) i]);
  }
}
