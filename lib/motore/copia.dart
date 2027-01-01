// Copia di pagine e oggetti tra documenti: estrarre, inserire, unire, dividere.

import 'documento.dart';
import 'oggetti.dart';
import 'pagine.dart';

/// Copia profonda di oggetti da un documento a un altro, con i riferimenti rinumerati.
class Copiatore {
  final PdfDocumento da;
  final PdfDocumento a;
  final Map<int, PdfRif> _mappa = {};

  /// Pagine già copiate (numero nel documento di origine → riferimento nel nuovo), per rifare i collegamenti interni.
  final Map<int, PdfRif> pagineCopiate = {};
  Copiatore(this.da, this.a);

  PdfOggetto copia(PdfOggetto o, {Set<String> escludi = const {}}) {
    if (o is PdfRif) {
      final pc = pagineCopiate[o.numero];
      if (pc != null) return pc;
      final gia = _mappa[o.numero];
      if (gia != null) return gia;
      final v = da.leggi(o.numero);
      if (v is PdfNull) return PdfNull.istanza;
      // le pagine raggiunte indirettamente (es. /P delle annotazioni, destinazioni) non si copiano
      if (v is PdfDizionario && v.nome('Type') == 'Page' && !pagineCopiate.containsKey(o.numero)) return PdfNull.istanza;
      final r = a.aggiungi(PdfNull.istanza);
      _mappa[o.numero] = r;
      a.imposta(r, copia(v));
      return r;
    }
    if (o is PdfArray) return PdfArray([for (final e in o.elementi) copia(e)]);
    if (o is PdfStream) return PdfStream(copia(o.dizionario) as PdfDizionario, o.grezzo);
    if (o is PdfDizionario) {
      final d = PdfDizionario();
      final widget = o.nome('Subtype') == 'Widget';
      o.voci.forEach((k, v) {
        if (escludi.contains(k)) return;
        // un widget copiato non porta con sé il campo del modulo di origine
        if (widget && k == 'Parent') return;
        final c = copia(v);
        if (c is! PdfNull) d.voci[k] = c;
      });
      return d;
    }
    return o;
  }

  /// Copia una pagina (con gli attributi ereditati) e restituisce il dizionario pronto da inserire.
  PdfDizionario copiaPagina(PdfPagina p, PdfRif nuovo) {
    pagineCopiate[p.rif.numero] = nuovo;
    _mappa[p.rif.numero] = nuovo;
    final d = p.diz.copia();
    for (final k in ['Resources', 'MediaBox', 'CropBox', 'Rotate']) {
      if (!d.contiene(k)) {
        final v = p.ereditato(k);
        if (v != null) d[k] = v;
      }
    }
    // i campi dei moduli e le firme restano legati al documento di origine
    d.rimuovi('StructParents');
    d.rimuovi('B');
    d.rimuovi('Parent');
    return copia(d) as PdfDizionario;
  }
}

extension OperazioniPagine on PdfDocumento {
  /// Inserisce in posizione [dove] le pagine [indici] del documento [altro].
  /// Restituisce gli indici delle pagine inserite.
  List<int> inserisciDa(PdfDocumento altro, List<int> indici, int dove) {
    final rifs = appiattisci();
    final pagineAltro = altro.pagine();
    final c = Copiatore(altro, this);
    final nuovi = <PdfRif>[];
    // prima si prenotano i riferimenti, così i collegamenti tra le pagine copiate restano validi
    for (final i in indici) {
      if (i < 0 || i >= pagineAltro.length) continue;
      final r = aggiungi(PdfNull.istanza);
      c.pagineCopiate[pagineAltro[i].rif.numero] = r;
      nuovi.add(r);
    }
    var k = 0;
    for (final i in indici) {
      if (i < 0 || i >= pagineAltro.length) continue;
      final r = nuovi[k++];
      final d = c.copiaPagina(pagineAltro[i], r);
      d['Type'] = const PdfNome('Page');
      d['Parent'] = radicePagine!;
      _pulisciAnnotazioni(d);
      imposta(r, d);
    }
    final pos = dove.clamp(0, rifs.length);
    rifs.insertAll(pos, nuovi);
    final rad = dizionario(radicePagine)!.copia();
    rad['Kids'] = PdfArray(List<PdfOggetto>.of(rifs));
    rad['Count'] = PdfNumero(rifs.length);
    imposta(radicePagine!, rad);
    return [for (var i = 0; i < nuovi.length; i++) pos + i];
  }

  /// I widget dei moduli copiati non appartengono più a un campo: si tengono come semplici annotazioni disegnate.
  void _pulisciAnnotazioni(PdfDizionario pagina) {
    final annots = array(pagina['Annots']);
    if (annots == null) return;
    final tenute = <PdfOggetto>[];
    for (final e in annots.elementi) {
      final d = dizionario(e);
      if (d == null) continue;
      if (d.nome('Subtype') == 'Widget') {
        final n = d.copia();
        n.rimuovi('Parent');
        if (e is PdfRif) {
          imposta(e, n);
        }
      }
      tenute.add(e);
    }
    pagina['Annots'] = PdfArray(tenute);
  }

  /// Nuovo documento con le sole pagine indicate (nell'ordine dato).
  PdfDocumento estraiPagine(List<int> indici) {
    final n = PdfDocumento.nuovo();
    n.inserisciDa(this, indici, 0);
    final inf = info;
    if (inf != null) {
      final c = Copiatore(this, n);
      n.trailer['Info'] = n.aggiungi(c.copia(inf));
    }
    return n;
  }

  /// Duplica le pagine indicate subito dopo l'ultima di esse.
  void duplicaPagine(List<int> indici) {
    final ordinati = List.of(indici)..sort();
    final copia = estraiPagine(ordinati);
    final doc = PdfDocumento.apri(copia.salvaCompleto());
    inserisciDa(doc, [for (var i = 0; i < ordinati.length; i++) i], ordinati.last + 1);
  }

  /// Sostituisce le pagine da [inizio] con quelle di [altro].
  void sostituisciPagine(int inizio, PdfDocumento altro, List<int> indiciAltro) {
    eliminaPagine([for (var i = 0; i < indiciAltro.length; i++) inizio + i]);
    inserisciDa(altro, indiciAltro, inizio);
  }

  /// Ritaglia le pagine (CropBox) al rettangolo dato, nello spazio della pagina.
  void ritagliaPagine(List<int> indici, Rettangolo Function(PdfPagina p) riquadro) {
    final pg = pagine();
    for (final i in indici) {
      if (i < 0 || i >= pg.length) continue;
      final r = riquadro(pg[i]).interseca(pg[i].mediaBox);
      pg[i].modifica((d) => d['CropBox'] = r.comeArray());
    }
  }

  void ruotaPagine(List<int> indici, int gradi) {
    final pg = pagine();
    for (final i in indici) {
      if (i >= 0 && i < pg.length) pg[i].rotazione = pg[i].rotazione + gradi;
    }
  }
}

/// Divisione di un documento: restituisce gruppi di indici di pagina.
List<List<int>> gruppiOgniN(int totale, int n) =>
    [for (var i = 0; i < totale; i += n) [for (var k = i; k < i + n && k < totale; k++) k]];

List<List<int>> gruppiDaIntervalli(String testo, int totale) {
  // "1-3, 5, 8-" → [[0,1,2],[4],[7..]]
  final out = <List<int>>[];
  for (final parte in testo.split(RegExp(r'[,;]'))) {
    final t = parte.trim();
    if (t.isEmpty) continue;
    final m = RegExp(r'^(\d*)\s*-\s*(\d*)$').firstMatch(t);
    if (m != null) {
      final a = m.group(1)!.isEmpty ? 1 : int.parse(m.group(1)!);
      final b = m.group(2)!.isEmpty ? totale : int.parse(m.group(2)!);
      final g = [for (var i = a; i <= b && i <= totale; i++) i - 1];
      if (g.isNotEmpty) out.add(g);
    } else {
      final v = int.tryParse(t);
      if (v != null && v >= 1 && v <= totale) out.add([v - 1]);
    }
  }
  return out;
}

/// Indici (da 0) descritti da un testo come "1-3, 5, 9-".
List<int> pagineDaTesto(String testo, int totale) => [for (final g in gruppiDaIntervalli(testo, totale)) ...g];
