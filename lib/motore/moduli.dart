// Moduli interattivi (AcroForm, §12.7): lettura dei campi, compilazione con aspetto ridisegnato.

import 'dart:math' as math;
import 'dart:typed_data';

import 'contenuto.dart';
import 'documento.dart';
import 'font/font.dart';
import 'font/testo_standard.dart';
import 'oggetti.dart';
import 'pagine.dart';
import 'scrittore.dart';

enum TipoCampo { testo, casella, scelta, elenco, pulsante, radio, firma }

class WidgetCampo {
  final PdfRif rif;
  final int pagina;
  final Rettangolo rettangolo;

  /// Per caselle e pulsanti di scelta: nome dello stato "acceso" (es. /Yes, /Sì, /1).
  final String? statoAcceso;
  WidgetCampo(this.rif, this.pagina, this.rettangolo, this.statoAcceso);
}

class Campo {
  final PdfDocumento doc;
  final PdfRif rif;
  final String nome;
  final TipoCampo tipo;
  final int flag;
  final List<WidgetCampo> widget;
  Campo(this.doc, this.rif, this.nome, this.tipo, this.flag, this.widget);

  PdfDizionario get d => doc.dizionario(rif) ?? PdfDizionario();
  PdfOggetto? ereditato(String k) {
    PdfDizionario? x = d;
    var giri = 0;
    while (x != null && giri++ < 32) {
      if (x[k] != null) return doc.risolvi(x[k]);
      x = doc.dizionario(x['Parent']);
    }
    return null;
  }

  bool get solaLettura => (flag & 1) != 0;
  bool get obbligatorio => (flag & 2) != 0;
  bool get multiriga => (flag & 4096) != 0;
  bool get password => (flag & 8192) != 0;
  bool get pettine => (flag & 16777216) != 0;
  bool get modificabile => (flag & 262144) != 0;
  bool get selezioneMultipla => (flag & 2097152) != 0;
  int? get lunghezzaMassima => ereditato('MaxLen').intero;
  String get nomeBreve => nome.split('.').last;

  String? get tooltip {
    final t = ereditato('TU');
    return t is PdfStringa ? t.testo : null;
  }

  /// Valore attuale come testo (per le caselle: stato scelto o "Off").
  String get valore {
    final v = ereditato('V');
    if (v is PdfStringa) return v.testo;
    if (v is PdfNome) return v.nome;
    if (v is PdfArray) return v.elementi.map((e) => e is PdfStringa ? e.testo : (e is PdfNome ? e.nome : '')).join(', ');
    return '';
  }

  List<String> get valoriMultipli {
    final v = ereditato('V');
    if (v is PdfArray) return [for (final e in v.elementi) if (e is PdfStringa) e.testo];
    final s = valore;
    return s.isEmpty ? const [] : [s];
  }

  bool get selezionata => tipo == TipoCampo.casella && valore.isNotEmpty && valore != 'Off';

  /// Opzioni di un elenco o menu: (valore esportato, testo mostrato).
  List<(String, String)> get opzioni {
    final o = ereditato('Opt');
    if (o is! PdfArray) return const [];
    return [
      for (final e in o.elementi)
        if (doc.risolvi(e) is PdfArray)
          (_t((doc.risolvi(e) as PdfArray)[0]), _t((doc.risolvi(e) as PdfArray).length > 1 ? (doc.risolvi(e) as PdfArray)[1] : (doc.risolvi(e) as PdfArray)[0]))
        else
          (_t(e), _t(e)),
    ];
  }

  String _t(PdfOggetto o) {
    final v = doc.risolvi(o);
    return v is PdfStringa ? v.testo : (v is PdfNome ? v.nome : '');
  }

  /// Aspetto predefinito: nome del font, dimensione (0 = automatica), colore.
  (String, double, List<double>) get aspettoTesto {
    var da = ereditato('DA');
    da ??= doc.risolvi(doc.dizionario(doc.radice?['AcroForm'])?['DA']);
    final s = da is PdfStringa ? da.latino : '/Helv 0 Tf 0 g';
    var font = 'Helv';
    var dim = 0.0;
    var colore = <double>[0];
    final ops = leggiContenuto(Uint8List.fromList(s.codeUnits));
    for (final op in ops) {
      if (op.operatore == 'Tf') {
        font = op.nome(0) ?? 'Helv';
        dim = op.d(1);
      } else if (op.operatore == 'g') {
        colore = [op.d(0)];
      } else if (op.operatore == 'rg') {
        colore = [op.d(0), op.d(1), op.d(2)];
      } else if (op.operatore == 'k') {
        colore = [op.d(0), op.d(1), op.d(2), op.d(3)];
      }
    }
    return (font, dim, colore);
  }

  int get allineamento => ereditato('Q').intero ?? 0;
}

extension Moduli on PdfDocumento {
  PdfDizionario? get acroForm => dizionario(radice?['AcroForm']);

  bool get haModulo => (array(acroForm?['Fields'])?.length ?? 0) > 0;

  /// Campi del modulo (solo i campi "terminali", quelli che hanno un valore e dei widget).
  List<Campo> campi() {
    final af = acroForm;
    if (af == null) return const [];
    final pg = pagine();
    final perPagina = <int, int>{for (var i = 0; i < pg.length; i++) pg[i].rif.numero: i};
    // widget senza /P: si cerca la pagina che li elenca
    final paginaDiWidget = <int, int>{};
    for (var i = 0; i < pg.length; i++) {
      for (final r in pg[i].annotazioniRif) {
        paginaDiWidget[r.numero] = i;
      }
    }
    final out = <Campo>[];
    final visti = <int>{};
    void visita(PdfOggetto? nodo, String prefisso, String? ftEreditato, int ffEreditato, int prof) {
      if (nodo is! PdfRif || prof > 32 || !visti.add(nodo.numero)) return;
      final d = dizionario(nodo);
      if (d == null) return;
      final t = risolvi(d['T']);
      final parte = t is PdfStringa ? t.testo : '';
      final nome = parte.isEmpty ? prefisso : (prefisso.isEmpty ? parte : '$prefisso.$parte');
      final ft = d.nome('FT') ?? ftEreditato;
      final ff = risolvi(d['Ff']).intero ?? ffEreditato;
      final kids = array(d['Kids']);
      // figli che sono campi (hanno /T) o solo widget
      final figliCampo = <PdfOggetto>[];
      final widget = <PdfRif>[];
      if (kids != null) {
        for (final k in kids.elementi) {
          final kd = dizionario(k);
          if (kd == null || k is! PdfRif) continue;
          if (kd['T'] != null || (kd.nome('Subtype') != 'Widget' && kd['Kids'] != null)) {
            figliCampo.add(k);
          } else {
            widget.add(k);
          }
        }
      }
      if (d.nome('Subtype') == 'Widget' || (kids == null && d['Rect'] != null)) widget.add(nodo);
      for (final f in figliCampo) {
        visita(f, nome, ft, ff, prof + 1);
      }
      if (widget.isEmpty || ft == null) return;
      final tipo = switch (ft) {
        'Tx' => TipoCampo.testo,
        'Ch' => (ff & 131072) != 0 ? TipoCampo.scelta : TipoCampo.elenco,
        'Sig' => TipoCampo.firma,
        _ => (ff & 65536) != 0 ? TipoCampo.pulsante : ((ff & 32768) != 0 ? TipoCampo.radio : TipoCampo.casella),
      };
      final ws = <WidgetCampo>[];
      for (final w in widget) {
        final wd = dizionario(w)!;
        final p = wd['P'];
        final idx = (p is PdfRif ? perPagina[p.numero] : null) ?? paginaDiWidget[w.numero] ?? -1;
        if (idx < 0) continue;
        String? acceso;
        final ap = dizionario(dizionario(wd['AP'])?['N']);
        if (ap != null) {
          for (final k in ap.voci.keys) {
            if (k != 'Off') acceso = k;
          }
        }
        ws.add(WidgetCampo(w, idx, Rettangolo.da(risolvi(wd['Rect'])) ?? const Rettangolo(0, 0, 0, 0), acceso));
      }
      if (ws.isNotEmpty) out.add(Campo(this, nodo, nome, tipo, ff, ws));
    }

    for (final f in array(af['Fields'])?.elementi ?? const <PdfOggetto>[]) {
      visita(f, '', null, 0, 0);
    }
    return out;
  }

  /// Imposta il valore di un campo di testo, di scelta o di elenco e ne ridisegna l'aspetto.
  void impostaTesto(Campo c, String valore) {
    final d = c.d.copia();
    d['V'] = PdfStringa.testo(valore);
    imposta(c.rif, d);
    for (final w in c.widget) {
      _aspettoTesto(c, w, valore);
    }
  }

  void impostaSceltaMultipla(Campo c, List<String> valori) {
    final d = c.d.copia();
    d['V'] = valori.length == 1 ? PdfStringa.testo(valori.first) : PdfArray([for (final v in valori) PdfStringa.testo(v)]);
    final opz = c.opzioni;
    d['I'] = PdfArray.numeri([for (var i = 0; i < opz.length; i++) if (valori.contains(opz[i].$1)) i]);
    imposta(c.rif, d);
    for (final w in c.widget) {
      _aspettoElenco(c, w, valori);
    }
  }

  /// Casella di spunta: accesa o spenta. Pulsanti di scelta: accende il widget con quello stato e spegne gli altri.
  void impostaCasella(Campo c, String? statoAcceso) {
    final d = c.d.copia();
    d['V'] = PdfNome(statoAcceso ?? 'Off');
    imposta(c.rif, d);
    for (final w in c.widget) {
      final wd = (w.rif.numero == c.rif.numero ? dizionario(c.rif)! : dizionario(w.rif)!).copia();
      final acceso = statoAcceso != null && w.statoAcceso == statoAcceso;
      wd['AS'] = PdfNome(acceso ? statoAcceso : 'Off');
      if (w.rif.numero == c.rif.numero) wd['V'] = PdfNome(statoAcceso ?? 'Off');
      // caselle senza aspetto: se ne crea uno (segno di spunta)
      if (w.statoAcceso == null) {
        final stato = statoAcceso ?? 'Yes';
        wd['AP'] = PdfDizionario({'N': PdfDizionario({stato: _aspettoSpunta(w.rettangolo, c.tipo == TipoCampo.radio), 'Off': _aspettoVuoto(w.rettangolo)})});
        wd['AS'] = PdfNome(acceso || (c.tipo == TipoCampo.casella && statoAcceso != null) ? stato : 'Off');
      }
      imposta(w.rif, wd);
    }
  }

  PdfRif _aspettoVuoto(Rettangolo r) => aggiungi(nuovoStream(Uint8List(0),
      comprimi: false,
      diz: PdfDizionario({'Type': const PdfNome('XObject'), 'Subtype': const PdfNome('Form'), 'BBox': PdfArray.numeri([0, 0, r.larghezza, r.altezza])})));

  PdfRif _aspettoSpunta(Rettangolo r, bool radio) {
    final w = r.larghezza, h = r.altezza;
    final s = math.min(w, h);
    final b = StringBuffer('q 0 g ');
    if (radio) {
      final rr = s * 0.28;
      const k = 0.5523;
      final cx = w / 2, cy = h / 2;
      b.write('${formatoNumero(cx + rr)} ${formatoNumero(cy)} m '
          '${formatoNumero(cx + rr)} ${formatoNumero(cy + rr * k)} ${formatoNumero(cx + rr * k)} ${formatoNumero(cy + rr)} ${formatoNumero(cx)} ${formatoNumero(cy + rr)} c '
          '${formatoNumero(cx - rr * k)} ${formatoNumero(cy + rr)} ${formatoNumero(cx - rr)} ${formatoNumero(cy + rr * k)} ${formatoNumero(cx - rr)} ${formatoNumero(cy)} c '
          '${formatoNumero(cx - rr)} ${formatoNumero(cy - rr * k)} ${formatoNumero(cx - rr * k)} ${formatoNumero(cy - rr)} ${formatoNumero(cx)} ${formatoNumero(cy - rr)} c '
          '${formatoNumero(cx + rr * k)} ${formatoNumero(cy - rr)} ${formatoNumero(cx + rr)} ${formatoNumero(cy - rr * k)} ${formatoNumero(cx + rr)} ${formatoNumero(cy)} c f');
    } else {
      final x0 = (w - s) / 2, y0 = (h - s) / 2;
      b.write('${formatoNumero(s * 0.1)} w 1 J 1 j ${formatoNumero(x0 + s * 0.2)} ${formatoNumero(y0 + s * 0.52)} m '
          '${formatoNumero(x0 + s * 0.42)} ${formatoNumero(y0 + s * 0.25)} l ${formatoNumero(x0 + s * 0.8)} ${formatoNumero(y0 + s * 0.78)} l S');
    }
    b.write(' Q');
    return aggiungi(nuovoStream(Uint8List.fromList(b.toString().codeUnits),
        diz: PdfDizionario({'Type': const PdfNome('XObject'), 'Subtype': const PdfNome('Form'), 'BBox': PdfArray.numeri([0, 0, w, h])})));
  }

  /// Font da usare nell'aspetto: quello indicato dal campo se può scrivere il testo, altrimenti Helvetica.
  (String, PdfOggetto, PdfFont?) _fontAspetto(String nomeDa, String testo) {
    final dr = dizionario(acroForm?['DR']);
    final fonts = dizionario(dr?['Font']);
    final f = fonts?[nomeDa];
    if (f != null) {
      final fd = dizionario(f);
      if (fd != null) {
        final pf = PdfFont(this, fd, f is PdfRif ? f : null);
        if (pf.codificaTesto(testo) != null) return (nomeDa, f, pf);
      }
    }
    return (
      'CodexHelv',
      PdfDizionario({'Type': const PdfNome('Font'), 'Subtype': const PdfNome('Type1'), 'BaseFont': const PdfNome('Helvetica'), 'Encoding': const PdfNome('WinAnsiEncoding')}),
      null
    );
  }

  String _stringaFont(PdfFont? f, String testo) {
    if (f == null) return stringaPdf(testo);
    final b = f.codificaTesto(testo) ?? codificaInWinAnsi(testo);
    return latinoScritto(b);
  }

  double _larghezza(PdfFont? f, String testo, double dim) {
    if (f == null) return larghezzaStandard('Helvetica', testo, dim);
    final b = f.codificaTesto(testo);
    if (b == null) return larghezzaStandard('Helvetica', testo, dim);
    var w = 0.0;
    for (final g in f.decodifica(b)) {
      w += g.larghezza;
    }
    return w * dim / 1000;
  }

  String _colore(List<double> c) => switch (c.length) {
        3 => '${formatoNumero(c[0])} ${formatoNumero(c[1])} ${formatoNumero(c[2])} rg',
        4 => '${formatoNumero(c[0])} ${formatoNumero(c[1])} ${formatoNumero(c[2])} ${formatoNumero(c[3])} k',
        _ => '${formatoNumero(c.isEmpty ? 0 : c[0])} g',
      };

  void _aspettoTesto(Campo c, WidgetCampo w, String valore) {
    final wd = (dizionario(w.rif) ?? PdfDizionario()).copia();
    final r = Rettangolo.da(risolvi(wd['Rect'])) ?? w.rettangolo;
    final mk = dizionario(wd['MK']);
    final rot = (risolvi(mk?['R']).intero ?? 0) % 360;
    final larg = rot % 180 == 0 ? r.larghezza : r.altezza;
    final alt = rot % 180 == 0 ? r.altezza : r.larghezza;
    final (nomeDa, dimDa, colore) = c.aspettoTesto;
    var testo = c.password ? '•' * valore.length : valore;
    if (c.tipo == TipoCampo.scelta) {
      final o = c.opzioni.where((x) => x.$1 == valore).toList();
      if (o.isNotEmpty) testo = o.first.$2;
    }
    final (nomeFont, fontObj, pf) = _fontAspetto(nomeDa, testo);
    final bordo = risolvi(dizionario(wd['BS'])?['W']).reale ?? 1;
    final margine = 2.0 + (bordo > 0 ? bordo : 0);
    var dim = dimDa;
    final b = StringBuffer();
    // sfondo e bordo come indicati nel widget (MK)
    final bg = mk == null ? null : array(mk['BG']);
    final bc = mk == null ? null : array(mk['BC']);
    String? col(PdfArray? a, bool riempi) {
      if (a == null || a.length == 0) return null;
      final v = [for (final e in a.elementi) risolvi(e).reale ?? 0.0];
      final s = _colore(v);
      return riempi ? s : s.replaceAll(' rg', ' RG').replaceAll(' g', ' G').replaceAll(' k', ' K');
    }

    final cbg = col(bg, true), cbc = col(bc, false);
    if (cbg != null) b.write('$cbg 0 0 ${formatoNumero(larg)} ${formatoNumero(alt)} re f\n');
    if (cbc != null && bordo > 0) {
      b.write('$cbc ${formatoNumero(bordo)} w ${formatoNumero(bordo / 2)} ${formatoNumero(bordo / 2)} ${formatoNumero(larg - bordo)} ${formatoNumero(alt - bordo)} re S\n');
    }
    b.write('/Tx BMC q ${formatoNumero(margine / 2)} ${formatoNumero(margine / 2)} ${formatoNumero(larg - margine)} ${formatoNumero(alt - margine)} re W n BT /$nomeFont ');
    if (c.multiriga) {
      if (dim <= 0) dim = 10;
      // dimensione automatica: si riduce finché il testo sta nel riquadro
      if (dimDa <= 0) {
        for (dim = 12; dim > 4; dim -= 0.5) {
          final righe = righeStandard(testo, 'Helvetica', dim, larg - 2 * margine);
          if (righe.length * dim * 1.15 <= alt - 2 * margine) break;
        }
      }
      b.write('${formatoNumero(dim)} Tf ${_colore(colore)}\n');
      final righe = righeStandard(testo, 'Helvetica', dim, larg - 2 * margine);
      var y = alt - margine - dim * 0.9;
      for (final riga in righe) {
        final lw = _larghezza(pf, riga, dim);
        final x = switch (c.allineamento) { 1 => (larg - lw) / 2, 2 => larg - margine - lw, _ => margine };
        b.write('1 0 0 1 ${formatoNumero(x)} ${formatoNumero(y)} Tm ${_stringaFont(pf, riga)} Tj\n');
        y -= dim * 1.15;
      }
    } else if (c.pettine && (c.lunghezzaMassima ?? 0) > 0) {
      final n = c.lunghezzaMassima!;
      if (dim <= 0) dim = math.min(alt * 0.7, larg / n * 1.2);
      b.write('${formatoNumero(dim)} Tf ${_colore(colore)}\n');
      final cella = larg / n;
      final y = (alt - dim * 0.7) / 2;
      final car = testo.runes.toList();
      for (var i = 0; i < car.length && i < n; i++) {
        final ch = String.fromCharCode(car[i]);
        final x = i * cella + (cella - _larghezza(pf, ch, dim)) / 2;
        b.write('1 0 0 1 ${formatoNumero(x)} ${formatoNumero(y)} Tm ${_stringaFont(pf, ch)} Tj\n');
      }
    } else {
      if (dim <= 0) {
        dim = math.min(12, (alt - 2 * margine) * 0.78);
        final lw = _larghezza(pf, testo, dim);
        if (lw > larg - 2 * margine && lw > 0) dim = math.max(4, dim * (larg - 2 * margine) / lw);
      }
      b.write('${formatoNumero(dim)} Tf ${_colore(colore)}\n');
      final lw = _larghezza(pf, testo, dim);
      final x = switch (c.allineamento) { 1 => (larg - lw) / 2, 2 => larg - margine - lw, _ => margine };
      final y = (alt - dim * 0.72) / 2;
      b.write('1 0 0 1 ${formatoNumero(x)} ${formatoNumero(y)} Tm ${_stringaFont(pf, testo)} Tj\n');
    }
    b.write('ET Q EMC');
    final diz = PdfDizionario({
      'Type': const PdfNome('XObject'),
      'Subtype': const PdfNome('Form'),
      'BBox': PdfArray.numeri([0, 0, larg, alt]),
      'Resources': PdfDizionario({'Font': PdfDizionario({nomeFont: fontObj})}),
    });
    if (rot != 0) {
      final m = switch (rot) { 90 => [0, 1, -1, 0, alt, 0], 180 => [-1, 0, 0, -1, larg, alt], _ => [0, -1, 1, 0, 0, larg] };
      diz['Matrix'] = PdfArray.numeri(m);
    }
    final ap = aggiungi(nuovoStream(Uint8List.fromList(b.toString().codeUnits), diz: diz));
    wd['AP'] = PdfDizionario({'N': ap});
    if (w.rif.numero == c.rif.numero) wd['V'] = PdfStringa.testo(valore);
    imposta(w.rif, wd);
  }

  void _aspettoElenco(Campo c, WidgetCampo w, List<String> scelti) {
    final wd = (dizionario(w.rif) ?? PdfDizionario()).copia();
    final r = w.rettangolo;
    final (nomeDa, dimDa, colore) = c.aspettoTesto;
    final opz = c.opzioni;
    final (nomeFont, fontObj, pf) = _fontAspetto(nomeDa, opz.map((o) => o.$2).join());
    final dim = dimDa <= 0 ? 11.0 : dimDa;
    final riga = dim * 1.2;
    final b = StringBuffer('/Tx BMC q 1 1 ${formatoNumero(r.larghezza - 2)} ${formatoNumero(r.altezza - 2)} re W n\n');
    var y = r.altezza - 2 - riga;
    for (final (valore, testo) in opz) {
      if (y < -riga) break;
      if (scelti.contains(valore)) {
        b.write('0.6 0.75 0.95 rg 1 ${formatoNumero(y)} ${formatoNumero(r.larghezza - 2)} ${formatoNumero(riga)} re f\n');
      }
      b.write('BT /$nomeFont ${formatoNumero(dim)} Tf ${_colore(colore)} 1 0 0 1 3 ${formatoNumero(y + riga * 0.25)} Tm ${_stringaFont(pf, testo)} Tj ET\n');
      y -= riga;
    }
    b.write('Q EMC');
    final ap = aggiungi(nuovoStream(Uint8List.fromList(b.toString().codeUnits),
        diz: PdfDizionario({
          'Type': const PdfNome('XObject'),
          'Subtype': const PdfNome('Form'),
          'BBox': PdfArray.numeri([0, 0, r.larghezza, r.altezza]),
          'Resources': PdfDizionario({'Font': PdfDizionario({nomeFont: fontObj})}),
        })));
    wd['AP'] = PdfDizionario({'N': ap});
    imposta(w.rif, wd);
  }

  /// Azzera tutti i campi (ai valori predefiniti DV).
  void azzeraModulo() {
    for (final c in campi()) {
      final dv = c.ereditato('DV');
      if (c.tipo == TipoCampo.casella || c.tipo == TipoCampo.radio) {
        impostaCasella(c, dv is PdfNome && dv.nome != 'Off' ? dv.nome : null);
      } else if (c.tipo == TipoCampo.testo || c.tipo == TipoCampo.scelta) {
        impostaTesto(c, dv is PdfStringa ? dv.testo : '');
      } else if (c.tipo == TipoCampo.elenco) {
        impostaSceltaMultipla(c, dv is PdfStringa ? [dv.testo] : const []);
      }
    }
  }
}

/// Byte scritti come stringa letterale PDF.
String latinoScritto(Uint8List b) {
  final s = StringBuffer('(');
  for (final c in b) {
    if (c == 0x28 || c == 0x29 || c == 0x5C) {
      s.write('\\');
      s.writeCharCode(c);
    } else if (c < 0x20 || c > 0x7E) {
      s.write('\\${c.toRadixString(8).padLeft(3, '0')}');
    } else {
      s.writeCharCode(c);
    }
  }
  s.write(')');
  return s.toString();
}

