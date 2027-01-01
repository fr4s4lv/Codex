// Creazione di moduli (come «Prepara modulo» di Acrobat): campi nuovi, riconoscimento automatico,
// proprietà, formato, calcoli e convalida; appiattimento di moduli e commenti.

import 'dart:math' as math;
import 'dart:typed_data';

import 'contenuto.dart';
import 'documento.dart';
import 'elementi.dart';
import 'moduli.dart';
import 'oggetti.dart';
import 'pagine.dart';
import 'scrittore.dart';
import 'testo.dart';

enum NuovoCampo { testo, multiriga, casella, radio, menu, elenco, pulsante, firma, data, numero }

/// Formato dei valori (come le impostazioni «Formato» di Acrobat).
class FormatoCampo {
  final String tipo; // nessuno, numero, valuta, percentuale, data, ora
  final int decimali;
  final String simbolo; // per la valuta
  final String data; // modello della data, es. gg/mm/aaaa
  const FormatoCampo(this.tipo, {this.decimali = 2, this.simbolo = '€', this.data = 'dd/mm/yyyy'});
}

/// Calcolo di un campo dai valori di altri (SUM, AVG, PRD, MIN, MAX) o con una formula semplice.
class CalcoloCampo {
  final String operazione; // SUM, AVG, PRD, MIN, MAX, FORMULA
  final List<String> campi;
  final String formula;
  const CalcoloCampo(this.operazione, this.campi, {this.formula = ''});
}

extension CreazioneModuli on PdfDocumento {
  PdfDizionario _acroFormScrivibile() {
    final cat = radice!.copia();
    var af = dizionario(cat['AcroForm'])?.copia();
    final rifAf = cat['AcroForm'];
    af ??= PdfDizionario({'Fields': PdfArray()});
    // font predefinito dei campi
    final dr = dizionario(af['DR'])?.copia() ?? PdfDizionario();
    final fonts = dizionario(dr['Font'])?.copia() ?? PdfDizionario();
    if (!fonts.contiene('Helv')) {
      fonts['Helv'] = aggiungi(PdfDizionario({'Type': const PdfNome('Font'), 'Subtype': const PdfNome('Type1'), 'BaseFont': const PdfNome('Helvetica'), 'Encoding': const PdfNome('WinAnsiEncoding'), 'Name': const PdfNome('Helv')}));
    }
    if (!fonts.contiene('ZaDb')) fonts['ZaDb'] = aggiungi(PdfDizionario({'Type': const PdfNome('Font'), 'Subtype': const PdfNome('Type1'), 'BaseFont': const PdfNome('ZapfDingbats'), 'Name': const PdfNome('ZaDb')}));
    dr['Font'] = fonts;
    af['DR'] = dr;
    af['DA'] ??= PdfStringa.ascii('/Helv 0 Tf 0 g');
    if (rifAf is PdfRif) {
      imposta(rifAf, af);
    } else {
      final r = aggiungi(af);
      cat['AcroForm'] = r;
      imposta(trailer['Root'] as PdfRif, cat);
    }
    return af;
  }

  void _salvaAcroForm(PdfDizionario af) {
    final r = radice!['AcroForm'];
    if (r is PdfRif) imposta(r, af);
  }

  String nomeLibero(String base) {
    final esistenti = campi().map((c) => c.nome).toSet();
    if (!esistenti.contains(base)) return base;
    var i = 2;
    while (esistenti.contains('$base$i')) {
      i++;
    }
    return '$base$i';
  }

  /// Aggiunge un campo del modulo nella pagina. Per i pulsanti di scelta, [gruppo] è il nome comune
  /// e [valore] il valore esportato da questo pulsante.
  PdfRif aggiungiCampo(int pagina, NuovoCampo tipo, Rettangolo r,
      {String? nome, String? suggerimento, List<String> opzioni = const [], bool obbligatorio = false, String? gruppo, String valore = 'Sì', double dimensione = 0, int? lunghezzaMassima}) {
    final af = _acroFormScrivibile();
    final p = pagine()[pagina];
    final campi = List<PdfOggetto>.of(array(af['Fields'])?.elementi ?? const []);
    var ff = obbligatorio ? 2 : 0;
    String ft;
    switch (tipo) {
      case NuovoCampo.testo:
      case NuovoCampo.data:
      case NuovoCampo.numero:
        ft = 'Tx';
      case NuovoCampo.multiriga:
        ft = 'Tx';
        ff |= 4096;
      case NuovoCampo.casella:
        ft = 'Btn';
      case NuovoCampo.radio:
        ft = 'Btn';
        ff |= 32768 | 16384;
      case NuovoCampo.menu:
        ft = 'Ch';
        ff |= 131072;
      case NuovoCampo.elenco:
        ft = 'Ch';
      case NuovoCampo.pulsante:
        ft = 'Btn';
        ff |= 65536;
      case NuovoCampo.firma:
        ft = 'Sig';
    }
    final w = PdfDizionario({
      'Type': const PdfNome('Annot'),
      'Subtype': const PdfNome('Widget'),
      'Rect': r.comeArray(),
      'P': p.rif,
      'F': const PdfNumero(4),
      'MK': PdfDizionario({'BC': PdfArray.numeri([0.4, 0.45, 0.55]), 'BG': PdfArray.numeri([1, 1, 1])}),
      'BS': PdfDizionario({'W': const PdfNumero(1), 'S': const PdfNome('S')}),
    });
    PdfRif rifCampo;
    if (tipo == NuovoCampo.radio) {
      // gruppo: un campo padre, un widget per pulsante
      final g = gruppo ?? nome ?? nomeLibero('Scelta');
      Campo? esistente;
      for (final c in this.campi()) {
        if (c.nome == g && c.tipo == TipoCampo.radio) esistente = c;
      }
      w['AS'] = const PdfNome('Off');
      w['MK'] = PdfDizionario({'BC': PdfArray.numeri([0.4, 0.45, 0.55]), 'BG': PdfArray.numeri([1, 1, 1]), 'CA': PdfStringa.ascii('l')});
      w['AP'] = PdfDizionario({
        'N': PdfDizionario({valore: _aspettoScelta(r, true, true), 'Off': _aspettoScelta(r, true, false)}),
      });
      if (esistente != null) {
        final padre = esistente.rif;
        w['Parent'] = padre;
        final wr = aggiungi(w);
        final pd = dizionario(padre)!.copia();
        pd['Kids'] = PdfArray([...?array(pd['Kids'])?.elementi, wr]);
        imposta(padre, pd);
        rifCampo = wr;
        _aggiungiAPagina(p, wr);
        return rifCampo;
      }
      final padre = aggiungi(PdfNull.istanza);
      w['Parent'] = padre;
      final wr = aggiungi(w);
      imposta(padre, PdfDizionario({'FT': PdfNome(ft), 'Ff': PdfNumero(ff), 'T': PdfStringa.testo(g), 'V': const PdfNome('Off'), 'Kids': PdfArray([wr]), if (suggerimento != null) 'TU': PdfStringa.testo(suggerimento)}));
      campi.add(padre);
      af['Fields'] = PdfArray(campi);
      _salvaAcroForm(af);
      _aggiungiAPagina(p, wr);
      return padre;
    }
    final n = nome ?? nomeLibero(switch (tipo) {
      NuovoCampo.casella => 'Casella',
      NuovoCampo.firma => 'Firma',
      NuovoCampo.menu || NuovoCampo.elenco => 'Elenco',
      NuovoCampo.pulsante => 'Pulsante',
      NuovoCampo.data => 'Data',
      NuovoCampo.numero => 'Numero',
      _ => 'Testo',
    });
    w['FT'] = PdfNome(ft);
    w['T'] = PdfStringa.testo(n);
    if (ff != 0) w['Ff'] = PdfNumero(ff);
    if (suggerimento != null && suggerimento.isNotEmpty) w['TU'] = PdfStringa.testo(suggerimento);
    w['DA'] = PdfStringa.ascii('/Helv ${formatoNumero(dimensione)} Tf 0 g');
    if (lunghezzaMassima != null) w['MaxLen'] = PdfNumero(lunghezzaMassima);
    switch (tipo) {
      case NuovoCampo.casella:
        w['V'] = const PdfNome('Off');
        w['AS'] = const PdfNome('Off');
        w['MK'] = PdfDizionario({'BC': PdfArray.numeri([0.4, 0.45, 0.55]), 'BG': PdfArray.numeri([1, 1, 1]), 'CA': PdfStringa.ascii('4')});
        w['AP'] = PdfDizionario({'N': PdfDizionario({'Yes': _aspettoScelta(r, false, true), 'Off': _aspettoScelta(r, false, false)})});
      case NuovoCampo.menu:
      case NuovoCampo.elenco:
        w['Opt'] = PdfArray([for (final o in opzioni) PdfStringa.testo(o)]);
        if (opzioni.isNotEmpty && tipo == NuovoCampo.menu) w['V'] = PdfStringa.testo(opzioni.first);
      case NuovoCampo.pulsante:
        w['MK'] = PdfDizionario({'BC': PdfArray.numeri([0.3, 0.3, 0.3]), 'BG': PdfArray.numeri([0.85, 0.85, 0.85]), 'CA': PdfStringa.testo(suggerimento ?? 'Pulsante')});
      case NuovoCampo.data:
        w['AA'] = PdfDizionario({
          'F': PdfDizionario({'S': const PdfNome('JavaScript'), 'JS': PdfStringa.ascii('AFDate_FormatEx("dd/mm/yyyy");')}),
          'K': PdfDizionario({'S': const PdfNome('JavaScript'), 'JS': PdfStringa.ascii('AFDate_KeystrokeEx("dd/mm/yyyy");')}),
        });
      case NuovoCampo.numero:
        w['AA'] = PdfDizionario({
          'F': PdfDizionario({'S': const PdfNome('JavaScript'), 'JS': PdfStringa.ascii('AFNumber_Format(2, 2, 0, 0, "", true);')}),
          'K': PdfDizionario({'S': const PdfNome('JavaScript'), 'JS': PdfStringa.ascii('AFNumber_Keystroke(2, 2, 0, 0, "", true);')}),
        });
      default:
        break;
    }
    final wr = aggiungi(w);
    campi.add(wr);
    af['Fields'] = PdfArray(campi);
    _salvaAcroForm(af);
    _aggiungiAPagina(p, wr);
    // aspetto iniziale (vuoto) dei campi di testo e di scelta
    final c = this.campi().where((x) => x.rif.numero == wr.numero).firstOrNull;
    if (c != null && (c.tipo == TipoCampo.testo || c.tipo == TipoCampo.scelta)) impostaTesto(c, c.valore);
    if (c != null && c.tipo == TipoCampo.elenco) impostaSceltaMultipla(c, const []);
    if (c != null && (c.tipo == TipoCampo.firma || c.tipo == TipoCampo.pulsante)) _aspettoBordo(wr, r, c.tipo == TipoCampo.pulsante ? (suggerimento ?? 'Pulsante') : null);
    return wr;
  }

  void _aggiungiAPagina(PdfPagina p, PdfRif w) {
    final annots = array(p.diz['Annots']);
    p.modifica((d) => d['Annots'] = PdfArray([...?annots?.elementi, w]));
  }

  PdfRif _aspettoScelta(Rettangolo r, bool radio, bool acceso) {
    final w = r.larghezza, h = r.altezza;
    final s = math.min(w, h);
    final b = StringBuffer('1 g 0 0 ${formatoNumero(w)} ${formatoNumero(h)} re f 0.4 0.45 0.55 RG 1 w ');
    if (radio) {
      b.write(_cerchio(w / 2, h / 2, s / 2 - 0.5));
      b.write(' S');
      if (acceso) b.write(' 0 g ${_cerchio(w / 2, h / 2, s * 0.25)} f');
    } else {
      b.write('0.5 0.5 ${formatoNumero(w - 1)} ${formatoNumero(h - 1)} re S');
      if (acceso) {
        final x0 = (w - s) / 2, y0 = (h - s) / 2;
        b.write(' 0 G ${formatoNumero(s * 0.1)} w 1 J 1 j ${formatoNumero(x0 + s * 0.2)} ${formatoNumero(y0 + s * 0.52)} m ${formatoNumero(x0 + s * 0.42)} ${formatoNumero(y0 + s * 0.25)} l ${formatoNumero(x0 + s * 0.8)} ${formatoNumero(y0 + s * 0.78)} l S');
      }
    }
    return aggiungi(nuovoStream(Uint8List.fromList(b.toString().codeUnits), diz: PdfDizionario({'Type': const PdfNome('XObject'), 'Subtype': const PdfNome('Form'), 'BBox': PdfArray.numeri([0, 0, w, h])})));
  }

  String _cerchio(double cx, double cy, double r) {
    const k = 0.5523;
    String n(double v) => formatoNumero(v);
    return '${n(cx + r)} ${n(cy)} m ${n(cx + r)} ${n(cy + r * k)} ${n(cx + r * k)} ${n(cy + r)} ${n(cx)} ${n(cy + r)} c '
        '${n(cx - r * k)} ${n(cy + r)} ${n(cx - r)} ${n(cy + r * k)} ${n(cx - r)} ${n(cy)} c '
        '${n(cx - r)} ${n(cy - r * k)} ${n(cx - r * k)} ${n(cy - r)} ${n(cx)} ${n(cy - r)} c '
        '${n(cx + r * k)} ${n(cy - r)} ${n(cx + r)} ${n(cy - r * k)} ${n(cx + r)} ${n(cy)} c h';
  }

  void _aspettoBordo(PdfRif w, Rettangolo r, String? etichetta) {
    final b = StringBuffer(etichetta != null ? '0.85 g 0 0 ${formatoNumero(r.larghezza)} ${formatoNumero(r.altezza)} re f ' : '');
    b.write('0.4 0.45 0.55 RG 1 w 0.5 0.5 ${formatoNumero(r.larghezza - 1)} ${formatoNumero(r.altezza - 1)} re S');
    final ris = PdfDizionario();
    if (etichetta != null) {
      final d = math.min(12.0, r.altezza * 0.6);
      b.write(' BT /Helv ${formatoNumero(d)} Tf 0 g 4 ${formatoNumero((r.altezza - d * 0.7) / 2)} Td ${latinoScritto(Uint8List.fromList(etichetta.codeUnits.map((c) => c < 256 ? c : 63).toList()))} Tj ET');
      ris['Font'] = PdfDizionario({'Helv': PdfDizionario({'Type': const PdfNome('Font'), 'Subtype': const PdfNome('Type1'), 'BaseFont': const PdfNome('Helvetica'), 'Encoding': const PdfNome('WinAnsiEncoding')})});
    }
    final ap = aggiungi(nuovoStream(Uint8List.fromList(b.toString().codeUnits),
        diz: PdfDizionario({'Type': const PdfNome('XObject'), 'Subtype': const PdfNome('Form'), 'BBox': PdfArray.numeri([0, 0, r.larghezza, r.altezza]), 'Resources': ris})));
    final d = dizionario(w)!.copia();
    d['AP'] = PdfDizionario({'N': ap});
    imposta(w, d);
  }

  /// Proprietà di un campo: nome, suggerimento, obbligatorio, sola lettura, lunghezza, formato, calcolo, convalida.
  void impostaProprietaCampo(Campo c,
      {String? nome, String? suggerimento, bool? obbligatorio, bool? solaLettura, int? lunghezzaMassima, FormatoCampo? formato, CalcoloCampo? calcolo, (double?, double?)? intervallo, List<String>? opzioni, double? dimensione}) {
    final d = c.d.copia();
    if (nome != null && nome.isNotEmpty) d['T'] = PdfStringa.testo(nome.split('.').last);
    if (suggerimento != null) d['TU'] = PdfStringa.testo(suggerimento);
    var ff = c.flag;
    if (obbligatorio != null) ff = obbligatorio ? ff | 2 : ff & ~2;
    if (solaLettura != null) ff = solaLettura ? ff | 1 : ff & ~1;
    d['Ff'] = PdfNumero(ff);
    if (lunghezzaMassima != null) d['MaxLen'] = lunghezzaMassima <= 0 ? null : PdfNumero(lunghezzaMassima);
    if (opzioni != null) d['Opt'] = PdfArray([for (final o in opzioni) PdfStringa.testo(o)]);
    if (dimensione != null) d['DA'] = PdfStringa.ascii('/Helv ${formatoNumero(dimensione)} Tf 0 g');
    final aa = dizionario(d['AA'])?.copia() ?? PdfDizionario();
    if (formato != null) {
      String js(String tipo) => switch (formato.tipo) {
            'numero' => 'AFNumber_$tipo(${formato.decimali}, 2, 0, 0, "", true);',
            'valuta' => 'AFNumber_$tipo(${formato.decimali}, 2, 0, 0, "${formato.simbolo} ", true);',
            'percentuale' => 'AFPercent_$tipo(${formato.decimali}, 2);',
            'data' => 'AFDate_${tipo}Ex("${formato.data}");',
            'ora' => 'AFTime_$tipo(0);',
            _ => '',
          };
      if (formato.tipo == 'nessuno') {
        aa.rimuovi('F');
        aa.rimuovi('K');
      } else {
        aa['F'] = PdfDizionario({'S': const PdfNome('JavaScript'), 'JS': PdfStringa.ascii(js(formato.tipo == 'data' ? 'Format' : 'Format'))});
        aa['K'] = PdfDizionario({'S': const PdfNome('JavaScript'), 'JS': PdfStringa.ascii(js('Keystroke'))});
      }
    }
    if (calcolo != null) {
      if (calcolo.operazione == 'NESSUNO') {
        aa.rimuovi('C');
      } else if (calcolo.operazione == 'FORMULA') {
        aa['C'] = PdfDizionario({'S': const PdfNome('JavaScript'), 'JS': PdfStringa.testo('/** BVCALC ${calcolo.formula} EVCALC **/ event.value = ${_formulaJs(calcolo.formula)};')});
      } else {
        aa['C'] = PdfDizionario({
          'S': const PdfNome('JavaScript'),
          'JS': PdfStringa.testo('AFSimple_Calculate("${calcolo.operazione}", new Array(${calcolo.campi.map((x) => '"$x"').join(', ')}));'),
        });
      }
      _ordineCalcolo(c.rif, calcolo.operazione != 'NESSUNO');
    }
    if (intervallo != null) {
      final (min, max) = intervallo;
      if (min == null && max == null) {
        aa.rimuovi('V');
      } else {
        aa['V'] = PdfDizionario({'S': const PdfNome('JavaScript'), 'JS': PdfStringa.ascii('AFRange_Validate(${min != null}, ${min ?? 0}, ${max != null}, ${max ?? 0});')});
      }
    }
    d['AA'] = aa.voci.isEmpty ? null : aa;
    imposta(c.rif, d);
  }

  String _formulaJs(String f) => f.replaceAllMapped(RegExp(r'[A-Za-z_][A-Za-z0-9_.]*'), (m) => 'Number(this.getField("${m.group(0)}").value)');

  void _ordineCalcolo(PdfRif campo, bool aggiungere) {
    final af = _acroFormScrivibile();
    final co = List<PdfOggetto>.of(array(af['CO'])?.elementi ?? const []);
    co.removeWhere((e) => e is PdfRif && e.numero == campo.numero);
    if (aggiungere) co.add(campo);
    af['CO'] = co.isEmpty ? null : PdfArray(co);
    _salvaAcroForm(af);
  }

  /// Elimina un campo (e i suoi widget dalle pagine).
  void eliminaCampo(Campo c) {
    final af = _acroFormScrivibile();
    final via = {c.rif.numero, for (final w in c.widget) w.rif.numero};
    af['Fields'] = PdfArray([...?array(af['Fields'])?.elementi.where((e) => !(e is PdfRif && via.contains(e.numero)))]);
    final co = array(af['CO']);
    if (co != null) af['CO'] = PdfArray(co.elementi.where((e) => !(e is PdfRif && via.contains(e.numero))).toList());
    _salvaAcroForm(af);
    // dal genitore
    final par = c.d['Parent'];
    if (par is PdfRif) {
      final pd = dizionario(par)?.copia();
      if (pd != null) {
        pd['Kids'] = PdfArray([...?array(pd['Kids'])?.elementi.where((e) => !(e is PdfRif && via.contains(e.numero)))]);
        imposta(par, pd);
      }
    }
    final pg = pagine();
    for (final w in c.widget) {
      final p = pg[w.pagina];
      final a = array(p.diz['Annots']);
      if (a != null) p.modifica((d) => d['Annots'] = PdfArray(a.elementi.where((e) => !(e is PdfRif && via.contains(e.numero))).toList()));
    }
    for (final n in via) {
      elimina(PdfRif(n));
    }
  }

  void spostaCampo(Campo c, WidgetCampo w, Rettangolo nuovo) {
    final d = (dizionario(w.rif) ?? PdfDizionario()).copia();
    d['Rect'] = nuovo.comeArray();
    imposta(w.rif, d);
    // si ridisegna l'aspetto con le nuove misure
    final c2 = campi().where((x) => x.nome == c.nome).firstOrNull;
    if (c2 == null) return;
    if (c2.tipo == TipoCampo.testo || c2.tipo == TipoCampo.scelta) impostaTesto(c2, c2.valore);
    if (c2.tipo == TipoCampo.casella || c2.tipo == TipoCampo.radio) {
      final wd = dizionario(w.rif)!.copia();
      final acceso = w.statoAcceso ?? 'Yes';
      wd['AP'] = PdfDizionario({'N': PdfDizionario({acceso: _aspettoScelta(nuovo, c2.tipo == TipoCampo.radio, true), 'Off': _aspettoScelta(nuovo, c2.tipo == TipoCampo.radio, false)})});
      imposta(w.rif, wd);
    }
  }

  /// Riconoscimento automatico dei campi: linee di trattini bassi, riquadri vuoti e quadratini.
  List<(int, NuovoCampo, Rettangolo, String)> riconosciCampi(List<TestoPagina> testi) {
    final out = <(int, NuovoCampo, Rettangolo, String)>[];
    final pg = pagine();
    final esistenti = campi();
    bool libero(int p, Rettangolo r) => !esistenti.any((c) => c.widget.any((w) => w.pagina == p && w.rettangolo.sovrapposto(r)));
    for (var p = 0; p < pg.length && p < testi.length; p++) {
      final t = testi[p];
      // 1. trattini bassi o puntini di sospensione lunghi
      final re = RegExp(r'_{4,}|\.{8,}|…{3,}');
      for (final m in re.allMatches(t.testo)) {
        final q = t.quadrilateri(m.start, m.end);
        if (q.isEmpty) continue;
        final pts = q.first;
        var r = Rettangolo(pts[0].x, pts[0].y, pts[2].x, pts[2].y);
        final h = math.max(12.0, r.altezza * 1.3);
        r = Rettangolo(r.x0, r.y0, r.x1, r.y0 + h);
        if (!libero(p, r)) continue;
        // l'etichetta è il testo prima, sulla stessa riga
        final prima = t.testo.substring(math.max(0, t.testo.lastIndexOf('\n', m.start) + 1), m.start).trim();
        final etichetta = prima.replaceAll(RegExp(r'[:\s]+$'), '');
        out.add((p, NuovoCampo.testo, r, etichetta));
      }
      // 2. riquadri disegnati
      for (final e in elementi(p)) {
        if (e.tipo != TipoElemento.tracciato || !e.traccia) continue;
        final r = e.riquadro;
        final w = r.larghezza, h = r.altezza;
        if (w >= 6 && w <= 22 && h >= 6 && h <= 22 && (w - h).abs() < 3) {
          if (libero(p, r)) out.add((p, NuovoCampo.casella, r, ''));
        } else if (w > 50 && h >= 12 && h <= 40) {
          // dentro non deve esserci testo
          final dentro = t.glifi.any((g) => r.contiene((g.p0.x + g.p2.x) / 2, (g.p0.y + g.p2.y) / 2));
          if (!dentro && libero(p, r)) out.add((p, NuovoCampo.testo, r.allarga(-1), ''));
        } else if (w > 50 && h > 40 && h < 300) {
          final dentro = t.glifi.any((g) => r.contiene((g.p0.x + g.p2.x) / 2, (g.p0.y + g.p2.y) / 2));
          if (!dentro && libero(p, r)) out.add((p, NuovoCampo.multiriga, r.allarga(-1), ''));
        }
      }
    }
    return out;
  }

  // -------------------------------------------------------------------------
  // Appiattimento

  /// Trasforma i campi (e, se richiesto, i commenti) in contenuto normale della pagina.
  void appiattisciModulo({bool moduli = true, bool commenti = false}) {
    final pg = pagine();
    for (final p in pg) {
      final annots = array(p.diz['Annots']);
      if (annots == null) continue;
      final tenute = <PdfOggetto>[];
      final b = StringBuffer();
      final xo = PdfDizionario();
      var n = 0;
      for (final e in annots.elementi) {
        final a = dizionario(e);
        if (a == null) continue;
        final tipo = a.nome('Subtype');
        final eWidget = tipo == 'Widget';
        final eCommento = !eWidget && tipo != 'Link' && tipo != 'Popup';
        final daAppiattire = (eWidget && moduli) || (eCommento && commenti);
        final f = risolvi(a['F']).intero ?? 0;
        if (!daAppiattire) {
          tenute.add(e);
          continue;
        }
        if ((f & 2) != 0 || (f & 32) != 0) continue; // nascoste o da non stampare: spariscono
        final n0 = dizionario(a['AP'])?['N'];
        var ap = risolvi(n0);
        PdfOggetto? flusso = ap is PdfStream ? n0 : null;
        if (ap is PdfDizionario) {
          final as = a.nome('AS');
          final sv = as == null ? null : ap[as];
          final x = risolvi(sv);
          if (x is PdfStream) {
            ap = x;
            flusso = sv;
          }
        }
        if (flusso is PdfStream) flusso = aggiungi(flusso);
        if (ap is! PdfStream || flusso == null) continue;
        final rect = Rettangolo.da(risolvi(a['Rect']));
        final bb = Rettangolo.da(risolvi(ap.dizionario['BBox']));
        if (rect == null || bb == null || bb.larghezza == 0 || bb.altezza == 0) continue;
        // algoritmo 8.1 (§12.5.5): BBox trasformato dalla Matrix, poi portato sul Rect
        final mx = array(ap.dizionario['Matrix']);
        final m = mx == null ? Matrice.identita : Matrice.da([for (final x in mx.elementi) risolvi(x)]);
        final punti = [m.applica(bb.x0, bb.y0), m.applica(bb.x1, bb.y0), m.applica(bb.x1, bb.y1), m.applica(bb.x0, bb.y1)];
        final tb = Rettangolo(punti.map((q) => q.$1).reduce(math.min), punti.map((q) => q.$2).reduce(math.min), punti.map((q) => q.$1).reduce(math.max), punti.map((q) => q.$2).reduce(math.max));
        final sx = rect.larghezza / tb.larghezza, sy = rect.altezza / tb.altezza;
        final a2 = Matrice(sx, 0, 0, sy, rect.x0 - tb.x0 * sx, rect.y0 - tb.y0 * sy);
        final nome = 'CxFl${n++}';
        xo[nome] = flusso;
        b.writeln('q ${a2.comeOperandi().map((o) => formatoNumero((o as PdfNumero).valore)).join(' ')} cm /$nome Do Q');
      }
      if (b.isNotEmpty) {
        final ris = p.risorse.copia();
        final x = dizionario(ris['XObject'])?.copia() ?? PdfDizionario();
        xo.voci.forEach((k, v) => x[k] = v);
        ris['XObject'] = x;
        p.modifica((d) => d['Resources'] = ris);
        p.aggiungiContenuto(Uint8List.fromList(b.toString().codeUnits));
      }
      if (tenute.length != annots.length) p.modifica((d) => d['Annots'] = tenute.isEmpty ? null : PdfArray(tenute));
    }
    if (moduli) {
      final cat = radice!.copia();
      cat.rimuovi('AcroForm');
      imposta(trailer['Root'] as PdfRif, cat);
    }
  }
}

// Calcoli: esecuzione dei calcoli standard di Acrobat durante la compilazione (senza un interprete JavaScript).
extension CalcoliModulo on PdfDocumento {
  /// Ricalcola i campi con AFSimple_Calculate o formula semplice; restituisce i nomi dei campi cambiati.
  List<String> ricalcola() {
    final cambiati = <String>[];
    final tutti = {for (final c in campi()) c.nome: c};
    double? numero(String nome) {
      final c = tutti[nome];
      if (c == null) return null;
      return double.tryParse(c.valore.replaceAll(RegExp(r'[^\d,.\-]'), '').replaceAll('.', '').replaceAll(',', '.')) ??
          double.tryParse(c.valore.replaceAll(RegExp(r'[^\d.\-]'), ''));
    }

    final co = array(acroForm?['CO'])?.elementi ?? const [];
    final ordine = [for (final e in co) if (e is PdfRif) e.numero];
    final calcolati = tutti.values.where((c) => dizionario(c.ereditato('AA') is PdfDizionario ? c.ereditato('AA') : null)?['C'] != null).toList()
      ..sort((a, b) => ordine.indexOf(a.rif.numero).compareTo(ordine.indexOf(b.rif.numero)));
    for (final c in calcolati) {
      final aa = c.ereditato('AA') as PdfDizionario;
      final js = risolvi(dizionario(aa['C'])?['JS']);
      if (js is! PdfStringa) continue;
      final s = js.testo;
      double? risultato;
      final m = RegExp(r'AFSimple_Calculate\("(\w+)",\s*new Array\(([^)]*)\)\)').firstMatch(s);
      if (m != null) {
        final nomi = RegExp(r'"([^"]+)"').allMatches(m.group(2)!).map((x) => x.group(1)!).toList();
        final v = [for (final n in nomi) numero(n) ?? 0.0];
        if (v.isEmpty) continue;
        risultato = switch (m.group(1)) {
          'SUM' => v.reduce((a, b) => a + b),
          'AVG' => v.reduce((a, b) => a + b) / v.length,
          'PRD' => v.reduce((a, b) => a * b),
          'MIN' => v.reduce(math.min),
          'MAX' => v.reduce(math.max),
          _ => null,
        };
      } else {
        final f = RegExp(r'BVCALC (.*?) EVCALC').firstMatch(s)?.group(1);
        if (f != null) risultato = _valuta(f, (n) => numero(n) ?? 0);
      }
      if (risultato == null) continue;
      final testo = _formatta(c, risultato);
      if (testo != c.valore) {
        impostaTesto(c, testo);
        cambiati.add(c.nome);
        tutti[c.nome] = campi().firstWhere((x) => x.nome == c.nome);
      }
    }
    return cambiati;
  }

  String _formatta(Campo c, double v) {
    final aa = c.ereditato('AA');
    final js = aa is PdfDizionario ? risolvi(dizionario(aa['F'])?['JS']) : null;
    if (js is PdfStringa) {
      final m = RegExp(r'AFNumber_Format\((\d+),\s*\d+,\s*\d+,\s*\d+,\s*"([^"]*)"').firstMatch(js.testo);
      if (m != null) {
        final dec = int.parse(m.group(1)!);
        final s = v.toStringAsFixed(dec);
        final parti = s.split('.');
        final intera = parti[0].replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (x) => '${x.group(1)}.');
        return '${m.group(2)}$intera${parti.length > 1 ? ',${parti[1]}' : ''}';
      }
      final p = RegExp(r'AFPercent_Format\((\d+)').firstMatch(js.testo);
      if (p != null) return '${(v * 100).toStringAsFixed(int.parse(p.group(1)!)).replaceAll('.', ',')}%';
    }
    return v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2).replaceAll('.', ',');
  }

  /// Formula con + - * / e parentesi.
  double? _valuta(String f, double Function(String) valore) {
    final simboli = RegExp(r'\s*(\d+(?:[.,]\d+)?|[A-Za-z_][A-Za-z0-9_.]*|[-+*/()])').allMatches(f).map((m) => m.group(1)!).toList();
    var i = 0;
    double? espr() {
      double? termine() {
        double? fattore() {
          if (i >= simboli.length) return null;
          final s = simboli[i++];
          if (s == '(') {
            final v = espr();
            i++; // )
            return v;
          }
          if (s == '-') return -(fattore() ?? 0);
          final n = double.tryParse(s.replaceAll(',', '.'));
          return n ?? valore(s);
        }

        var v = fattore();
        while (v != null && i < simboli.length && (simboli[i] == '*' || simboli[i] == '/')) {
          final op = simboli[i++];
          final w = fattore() ?? 0;
          v = op == '*' ? v * w : (w == 0 ? 0 : v / w);
        }
        return v;
      }

      var v = termine();
      while (v != null && i < simboli.length && (simboli[i] == '+' || simboli[i] == '-')) {
        final op = simboli[i++];
        final w = termine() ?? 0;
        v = op == '+' ? v + w : v - w;
      }
      return v;
    }

    return espr();
  }
}
