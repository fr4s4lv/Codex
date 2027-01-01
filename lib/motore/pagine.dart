// Albero delle pagine (§7.7.3) e singola pagina.

import 'dart:typed_data';

import 'contenuto.dart';
import 'documento.dart';
import 'oggetti.dart';

class Rettangolo {
  final double x0, y0, x1, y1;
  const Rettangolo(double ax, double ay, double bx, double by)
      : x0 = ax < bx ? ax : bx,
        y0 = ay < by ? ay : by,
        x1 = ax < bx ? bx : ax,
        y1 = ay < by ? by : ay;
  double get larghezza => x1 - x0;
  double get altezza => y1 - y0;
  static Rettangolo? da(PdfOggetto? o) {
    if (o is! PdfArray || o.length < 4) return null;
    final v = [for (var i = 0; i < 4; i++) o[i].reale ?? 0.0];
    return Rettangolo(v[0], v[1], v[2], v[3]);
  }

  Rettangolo interseca(Rettangolo r) {
    final a = x0 > r.x0 ? x0 : r.x0, b = y0 > r.y0 ? y0 : r.y0;
    final c = x1 < r.x1 ? x1 : r.x1, d = y1 < r.y1 ? y1 : r.y1;
    if (c <= a || d <= b) return this;
    return Rettangolo(a, b, c, d);
  }

  bool contiene(double x, double y) => x >= x0 && x <= x1 && y >= y0 && y <= y1;
  bool sovrapposto(Rettangolo r) => x0 < r.x1 && r.x0 < x1 && y0 < r.y1 && r.y0 < y1;
  Rettangolo unione(Rettangolo r) =>
      Rettangolo(x0 < r.x0 ? x0 : r.x0, y0 < r.y0 ? y0 : r.y0, x1 > r.x1 ? x1 : r.x1, y1 > r.y1 ? y1 : r.y1);
  Rettangolo allarga(double m) => Rettangolo(x0 - m, y0 - m, x1 + m, y1 + m);
  PdfArray comeArray() => PdfArray.numeri([x0, y0, x1, y1]);
  @override
  String toString() => '[$x0 $y0 $x1 $y1]';
}

const _ereditabili = ['Resources', 'MediaBox', 'CropBox', 'Rotate'];

class PdfPagina {
  final PdfDocumento doc;
  final PdfRif rif;
  PdfPagina(this.doc, this.rif);

  PdfDizionario get diz => doc.dizionario(rif) ?? PdfDizionario();

  PdfOggetto? ereditato(String chiave) {
    PdfDizionario? d = diz;
    var giri = 0;
    while (d != null && giri++ < 64) {
      final v = d[chiave];
      if (v != null) return doc.risolvi(v);
      d = doc.dizionario(d['Parent']);
    }
    return null;
  }

  Rettangolo get mediaBox => Rettangolo.da(ereditato('MediaBox')) ?? const Rettangolo(0, 0, 595.28, 841.89);
  Rettangolo get cropBox {
    final c = Rettangolo.da(ereditato('CropBox'));
    return c == null ? mediaBox : c.interseca(mediaBox);
  }

  Rettangolo get artBox => Rettangolo.da(doc.risolvi(diz['ArtBox'])) ?? cropBox;
  Rettangolo get trimBox => Rettangolo.da(doc.risolvi(diz['TrimBox'])) ?? cropBox;
  Rettangolo get bleedBox => Rettangolo.da(doc.risolvi(diz['BleedBox'])) ?? cropBox;

  int get rotazione {
    final r = (ereditato('Rotate').intero ?? 0) % 360;
    final n = (r < 0 ? r + 360 : r);
    return (n ~/ 90) * 90;
  }

  set rotazione(int gradi) {
    var g = gradi % 360;
    if (g < 0) g += 360;
    _modifica((d) => d['Rotate'] = PdfNumero(g));
  }

  /// Dimensioni visualizzate in punti (tenendo conto di ritaglio e rotazione).
  double get larghezza => rotazione % 180 == 0 ? cropBox.larghezza : cropBox.altezza;
  double get altezza => rotazione % 180 == 0 ? cropBox.altezza : cropBox.larghezza;

  PdfDizionario get risorse => doc.dizionario(ereditato('Resources')) ?? PdfDizionario();

  /// Matrice dallo spazio della pagina allo spazio visualizzato (origine in alto a sinistra, y verso il basso, in punti).
  Matrice get matriceVista {
    final c = cropBox;
    final w = c.larghezza, h = c.altezza;
    // prima si porta l'origine del crop box in (0,0), poi si ruota e si ribalta y
    final t = Matrice.traslazione(-c.x0, -c.y0);
    switch (rotazione) {
      case 90:
        return t.per(const Matrice(0, 1, 1, 0, 0, 0));
      case 180:
        return t.per(Matrice(-1, 0, 0, 1, w, 0));
      case 270:
        return t.per(Matrice(0, -1, -1, 0, h, w));
      default:
        return t.per(Matrice(1, 0, 0, -1, 0, h));
    }
  }

  /// Contenuto della pagina decodificato (gli stream multipli si uniscono).
  Uint8List contenuto() {
    final c = doc.risolvi(diz['Contents']);
    if (c is PdfStream) return doc.datiStream(c);
    if (c is PdfArray) {
      final b = BytesBuilder(copy: false);
      for (final e in c.elementi) {
        final s = doc.risolvi(e);
        if (s is PdfStream) {
          b.add(doc.datiStream(s));
          b.addByte(0x0A);
        }
      }
      return b.toBytes();
    }
    return Uint8List(0);
  }

  List<Operazione> operazioni() => leggiContenuto(contenuto());

  /// Sostituisce tutto il contenuto della pagina.
  void impostaContenuto(Uint8List dati) {
    final s = doc.nuovoStream(dati);
    final r = doc.aggiungi(s);
    _modifica((d) => d['Contents'] = r);
  }

  void impostaOperazioni(List<Operazione> ops) => impostaContenuto(scriviContenuto(ops));

  /// Aggiunge contenuto sopra (o sotto) quello esistente senza riscriverlo.
  /// Il contenuto esistente viene racchiuso in q/Q perché uno stato grafico lasciato aperto non influenzi l'aggiunta.
  void aggiungiContenuto(Uint8List dati, {bool sotto = false}) {
    final vecchio = doc.risolvi(diz['Contents']);
    final elementi = <PdfOggetto>[];
    if (diz['Contents'] is PdfRif && vecchio is PdfStream) {
      elementi.add(diz['Contents']!);
    } else if (vecchio is PdfArray) {
      elementi.addAll(vecchio.elementi);
    } else if (vecchio is PdfStream) {
      elementi.add(doc.aggiungi(vecchio));
    }
    final nuovo = doc.aggiungi(doc.nuovoStream(dati));
    if (sotto) {
      final apri = doc.aggiungi(doc.nuovoStream(Uint8List.fromList('q\n'.codeUnits), comprimi: false));
      final chiudi = doc.aggiungi(doc.nuovoStream(Uint8List.fromList('\nQ\n'.codeUnits), comprimi: false));
      _modifica((d) => d['Contents'] = PdfArray([nuovo, apri, ...elementi, chiudi]));
    } else {
      final apri = doc.aggiungi(doc.nuovoStream(Uint8List.fromList('q\n'.codeUnits), comprimi: false));
      final chiudi = doc.aggiungi(doc.nuovoStream(Uint8List.fromList('\nQ\n'.codeUnits), comprimi: false));
      _modifica((d) => d['Contents'] = PdfArray([apri, ...elementi, chiudi, nuovo]));
    }
  }

  /// Registra una risorsa (font, immagine, stato grafico…) e restituisce il nome da usare nel contenuto.
  String aggiungiRisorsa(String categoria, PdfOggetto valore, {String prefisso = 'R'}) {
    final ris = risorse.copia();
    var cat = doc.dizionario(ris[categoria])?.copia() ?? PdfDizionario();
    // stesso oggetto già presente: lo si riusa
    for (final e in cat.voci.entries) {
      if (e.value == valore) return e.key;
    }
    var i = 1;
    while (cat.contiene('$prefisso$i')) {
      i++;
    }
    final nome = '$prefisso$i';
    cat[nome] = valore;
    ris[categoria] = cat;
    _modifica((d) => d['Resources'] = ris);
    return nome;
  }

  List<PdfRif> get annotazioniRif {
    final a = doc.array(diz['Annots']);
    if (a == null) return const [];
    return a.elementi.whereType<PdfRif>().toList();
  }

  void _modifica(void Function(PdfDizionario d) f) {
    final d = diz.copia();
    f(d);
    doc.imposta(rif, d);
  }

  void modifica(void Function(PdfDizionario d) f) => _modifica(f);
}

extension AlberoPagine on PdfDocumento {
  /// Elenco delle pagine nell'ordine di lettura.
  List<PdfPagina> pagine() {
    final out = <PdfPagina>[];
    final visti = <int>{};
    void visita(PdfOggetto? nodo, int profondita) {
      if (nodo is! PdfRif || profondita > 64 || !visti.add(nodo.numero)) return;
      final d = dizionario(nodo);
      if (d == null) return;
      final kids = array(d['Kids']);
      final tipo = d.nome('Type');
      if (tipo == 'Page' || (kids == null && tipo != 'Pages')) {
        out.add(PdfPagina(this, nodo));
        return;
      }
      if (kids != null) {
        for (final k in kids.elementi) {
          visita(k, profondita + 1);
        }
      }
    }

    final radiceRif = radice?['Pages'];
    visita(radiceRif, 0);
    return out;
  }

  PdfRif? get radicePagine {
    final r = radice?['Pages'];
    return r is PdfRif ? r : null;
  }

  /// Porta l'albero a un solo livello (radice → pagine), copiando nelle pagine gli attributi ereditati.
  /// Da qui in poi inserire, eliminare e spostare pagine è una semplice modifica dell'elenco /Kids.
  List<PdfRif> appiattisci() {
    final elenco = pagine();
    var radiceRif = radicePagine;
    if (radiceRif == null) {
      radiceRif = aggiungi(PdfDizionario({'Type': const PdfNome('Pages')}));
      final cat = radice!.copia();
      cat['Pages'] = radiceRif;
      imposta(trailer['Root'] as PdfRif, cat);
    }
    final rifs = <PdfRif>[];
    final gia = <int>{};
    for (final p in elenco) {
      final d = p.diz.copia();
      for (final k in _ereditabili) {
        if (!d.contiene(k)) {
          final v = p.ereditato(k);
          if (v != null) d[k] = v;
        }
      }
      d['Type'] = const PdfNome('Page');
      // stessa pagina presente due volte nell'albero: la seconda diventa una copia
      var r = p.rif;
      if (!gia.add(r.numero)) r = aggiungi(d);
      d['Parent'] = radiceRif;
      imposta(r, d);
      rifs.add(r);
    }
    final nuovaRadice = (dizionario(radiceRif) ?? PdfDizionario()).copia();
    for (final k in _ereditabili) {
      nuovaRadice.rimuovi(k);
    }
    nuovaRadice['Type'] = const PdfNome('Pages');
    nuovaRadice['Kids'] = PdfArray(List<PdfOggetto>.of(rifs));
    nuovaRadice['Count'] = PdfNumero(rifs.length);
    nuovaRadice.rimuovi('Parent');
    imposta(radiceRif, nuovaRadice);
    return rifs;
  }

  void _impostaKids(List<PdfRif> rifs) {
    final r = radicePagine!;
    final d = dizionario(r)!.copia();
    d['Kids'] = PdfArray(List<PdfOggetto>.of(rifs));
    d['Count'] = PdfNumero(rifs.length);
    imposta(r, d);
  }

  /// Nuova pagina vuota (dimensioni in punti: A4 = 595.28 × 841.89).
  PdfPagina inserisciPaginaVuota(int indice, {double larghezza = 595.28, double altezza = 841.89}) {
    final rifs = appiattisci();
    final d = PdfDizionario({
      'Type': const PdfNome('Page'),
      'Parent': radicePagine!,
      'MediaBox': PdfArray.numeri([0, 0, larghezza, altezza]),
      'Resources': PdfDizionario(),
      'Contents': aggiungi(nuovoStream(Uint8List(0), comprimi: false)),
    });
    final r = aggiungi(d);
    rifs.insert(indice.clamp(0, rifs.length), r);
    _impostaKids(rifs);
    return PdfPagina(this, r);
  }

  /// Inserisce un dizionario di pagina già pronto (es. copiato da un altro documento).
  PdfPagina inserisciPagina(int indice, PdfDizionario pagina) {
    final rifs = appiattisci();
    pagina['Type'] = const PdfNome('Page');
    pagina['Parent'] = radicePagine!;
    final r = aggiungi(pagina);
    rifs.insert(indice.clamp(0, rifs.length), r);
    _impostaKids(rifs);
    return PdfPagina(this, r);
  }

  void eliminaPagine(Iterable<int> indici) {
    final rifs = appiattisci();
    final via = indici.toSet();
    final restano = [for (var i = 0; i < rifs.length; i++) if (!via.contains(i)) rifs[i]];
    _impostaKids(restano);
    for (final i in via) {
      if (i >= 0 && i < rifs.length) elimina(rifs[i]);
    }
  }

  /// Nuovo ordine: [ordine][i] è l'indice attuale della pagina che andrà in posizione i.
  /// Un indice ripetuto duplica la pagina.
  void riordinaPagine(List<int> ordine) {
    final rifs = appiattisci();
    final usati = <int>{};
    final nuovi = <PdfRif>[];
    for (final i in ordine) {
      if (i < 0 || i >= rifs.length) continue;
      if (usati.add(i)) {
        nuovi.add(rifs[i]);
      } else {
        final copia = (dizionario(rifs[i]) ?? PdfDizionario()).copia();
        copia.rimuovi('Annots'); // le annotazioni appartengono a una sola pagina
        nuovi.add(aggiungi(copia));
      }
    }
    _impostaKids(nuovi);
  }
}
