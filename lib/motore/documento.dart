// Documento PDF: lettura della struttura (riferimenti incrociati, oggetti,
// stream di oggetti), modifica e salvataggio.

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'cifratura.dart';
import 'filtri.dart';
import 'lessico.dart';
import 'oggetti.dart';
import 'scrittore.dart';

enum TipoVoce { libera, nelFile, compressa }

class VoceXref {
  final TipoVoce tipo;

  /// nelFile: posizione nel file; compressa: numero dello stream di oggetti.
  final int posizione;

  /// nelFile: generazione; compressa: indice dentro lo stream.
  final int gen;
  const VoceXref(this.tipo, this.posizione, this.gen);
}

class StatoModifiche {
  final Map<int, PdfOggetto> modificati;
  final Set<int> eliminati;
  final PdfDizionario trailer;
  final int prossimo;
  final GestoreSicurezza? sicurezza;
  StatoModifiche(this.modificati, this.eliminati, this.trailer, this.prossimo, this.sicurezza);
}

class PasswordRichiesta implements Exception {
  final bool errata;
  PasswordRichiesta(this.errata);
  @override
  String toString() => errata ? 'Password errata' : 'Il documento è protetto da password';
}

class PdfDocumento {
  Uint8List dati;
  String versione = '1.7';
  final Map<int, VoceXref> xref = {};
  PdfDizionario trailer = PdfDizionario();
  final Map<int, PdfOggetto> _cache = {};
  final Map<int, int> _generazioni = {};

  /// Oggetti cambiati o nuovi dall'apertura (numero → oggetto).
  final Map<int, PdfOggetto> modificati = {};

  /// Oggetti eliminati (diventano voci libere al salvataggio).
  final Set<int> eliminati = {};

  GestoreSicurezza? sicurezza;

  /// true se la struttura era danneggiata ed è stata ricostruita leggendo tutto il file.
  bool ricostruito = false;
  int _prossimoNumero = 1;
  int _posXrefOriginale = -1;

  PdfDocumento._(this.dati);

  /// Documento nuovo, vuoto (senza pagine).
  factory PdfDocumento.nuovo() {
    final d = PdfDocumento._(Uint8List(0));
    final pagine = d.aggiungi(PdfDizionario({'Type': const PdfNome('Pages'), 'Kids': PdfArray(), 'Count': const PdfNumero(0)}));
    final catalogo = d.aggiungi(PdfDizionario({'Type': const PdfNome('Catalog'), 'Pages': pagine}));
    d.trailer = PdfDizionario({'Root': catalogo});
    return d;
  }

  /// Apre un PDF dai byte. Lancia [PasswordRichiesta] se serve una password.
  factory PdfDocumento.apri(Uint8List dati, {String password = ''}) {
    final d = PdfDocumento._(dati);
    d._leggiIntestazione();
    try {
      d._leggiXref();
      if (d.radice == null) throw ErrorePdf('catalogo assente');
    } catch (_) {
      d._ricostruisci();
    }
    d._preparaCifratura(password);
    d._controlla();
    return d;
  }

  // -------------------------------------------------------------------------
  // Lettura della struttura

  void _leggiIntestazione() {
    final p = cerca(dati, '%PDF-', 0, min(dati.length, 1024));
    if (p < 0) throw ErrorePdf('Non è un file PDF');
    var q = p + 5;
    final b = StringBuffer();
    while (q < dati.length && b.length < 4 && (dati[q] == 0x2E || (dati[q] >= 0x30 && dati[q] <= 0x39))) {
      b.writeCharCode(dati[q++]);
    }
    if (b.isNotEmpty) versione = b.toString();
    if (p > 0) {
      // byte spazzatura prima dell'intestazione: tutte le posizioni sono spostate
      dati = Uint8List.sublistView(dati, p);
    }
  }

  void _leggiXref() {
    final s = cercaIndietro(dati, 'startxref', dati.length);
    if (s < 0) throw ErrorePdf('startxref assente');
    final l = Lessico(dati, s + 9);
    final t = l.prossimo();
    if (t.tipo != TipoSimbolo.numero) throw ErrorePdf('startxref non valido');
    var pos = (t.valore as num).toInt();
    _posXrefOriginale = pos;
    final visti = <int>{};
    var primo = true;
    while (pos >= 0 && pos < dati.length && visti.add(pos)) {
      final trailerSezione = _leggiSezione(pos);
      if (primo) {
        trailer = trailerSezione.copia();
        primo = false;
      } else {
        // le chiavi mancanti nei trailer più recenti si prendono dai precedenti
        trailerSezione.voci.forEach((k, v) {
          if (!trailer.contiene(k) && k != 'Prev' && k != 'XRefStm') trailer.voci[k] = v;
        });
      }
      final stm = trailerSezione['XRefStm'].intero;
      if (stm != null && visti.add(stm)) {
        try {
          _leggiSezione(stm);
        } catch (_) {}
      }
      final prev = trailerSezione['Prev'].intero;
      if (prev == null) break;
      pos = prev;
    }
    trailer.rimuovi('Prev');
    trailer.rimuovi('XRefStm');
    trailer.rimuovi('Type');
    trailer.rimuovi('W');
    trailer.rimuovi('Index');
    trailer.rimuovi('Filter');
    trailer.rimuovi('DecodeParms');
    trailer.rimuovi('Length');
  }

  PdfDizionario _leggiSezione(int pos) {
    var p = pos;
    while (p < dati.length && eSpazio(dati[p])) {
      p++;
    }
    if (cerca(dati, 'xref', p, p + 4) == p) return _tabellaXref(p + 4);
    // stream di riferimenti (PDF 1.5+); a volte la posizione è sbagliata di poco
    var ok = _provaStreamXref(p);
    if (ok != null) return ok;
    final vicino = cerca(dati, 'xref', max(0, pos - 64), min(dati.length, pos + 64));
    if (vicino >= 0 && (vicino == 0 || dati[vicino - 1] != 0x73)) return _tabellaXref(vicino + 4);
    throw ErrorePdf('sezione xref non trovata a $pos');
  }

  PdfDizionario _tabellaXref(int p) {
    final l = Lessico(dati, p);
    while (true) {
      final a = l.prossimo();
      if (a.tipo == TipoSimbolo.parola && a.valore == 'trailer') break;
      if (a.tipo != TipoSimbolo.numero) throw ErrorePdf('tabella xref danneggiata');
      final b = l.prossimo();
      if (b.tipo != TipoSimbolo.numero) throw ErrorePdf('tabella xref danneggiata');
      var inizio = (a.valore as num).toInt();
      final n = (b.valore as num).toInt();
      for (var i = 0; i < n; i++) {
        final pos = l.prossimo(), gen = l.prossimo(), tipo = l.prossimo();
        if (pos.tipo != TipoSimbolo.numero || gen.tipo != TipoSimbolo.numero || tipo.tipo != TipoSimbolo.parola) {
          throw ErrorePdf('voce xref danneggiata');
        }
        // errore frequente: sottosezione "1 n" che in realtà parte da 0
        if (i == 0 && inizio == 1 && tipo.valore == 'f' && (gen.valore as num).toInt() == 65535) inizio = 0;
        final nr = inizio + i;
        if (xref.containsKey(nr)) continue;
        if (tipo.valore == 'n') {
          final posizione = (pos.valore as num).toInt();
          if (posizione > 0) {
            xref[nr] = VoceXref(TipoVoce.nelFile, posizione, (gen.valore as num).toInt());
          } else {
            xref[nr] = const VoceXref(TipoVoce.libera, 0, 0);
          }
        } else {
          xref[nr] = const VoceXref(TipoVoce.libera, 0, 0);
        }
      }
    }
    final an = Analizzatore(l);
    final t = an.oggetto();
    if (t is! PdfDizionario) throw ErrorePdf('trailer assente');
    return t;
  }

  PdfDizionario? _provaStreamXref(int p) {
    final o = _leggiOggettoA(p, null);
    if (o == null || o.$2 is! PdfStream) return null;
    final s = o.$2 as PdfStream;
    if (s.dizionario.nome('Type') != 'XRef') return null;
    final d = s.dizionario;
    final w = d['W'];
    if (w is! PdfArray || w.length < 3) return null;
    final larghezze = [for (final e in w.elementi) e.intero ?? 0];
    final size = d['Size'].intero ?? 0;
    final idx = d['Index'];
    final indici = idx is PdfArray ? [for (final e in idx.elementi) e.intero ?? 0] : [0, size];
    final filtri = nomiFiltri(d);
    final dec = decodifica(s.grezzo, filtri, parametriFiltri(d, filtri.length, (x) => x)).dati;
    final voce = larghezze.fold<int>(0, (a, b) => a + b);
    if (voce == 0) return d;
    var q = 0;
    int campo(int n, int predefinito) {
      if (n == 0) return predefinito;
      var v = 0;
      for (var i = 0; i < n; i++) {
        v = (v << 8) | (q < dec.length ? dec[q] : 0);
        q++;
      }
      return v;
    }

    for (var k = 0; k + 1 < indici.length; k += 2) {
      for (var i = 0; i < indici[k + 1]; i++) {
        if (q + voce > dec.length) break;
        final tipo = campo(larghezze[0], 1);
        final a = campo(larghezze[1], 0);
        final b = campo(larghezze[2], 0);
        final nr = indici[k] + i;
        if (xref.containsKey(nr)) continue;
        switch (tipo) {
          case 1:
            xref[nr] = VoceXref(TipoVoce.nelFile, a, b);
          case 2:
            xref[nr] = VoceXref(TipoVoce.compressa, a, b);
          default:
            xref[nr] = const VoceXref(TipoVoce.libera, 0, 0);
        }
      }
    }
    return d;
  }

  /// Ricostruzione: si cercano tutti i "n g obj" nel file (come fa Acrobat con i file danneggiati).
  void _ricostruisci() {
    ricostruito = true;
    xref.clear();
    _cache.clear();
    final trovatiTrailer = <PdfDizionario>[];
    final re = RegExp(r'(\d{1,10})\s+(\d{1,5})\s+obj\b');
    // per efficienza si lavora su un testo latin1 del file
    final testo = latin1.decode(dati, allowInvalid: true);
    for (final m in re.allMatches(testo)) {
      // l'inizio deve essere preceduto da uno spazio o dall'inizio del file
      if (m.start > 0 && !eSpazio(dati[m.start - 1]) && !eDelimitatore(dati[m.start - 1])) continue;
      final nr = int.parse(m.group(1)!);
      final gen = int.parse(m.group(2)!);
      xref[nr] = VoceXref(TipoVoce.nelFile, m.start, gen); // l'ultimo vince (aggiornamenti incrementali)
    }
    for (final m in RegExp(r'trailer\s*<<').allMatches(testo)) {
      final an = Analizzatore(Lessico(dati, m.start + 7));
      final t = an.oggetto();
      if (t is PdfDizionario) trovatiTrailer.add(t);
    }
    // stream di oggetti: i loro contenuti vanno aggiunti
    final numeri = xref.keys.toList();
    for (final n in numeri) {
      final o = leggi(n);
      if (o is PdfStream && o.dizionario.nome('Type') == 'ObjStm') {
        final elenco = _elencoStreamOggetti(o);
        for (var k = 0; k < elenco.length; k++) {
          final numInterno = elenco[k].$1;
          if (!xref.containsKey(numInterno)) xref[numInterno] = VoceXref(TipoVoce.compressa, n, k);
        }
      } else if (o is PdfStream && o.dizionario.nome('Type') == 'XRef') {
        trovatiTrailer.add(o.dizionario);
      }
    }
    trailer = PdfDizionario();
    for (final t in trovatiTrailer) {
      t.voci.forEach((k, v) {
        if (k == 'Root' || k == 'Info' || k == 'ID' || k == 'Encrypt') trailer.voci[k] = v;
      });
    }
    if (radice == null) {
      // si cerca il catalogo tra gli oggetti
      for (final n in xref.keys) {
        final o = leggi(n);
        if (o is PdfDizionario && o.nome('Type') == 'Catalog' && o['Pages'] != null) {
          trailer['Root'] = PdfRif(n, _generazioni[n] ?? 0);
          break;
        }
      }
    }
    if (radice == null) throw ErrorePdf('Il file è troppo danneggiato: catalogo non trovato');
  }

  void _preparaCifratura(String password) {
    final enc = risolvi(trailer['Encrypt']);
    if (enc is! PdfDizionario) return;
    final idArr = risolvi(trailer['ID']);
    final id0 = idArr is PdfArray && idArr.length > 0 && idArr[0] is PdfStringa ? (idArr[0] as PdfStringa).byte : Uint8List(0);
    final g = GestoreSicurezza.apri(enc, id0, password);
    if (g == null) throw PasswordRichiesta(password.isNotEmpty);
    sicurezza = g;
    _elenchiObjStm.clear();
    _datiObjStm.clear();
    _cache.clear(); // gli oggetti letti prima (xref, Encrypt) vanno riletti decifrati
  }

  void _controlla() {
    _prossimoNumero = max(xref.keys.fold<int>(0, max), trailer['Size'].intero ?? 0);
    if (_prossimoNumero < 1) _prossimoNumero = 1;
    // il numero di partenza deve essere libero
    while (xref.containsKey(_prossimoNumero) && xref[_prossimoNumero]!.tipo != TipoVoce.libera) {
      _prossimoNumero++;
    }
  }

  /// Legge l'oggetto alla posizione p: restituisce (numero, oggetto) oppure null.
  (int, PdfOggetto)? _leggiOggettoA(int p, int? atteso) {
    final l = Lessico(dati, p);
    final a = l.prossimo(), b = l.prossimo(), c = l.prossimo();
    if (a.tipo != TipoSimbolo.numero || b.tipo != TipoSimbolo.numero || c.tipo != TipoSimbolo.parola || c.valore != 'obj') {
      return null;
    }
    final nr = (a.valore as num).toInt();
    if (atteso != null && nr != atteso) return null;
    _generazioni[nr] = (b.valore as num).toInt();
    final an = Analizzatore(l, risolviLunghezza: (o) {
      final v = risolvi(o);
      return v.intero;
    });
    final o = an.oggetto() ?? PdfNull.istanza;
    return (nr, o);
  }

  final Map<int, List<(int, int)>> _elenchiObjStm = {};
  final Map<int, Uint8List> _datiObjStm = {};

  List<(int, int)> _elencoStreamOggetti(PdfStream s) {
    final d = datiStream(s);
    final n = s.dizionario['N'].intero ?? 0;
    final l = Lessico(d);
    final out = <(int, int)>[];
    for (var i = 0; i < n; i++) {
      final a = l.prossimo(), b = l.prossimo();
      if (a.tipo != TipoSimbolo.numero || b.tipo != TipoSimbolo.numero) break;
      out.add(((a.valore as num).toInt(), (b.valore as num).toInt()));
    }
    return out;
  }

  final Set<int> _inLettura = {};

  /// Legge l'oggetto indiretto [nr] (già decifrato).
  PdfOggetto leggi(int nr) {
    final m = modificati[nr];
    if (m != null) return m;
    if (eliminati.contains(nr)) return PdfNull.istanza;
    final c = _cache[nr];
    if (c != null) return c;
    final v = xref[nr];
    if (v == null || v.tipo == TipoVoce.libera) return PdfNull.istanza;
    if (!_inLettura.add(nr)) return PdfNull.istanza; // riferimento circolare
    try {
      PdfOggetto o = PdfNull.istanza;
      if (v.tipo == TipoVoce.nelFile) {
        var r = v.posizione < dati.length ? _leggiOggettoA(v.posizione, nr) : null;
        if (r == null) {
          // posizione sbagliata: si cerca "nr gen obj" nelle vicinanze e poi in tutto il file
          final chiave = '$nr ${v.gen} obj';
          var q = cerca(dati, chiave, max(0, v.posizione - 1024), min(dati.length, v.posizione + 1024));
          if (q < 0) q = cerca(dati, chiave);
          while (q > 0 && !eSpazio(dati[q - 1]) && !eDelimitatore(dati[q - 1])) {
            q = cerca(dati, chiave, q + 1);
          }
          if (q >= 0) r = _leggiOggettoA(q, nr);
        }
        if (r != null) {
          o = r.$2;
          final g = sicurezza;
          if (g != null && !_eDizionarioCifratura(nr)) {
            o = g.trasforma(o, nr, v.gen, cifrare: false);
          }
        }
      } else {
        final numStm = v.posizione;
        var elenco = _elenchiObjStm[numStm];
        var d = _datiObjStm[numStm];
        if (elenco == null || d == null) {
          final s = leggi(numStm);
          if (s is PdfStream) {
            elenco = _elencoStreamOggetti(s);
            d = datiStream(s);
            _elenchiObjStm[numStm] = elenco;
            _datiObjStm[numStm] = d;
          }
        }
        if (elenco != null && d != null) {
          final s = leggi(numStm) as PdfStream;
          final primo = s.dizionario['First'].intero ?? 0;
          var idx = v.gen;
          if (idx >= elenco.length || elenco[idx].$1 != nr) {
            idx = elenco.indexWhere((e) => e.$1 == nr);
          }
          if (idx >= 0) {
            final an = Analizzatore(Lessico(d, primo + elenco[idx].$2));
            o = an.oggetto() ?? PdfNull.istanza;
          }
        }
      }
      _cache[nr] = o;
      return o;
    } finally {
      _inLettura.remove(nr);
    }
  }

  bool _eDizionarioCifratura(int nr) {
    final e = trailer['Encrypt'];
    return e is PdfRif && e.numero == nr;
  }

  /// Segue i riferimenti indiretti.
  PdfOggetto risolvi(PdfOggetto? o) {
    var x = o;
    var giri = 0;
    while (x is PdfRif && giri++ < 32) {
      x = leggi(x.numero);
    }
    return x ?? PdfNull.istanza;
  }

  PdfDizionario? dizionario(PdfOggetto? o) {
    final r = risolvi(o);
    if (r is PdfDizionario) return r;
    if (r is PdfStream) return r.dizionario;
    return null;
  }

  PdfArray? array(PdfOggetto? o) {
    final r = risolvi(o);
    return r is PdfArray ? r : null;
  }

  num? numero(PdfOggetto? o) => risolvi(o).numero;

  /// Dati decodificati di uno stream (filtri non di immagine).
  Uint8List datiStream(PdfStream s) {
    final filtri = nomiFiltri(s.dizionario);
    if (filtri.isEmpty) return s.grezzo;
    final p = parametriFiltri(s.dizionario, filtri.length, risolvi);
    return decodifica(s.grezzo, filtri, p).dati;
  }

  Decodificato datiStreamImmagine(PdfStream s) {
    final filtri = nomiFiltri(s.dizionario);
    final p = parametriFiltri(s.dizionario, filtri.length, risolvi);
    return decodifica(s.grezzo, filtri, p);
  }

  /// Crea uno stream compresso con i dati indicati.
  PdfStream nuovoStream(Uint8List d, {PdfDizionario? diz, bool comprimi = true}) {
    final dz = diz ?? PdfDizionario();
    if (comprimi && d.length > 32) {
      final c = deflate(d);
      dz['Filter'] = const PdfNome('FlateDecode');
      dz.rimuovi('DecodeParms');
      dz['Length'] = PdfNumero(c.length);
      return PdfStream(dz, c);
    }
    dz.rimuovi('Filter');
    dz.rimuovi('DecodeParms');
    dz['Length'] = PdfNumero(d.length);
    return PdfStream(dz, d);
  }

  /// Sostituisce i dati di uno stream esistente (indiretto).
  void impostaStream(PdfRif rif, Uint8List d, {bool comprimi = true}) {
    final s = risolvi(rif);
    final diz = s is PdfStream ? s.dizionario.copia() : PdfDizionario();
    diz.rimuovi('DL');
    imposta(rif, nuovoStream(d, diz: diz, comprimi: comprimi));
  }

  // -------------------------------------------------------------------------
  // Modifica

  PdfDizionario? get radice => dizionario(trailer['Root']);
  PdfDizionario? get info => dizionario(trailer['Info']);

  /// Registra un nuovo oggetto indiretto.
  PdfRif aggiungi(PdfOggetto o) {
    while (xref.containsKey(_prossimoNumero) && xref[_prossimoNumero]!.tipo != TipoVoce.libera || modificati.containsKey(_prossimoNumero)) {
      _prossimoNumero++;
    }
    final n = _prossimoNumero++;
    modificati[n] = o;
    eliminati.remove(n);
    return PdfRif(n, 0);
  }

  /// Sostituisce l'oggetto indiretto.
  void imposta(PdfRif r, PdfOggetto o) {
    modificati[r.numero] = o;
    eliminati.remove(r.numero);
    _cache.remove(r.numero);
  }

  /// Segna come modificato un oggetto che è stato cambiato "sul posto" (es. un dizionario della cache).
  void segnaModificato(PdfRif r) {
    final o = leggi(r.numero);
    modificati[r.numero] = o;
  }

  void elimina(PdfRif r) {
    modificati.remove(r.numero);
    _cache.remove(r.numero);
    eliminati.add(r.numero);
  }

  bool get modificato => modificati.isNotEmpty || eliminati.isNotEmpty;

  /// Fotografia delle modifiche, per annullare e ripetere.
  StatoModifiche fotografa() => StatoModifiche(Map.of(modificati), Set.of(eliminati), trailer.copia(), _prossimoNumero, sicurezza);

  void ripristina(StatoModifiche s) {
    modificati
      ..clear()
      ..addAll(s.modificati);
    eliminati
      ..clear()
      ..addAll(s.eliminati);
    trailer = s.trailer.copia();
    _prossimoNumero = s.prossimo;
    sicurezza = s.sicurezza;
    _cache.clear();
  }

  /// Numero di generazione attuale dell'oggetto.
  int generazione(int nr) => modificati.containsKey(nr) && !xref.containsKey(nr) ? 0 : (xref[nr]?.gen ?? 0);

  // -------------------------------------------------------------------------
  // Salvataggio

  Uint8List _idNuovo() {
    final r = Random.secure();
    return Uint8List.fromList(List.generate(16, (_) => r.nextInt(256)));
  }

  PdfArray _id() {
    final vecchio = risolvi(trailer['ID']);
    if (vecchio is PdfArray && vecchio.length >= 2 && vecchio[0] is PdfStringa) {
      return PdfArray([vecchio[0], PdfStringa(_idNuovo(), esadecimale: true)]);
    }
    final n = PdfStringa(_idNuovo(), esadecimale: true);
    return PdfArray([n, n]);
  }

  Uint8List _corpoOggetto(int nr, int gen, PdfOggetto o, {bool cifra = true}) {
    var x = o;
    final g = sicurezza;
    if (g != null && cifra) {
      x = g.trasforma(o, nr, gen, cifrare: true);
    }
    if (x is PdfStream) {
      x.dizionario['Length'] = PdfNumero(x.grezzo.length);
    }
    final s = Scrittore();
    s.ascii('$nr $gen obj\n');
    s.oggetto(x);
    s.ascii('\nendobj\n');
    return s.prendi();
  }

  /// Salvataggio incrementale: si aggiungono in coda solo gli oggetti cambiati.
  /// È il modo che conserva le firme digitali già presenti.
  Uint8List salvaIncrementale() {
    if (dati.isEmpty || ricostruito || _posXrefOriginale < 0) return salvaCompleto();
    if (!modificato) return dati;
    final out = BytesBuilder(copy: false);
    out.add(dati);
    if (dati.isNotEmpty && dati.last != 0x0A) out.add([0x0A]);
    final posizioni = <int, (int, int)>{};
    final numeri = modificati.keys.toList()..sort();
    for (final n in numeri) {
      final gen = xref[n]?.tipo == TipoVoce.nelFile ? xref[n]!.gen : 0;
      posizioni[n] = (out.length, gen);
      final enc = trailer['Encrypt'];
      out.add(_corpoOggetto(n, gen, modificati[n]!, cifra: !(enc is PdfRif && enc.numero == n)));
    }
    final size = max(_prossimoNumero, [...numeri, ...eliminati, 0].reduce(max) + 1);
    final nuovoTrailer = trailer.copia();
    nuovoTrailer['Size'] = PdfNumero(size);
    nuovoTrailer['Prev'] = PdfNumero(_posXrefOriginale);
    nuovoTrailer['ID'] = _id();
    final posXref = out.length;
    // se il file usava stream di riferimenti, si aggiunge uno stream; altrimenti una tabella
    final usaStream = _usaStreamXref();
    if (usaStream) {
      out.add(_streamXref(posizioni, eliminati, nuovoTrailer, size, posXref));
    } else {
      final s = StringBuffer('xref\n');
      final tutti = {...posizioni.keys, ...eliminati}.toList()..sort();
      var i = 0;
      while (i < tutti.length) {
        var j = i;
        while (j + 1 < tutti.length && tutti[j + 1] == tutti[j] + 1) {
          j++;
        }
        s.write('${tutti[i]} ${j - i + 1}\n');
        for (var k = i; k <= j; k++) {
          final p = posizioni[tutti[k]];
          if (p != null) {
            s.write('${p.$1.toString().padLeft(10, '0')} ${p.$2.toString().padLeft(5, '0')} n\r\n');
          } else {
            s.write('0000000000 ${((xref[tutti[k]]?.gen ?? 0) + 1).toString().padLeft(5, '0')} f\r\n');
          }
        }
        i = j + 1;
      }
      out.add(latin1.encode(s.toString()));
      out.add(latin1.encode('trailer\n'));
      out.add(serializza(nuovoTrailer));
      out.add(latin1.encode('\nstartxref\n$posXref\n%%EOF\n'));
    }
    return out.toBytes();
  }

  bool _usaStreamXref() {
    final l = Lessico(dati, _posXrefOriginale);
    final t = l.prossimo();
    return !(t.tipo == TipoSimbolo.parola && t.valore == 'xref');
  }

  Uint8List _streamXref(Map<int, (int, int)> posizioni, Set<int> liberi, PdfDizionario trailer, int size, int posXref) {
    final numXref = size;
    final tutti = {...posizioni.keys, ...liberi, numXref}.toList()..sort();
    final righe = BytesBuilder();
    final indici = <int>[];
    var i = 0;
    while (i < tutti.length) {
      var j = i;
      while (j + 1 < tutti.length && tutti[j + 1] == tutti[j] + 1) {
        j++;
      }
      indici.addAll([tutti[i], j - i + 1]);
      for (var k = i; k <= j; k++) {
        final n = tutti[k];
        final p = n == numXref ? (posXref, 0) : posizioni[n];
        if (p != null) {
          righe.add([1, (p.$1 >> 24) & 0xFF, (p.$1 >> 16) & 0xFF, (p.$1 >> 8) & 0xFF, p.$1 & 0xFF, p.$2 & 0xFF]);
        } else {
          righe.add([0, 0, 0, 0, 0, ((xref[n]?.gen ?? 0) + 1) & 0xFF]);
        }
      }
      i = j + 1;
    }
    final d = trailer.copia();
    d['Type'] = const PdfNome('XRef');
    d['Size'] = PdfNumero(numXref + 1);
    d['W'] = PdfArray.numeri([1, 4, 1]);
    d['Index'] = PdfArray.numeri(indici);
    final compressi = deflate(righe.toBytes());
    d['Filter'] = const PdfNome('FlateDecode');
    d['Length'] = PdfNumero(compressi.length);
    final s = Scrittore();
    s.ascii('$numXref 0 obj\n');
    s.oggetto(PdfStream(d, compressi));
    s.ascii('\nendobj\nstartxref\n$posXref\n%%EOF\n');
    return s.prendi();
  }

  /// Oggetti raggiungibili dal trailer (quelli non raggiungibili si possono scartare).
  Set<int> raggiungibili() {
    final visti = <int>{};
    final pila = <PdfOggetto>[trailer];
    while (pila.isNotEmpty) {
      final o = pila.removeLast();
      if (o is PdfRif) {
        if (visti.add(o.numero)) pila.add(leggi(o.numero));
      } else if (o is PdfArray) {
        pila.addAll(o.elementi);
      } else if (o is PdfStream) {
        pila.add(o.dizionario);
      } else if (o is PdfDizionario) {
        pila.addAll(o.voci.values);
      }
    }
    return visti;
  }

  /// Salvataggio completo: riscrive il file da capo, toglie gli oggetti inutili,
  /// e (se [compatto]) mette gli oggetti piccoli in stream di oggetti compressi.
  Uint8List salvaCompleto({bool compatto = true, bool rinumera = true, bool senzaCifratura = false}) {
    final vivi = raggiungibili().toList()..sort();
    // rinumerazione 1..n per un file più ordinato
    final mappa = <int, int>{};
    if (rinumera) {
      for (var i = 0; i < vivi.length; i++) {
        mappa[vivi[i]] = i + 1;
      }
    } else {
      for (final n in vivi) {
        mappa[n] = n;
      }
    }
    PdfOggetto rinomina(PdfOggetto o) {
      if (o is PdfRif) {
        final n = mappa[o.numero];
        return n == null ? PdfNull.istanza : PdfRif(n, 0);
      }
      if (o is PdfArray) return PdfArray([for (final e in o.elementi) rinomina(e)]);
      if (o is PdfStream) return PdfStream(rinomina(o.dizionario) as PdfDizionario, o.grezzo);
      if (o is PdfDizionario) {
        final d = PdfDizionario();
        o.voci.forEach((k, v) => d.voci[k] = rinomina(v));
        return d;
      }
      return o;
    }

    final encRif = trailer['Encrypt'];
    final numEnc = encRif is PdfRif ? mappa[encRif.numero] : null;
    final g = senzaCifratura ? null : sicurezza;
    final out = BytesBuilder(copy: false);
    out.add(latin1.encode('%PDF-${_versioneUscita(compatto)}\n'));
    out.add([0x25, 0xE2, 0xE3, 0xCF, 0xD3, 0x0A]);
    final posizioni = <int, (int, int)>{}; // numero → (tipo 1: posizione, 0) | (tipo 2: stm, indice)
    final compresse = <int, (int, int)>{};
    final daComprimere = <int, PdfOggetto>{};
    final maxN = mappa.values.fold<int>(0, max);
    var prossimo = maxN + 1;
    for (final vecchio in vivi) {
      final n = mappa[vecchio]!;
      final o = rinomina(leggi(vecchio));
      final comprimibile = compatto && o is! PdfStream && n != numEnc && g == null && !(o is PdfDizionario && o.contiene('ByteRange'));
      if (comprimibile) {
        daComprimere[n] = o;
      } else {
        posizioni[n] = (out.length, 0);
        out.add(_corpoOggetto(n, 0, o, cifra: g != null && n != numEnc));
      }
    }
    if (daComprimere.isNotEmpty) {
      // stream di oggetti da al massimo 200 oggetti ciascuno
      final chiavi = daComprimere.keys.toList();
      for (var i = 0; i < chiavi.length; i += 200) {
        final gruppo = chiavi.sublist(i, min(i + 200, chiavi.length));
        final intestazione = StringBuffer();
        final corpo = BytesBuilder(copy: false);
        final numStm = prossimo++;
        for (var k = 0; k < gruppo.length; k++) {
          intestazione.write('${gruppo[k]} ${corpo.length} ');
          corpo.add(serializza(daComprimere[gruppo[k]]!));
          corpo.add([0x0A]);
          compresse[gruppo[k]] = (numStm, k);
        }
        final testa = latin1.encode('${intestazione.toString()}\n');
        final tutto = Uint8List.fromList([...testa, ...corpo.toBytes()]);
        final c = deflate(tutto);
        final diz = PdfDizionario({
          'Type': const PdfNome('ObjStm'),
          'N': PdfNumero(gruppo.length),
          'First': PdfNumero(testa.length),
          'Filter': const PdfNome('FlateDecode'),
          'Length': PdfNumero(c.length),
        });
        posizioni[numStm] = (out.length, 0);
        final s = Scrittore();
        s.ascii('$numStm 0 obj\n');
        s.oggetto(PdfStream(diz, c));
        s.ascii('\nendobj\n');
        out.add(s.prendi());
      }
    }
    final nuovoTrailer = PdfDizionario();
    for (final k in ['Root', 'Info', if (g != null) 'Encrypt']) {
      final v = trailer[k];
      if (v != null) nuovoTrailer[k] = rinomina(v);
    }
    nuovoTrailer['ID'] = _id();
    final posXref = out.length;
    if (compatto && g == null) {
      final numXref = prossimo++;
      final righe = BytesBuilder();
      righe.add([0, 0, 0, 0, 0, 0xFF]);
      for (var n = 1; n <= numXref; n++) {
        final p = posizioni[n];
        final c = compresse[n];
        if (n == numXref) {
          righe.add([1, (posXref >> 24) & 0xFF, (posXref >> 16) & 0xFF, (posXref >> 8) & 0xFF, posXref & 0xFF, 0]);
        } else if (p != null) {
          righe.add([1, (p.$1 >> 24) & 0xFF, (p.$1 >> 16) & 0xFF, (p.$1 >> 8) & 0xFF, p.$1 & 0xFF, 0]);
        } else if (c != null) {
          righe.add([2, (c.$1 >> 24) & 0xFF, (c.$1 >> 16) & 0xFF, (c.$1 >> 8) & 0xFF, c.$1 & 0xFF, c.$2 & 0xFF]);
        } else {
          righe.add([0, 0, 0, 0, 0, 0]);
        }
      }
      // indice > 255 nello stesso stream: serve un campo più largo
      final maxIdx = compresse.values.fold<int>(0, (a, c) => max(a, c.$2));
      Uint8List dati = righe.toBytes();
      var w = [1, 4, 1];
      if (maxIdx > 255) {
        w = [1, 4, 2];
        final r2 = BytesBuilder();
        for (var i = 0; i < dati.length; i += 6) {
          final tipo = dati[i];
          var ultimo = dati[i + 5];
          if (tipo == 2) {
            final n = i ~/ 6;
            ultimo = compresse[n]!.$2;
          }
          r2.add([...dati.sublist(i, i + 5), (ultimo >> 8) & 0xFF, ultimo & 0xFF]);
        }
        dati = r2.toBytes();
      }
      final colonne = w.reduce((a, b) => a + b);
      final c = deflate(predittorePngSu(dati, colonne));
      final d = nuovoTrailer.copia();
      d['Type'] = const PdfNome('XRef');
      d['Size'] = PdfNumero(numXref + 1);
      d['W'] = PdfArray.numeri(w);
      d['Filter'] = const PdfNome('FlateDecode');
      d['DecodeParms'] = PdfDizionario({'Predictor': const PdfNumero(12), 'Columns': PdfNumero(colonne)});
      d['Length'] = PdfNumero(c.length);
      final s = Scrittore();
      s.ascii('$numXref 0 obj\n');
      s.oggetto(PdfStream(d, c));
      s.ascii('\nendobj\nstartxref\n$posXref\n%%EOF\n');
      out.add(s.prendi());
    } else {
      final size = prossimo;
      final s = StringBuffer('xref\n0 $size\n0000000000 65535 f\r\n');
      for (var n = 1; n < size; n++) {
        final p = posizioni[n];
        if (p != null) {
          s.write('${p.$1.toString().padLeft(10, '0')} 00000 n\r\n');
        } else {
          s.write('0000000000 00001 f\r\n');
        }
      }
      nuovoTrailer['Size'] = PdfNumero(size);
      out.add(latin1.encode(s.toString()));
      out.add(latin1.encode('trailer\n'));
      out.add(serializza(nuovoTrailer));
      out.add(latin1.encode('\nstartxref\n$posXref\n%%EOF\n'));
    }
    return out.toBytes();
  }

  String _versioneUscita(bool compatto) {
    final v = double.tryParse(versione) ?? 1.4;
    if (compatto && v < 1.5) return '1.7';
    return versione;
  }

  /// Rilegge il documento dai byte salvati (dopo il salvataggio le posizioni cambiano).
  static PdfDocumento ricarica(Uint8List salvato, {String password = ''}) => PdfDocumento.apri(salvato, password: password);
}
