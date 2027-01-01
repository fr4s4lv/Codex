// Documenti Word (.docx, Office Open XML): testo, stili, elenchi, tabelle, immagini, formato della pagina.

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'annotazioni.dart' show Colore;
import 'conversioni.dart' show coloreCss;
import 'impaginatore.dart';

class DocumentoWord {
  final ImpostazioniPagina impostazioni;
  final List<Blocco> blocchi;
  DocumentoWord(this.impostazioni, this.blocchi);
}

String? _a(XmlElement? e, String nome) {
  if (e == null) return null;
  for (final at in e.attributes) {
    if (at.name.local == nome) return at.value;
  }
  return null;
}

XmlElement? _figlio(XmlElement? e, String nome) {
  if (e == null) return null;
  for (final c in e.childElements) {
    if (c.name.local == nome) return c;
  }
  return null;
}

Iterable<XmlElement> _figli(XmlElement? e, String nome) => e == null ? const [] : e.childElements.where((c) => c.name.local == nome);

bool? _interruttore(XmlElement? rPr, String nome) {
  final e = _figlio(rPr, nome);
  if (e == null) return null;
  final v = _a(e, 'val');
  return v == null || !(v == '0' || v == 'false' || v == 'none');
}

class _Stile {
  int titolo = 0;
  bool? grassetto, corsivo, sottolineato;
  double? dimensione;
  String? famiglia;
  Colore? colore;
  Allineamento? allineamento;
  String? base;
  bool citazione = false;
}

String? _famigliaDa(String? font) {
  if (font == null) return null;
  final f = font.toLowerCase();
  if (f.contains('courier') || f.contains('consolas') || f.contains('mono') || f.contains('menlo')) return 'Courier';
  if (f.contains('arial') || f.contains('calibri') || f.contains('helvetica') || f.contains('verdana') || f.contains('segoe') || f.contains('tahoma') || f.contains('sans') || f.contains('aptos')) {
    return 'Helvetica';
  }
  return 'Times';
}

DocumentoWord? leggiDocx(Uint8List dati) {
  Archive zip;
  try {
    zip = ZipDecoder().decodeBytes(dati);
  } catch (_) {
    return null;
  }
  Uint8List? file(String nome) {
    final f = zip.findFile(nome);
    if (f == null) return null;
    final c = f.content;
    return c is Uint8List ? c : Uint8List.fromList(c as List<int>);
  }

  XmlDocument? xml(String nome) {
    final b = file(nome);
    if (b == null) return null;
    try {
      return XmlDocument.parse(utf8.decode(b, allowMalformed: true));
    } catch (_) {
      return null;
    }
  }

  final doc = xml('word/document.xml');
  if (doc == null) return null;
  // collegamenti (immagini e indirizzi)
  final rels = <String, String>{};
  for (final r in xml('word/_rels/document.xml.rels')?.rootElement.childElements ?? const <XmlElement>[]) {
    final id = _a(r, 'Id'), t = _a(r, 'Target');
    if (id != null && t != null) rels[id] = t;
  }
  // stili
  final stili = <String, _Stile>{};
  _Stile? predefinito;
  final sx = xml('word/styles.xml');
  if (sx != null) {
    for (final s in sx.rootElement.childElements.where((e) => e.name.local == 'style')) {
      final id = _a(s, 'styleId') ?? '';
      final st = _Stile();
      final nome = (_a(_figlio(s, 'name'), 'val') ?? id).toLowerCase();
      final h = RegExp(r'^(heading|titolo|überschrift|titre|título)\s*(\d)$').firstMatch(nome.replaceAll('_', ' '));
      if (h != null) st.titolo = int.parse(h.group(2)!);
      if (nome == 'title' || nome == 'titolo') st.titolo = 1;
      if (nome == 'subtitle' || nome == 'sottotitolo') st.titolo = 3;
      if (nome.contains('quote') || nome.contains('citazione')) st.citazione = true;
      st.base = _a(_figlio(s, 'basedOn'), 'val');
      final rPr = _figlio(s, 'rPr');
      st.grassetto = _interruttore(rPr, 'b');
      st.corsivo = _interruttore(rPr, 'i');
      final u = _figlio(rPr, 'u');
      if (u != null) st.sottolineato = _a(u, 'val') != 'none';
      final sz = _a(_figlio(rPr, 'sz'), 'val');
      if (sz != null) st.dimensione = (double.tryParse(sz) ?? 22) / 2;
      st.famiglia = _famigliaDa(_a(_figlio(rPr, 'rFonts'), 'ascii'));
      final col = _a(_figlio(rPr, 'color'), 'val');
      if (col != null && col != 'auto') st.colore = coloreCss('#$col');
      final jc = _a(_figlio(_figlio(s, 'pPr'), 'jc'), 'val');
      if (jc != null) st.allineamento = _allineamento(jc);
      stili[id] = st;
      if (_a(s, 'default') == '1' && _a(s, 'type') == 'paragraph') predefinito = st;
    }
  }
  _Stile stile(String? id) {
    final out = _Stile();
    final catena = <_Stile>[];
    var cur = id == null ? predefinito : (stili[id] ?? predefinito);
    var giri = 0;
    while (cur != null && giri++ < 10) {
      catena.add(cur);
      cur = cur.base == null ? null : stili[cur.base];
    }
    for (final s in catena.reversed) {
      if (s.titolo > 0) out.titolo = s.titolo;
      out.grassetto = s.grassetto ?? out.grassetto;
      out.corsivo = s.corsivo ?? out.corsivo;
      out.sottolineato = s.sottolineato ?? out.sottolineato;
      out.dimensione = s.dimensione ?? out.dimensione;
      out.famiglia = s.famiglia ?? out.famiglia;
      out.colore = s.colore ?? out.colore;
      out.allineamento = s.allineamento ?? out.allineamento;
      out.citazione = out.citazione || s.citazione;
    }
    return out;
  }

  // elenchi numerati e puntati
  final formati = <String, Map<int, (String, String)>>{}; // abstractNumId → livello → (formato, testo)
  final numAAstratto = <String, String>{};
  final nx = xml('word/numbering.xml');
  if (nx != null) {
    for (final an in nx.rootElement.childElements.where((e) => e.name.local == 'abstractNum')) {
      final id = _a(an, 'abstractNumId') ?? '';
      final livelli = <int, (String, String)>{};
      for (final l in _figli(an, 'lvl')) {
        livelli[int.tryParse(_a(l, 'ilvl') ?? '0') ?? 0] = (_a(_figlio(l, 'numFmt'), 'val') ?? 'bullet', _a(_figlio(l, 'lvlText'), 'val') ?? '•');
      }
      formati[id] = livelli;
    }
    for (final n in nx.rootElement.childElements.where((e) => e.name.local == 'num')) {
      final id = _a(n, 'numId'), a = _a(_figlio(n, 'abstractNumId'), 'val');
      if (id != null && a != null) numAAstratto[id] = a;
    }
  }
  final contatori = <String, List<int>>{};

  String? segnoElenco(String numId, int livello) {
    if (numId == '0') return null;
    final f = formati[numAAstratto[numId]]?[livello] ?? ('bullet', '•');
    final c = contatori.putIfAbsent(numId, () => List.filled(9, 0));
    c[livello]++;
    for (var k = livello + 1; k < 9; k++) {
      c[k] = 0;
    }
    if (f.$1 == 'bullet' || f.$1 == 'none') return f.$1 == 'none' ? '' : (livello == 0 ? '•' : (livello == 1 ? '–' : '·'));
    String numero(int v, String fmt) => switch (fmt) {
          'lowerLetter' => String.fromCharCode(0x61 + (v - 1) % 26),
          'upperLetter' => String.fromCharCode(0x41 + (v - 1) % 26),
          'lowerRoman' => _romano(v),
          'upperRoman' => _romano(v).toUpperCase(),
          _ => '$v',
        };
    return f.$2.replaceAllMapped(RegExp(r'%(\d)'), (m) {
      final l = int.parse(m.group(1)!) - 1;
      return numero(l >= 0 && l < 9 ? (c[l] == 0 ? 1 : c[l]) : 1, l == livello ? f.$1 : (formati[numAAstratto[numId]]?[l]?.$1 ?? 'decimal'));
    });
  }

  Paragrafo paragrafo(XmlElement p) {
    final pPr = _figlio(p, 'pPr');
    final st = stile(_a(_figlio(pPr, 'pStyle'), 'val'));
    final jc = _a(_figlio(pPr, 'jc'), 'val');
    final al = jc != null ? _allineamento(jc) : (st.allineamento ?? Allineamento.sinistra);
    String? segno;
    var livello = 0;
    final numPr = _figlio(pPr, 'numPr');
    if (numPr != null) {
      final id = _a(_figlio(numPr, 'numId'), 'val') ?? '0';
      livello = int.tryParse(_a(_figlio(numPr, 'ilvl'), 'val') ?? '0') ?? 0;
      segno = segnoElenco(id, livello);
    }
    final sp = _figlio(pPr, 'spacing');
    final prima = double.tryParse(_a(sp, 'before') ?? '');
    final dopo = double.tryParse(_a(sp, 'after') ?? '');
    final ind = _figlio(pPr, 'ind');
    final primaRiga = (double.tryParse(_a(ind, 'firstLine') ?? '') ?? 0) / 20;
    final segmenti = <Segmento>[];
    void run(XmlElement r, String? collegamento) {
      final rPr = _figlio(r, 'rPr');
      final rs = _a(_figlio(rPr, 'rStyle'), 'val');
      final sr = rs != null ? stile(rs) : null;
      final g = _interruttore(rPr, 'b') ?? sr?.grassetto ?? st.grassetto ?? false;
      final c = _interruttore(rPr, 'i') ?? sr?.corsivo ?? st.corsivo ?? false;
      final u = _figlio(rPr, 'u');
      final sott = u != null ? _a(u, 'val') != 'none' : (sr?.sottolineato ?? st.sottolineato ?? false);
      final barr = _interruttore(rPr, 'strike') ?? _interruttore(rPr, 'dstrike') ?? false;
      final sz = _a(_figlio(rPr, 'sz'), 'val');
      final dim = sz != null ? (double.tryParse(sz) ?? 22) / 2 : (sr?.dimensione ?? (st.titolo > 0 ? null : st.dimensione));
      final col = _a(_figlio(rPr, 'color'), 'val');
      final colore = col != null && col != 'auto' ? coloreCss('#$col') : (sr?.colore ?? st.colore);
      final fam = _famigliaDa(_a(_figlio(rPr, 'rFonts'), 'ascii')) ?? sr?.famiglia ?? st.famiglia;
      final va = _a(_figlio(rPr, 'vertAlign'), 'val');
      final b = StringBuffer();
      void emetti() {
        if (b.isEmpty) return;
        segmenti.add(Segmento(b.toString(),
            grassetto: g,
            corsivo: c,
            sottolineato: sott,
            barrato: barr,
            dimensione: dim,
            colore: colore,
            famiglia: fam,
            collegamento: collegamento,
            apice: va == 'superscript',
            pedice: va == 'subscript'));
        b.clear();
      }

      for (final e in r.childElements) {
        switch (e.name.local) {
          case 't':
            b.write(e.innerText);
          case 'tab':
            b.write('    ');
          case 'br':
          case 'cr':
            if (_a(e, 'type') == 'page') {
              emetti();
              segmenti.add(const Segmento('\f'));
            } else {
              b.write('\n');
            }
          case 'noBreakHyphen':
            b.write('-');
          case 'sym':
            final ch = int.tryParse(_a(e, 'char') ?? '', radix: 16);
            if (ch != null) b.writeCharCode(ch >= 0xF000 ? 0x2022 : ch);
        }
      }
      emetti();
    }

    for (final e in p.childElements) {
      switch (e.name.local) {
        case 'r':
          run(e, null);
        case 'hyperlink':
          final id = _a(e, 'id');
          final dest = id != null ? rels[id] : null;
          for (final r in _figli(e, 'r')) {
            run(r, dest);
          }
        case 'ins':
        case 'smartTag':
        case 'sdt':
          for (final r in e.descendants.whereType<XmlElement>().where((x) => x.name.local == 'r')) {
            run(r, null);
          }
      }
    }
    return Paragrafo(segmenti,
        allineamento: al,
        titolo: st.titolo,
        segno: segno,
        livello: livello,
        citazione: st.citazione,
        spazioPrima: prima == null ? -1 : prima / 20,
        spazioDopo: dopo == null ? -1 : dopo / 20,
        rientroPrimaRiga: primaRiga > 0 ? primaRiga : 0);
  }

  List<Blocco> immaginiDi(XmlElement p) {
    final out = <Blocco>[];
    for (final blip in p.descendants.whereType<XmlElement>().where((e) => e.name.local == 'blip' || e.name.local == 'imagedata')) {
      final id = _a(blip, 'embed') ?? _a(blip, 'id');
      final t = id == null ? null : rels[id];
      if (t == null) continue;
      final percorso = t.startsWith('/') ? t.substring(1) : 'word/$t';
      final d = file(percorso);
      if (d == null) continue;
      // larghezza indicata nel documento (EMU → punti)
      double? w;
      for (final a in p.descendants.whereType<XmlElement>().where((e) => e.name.local == 'extent')) {
        final cx = double.tryParse(_a(a, 'cx') ?? '');
        if (cx != null) w = cx / 12700;
      }
      out.add(BloccoImmagine(dati: d, larghezzaPunti: w));
    }
    return out;
  }

  List<Blocco> dalCorpo(XmlElement corpo) {
    final out = <Blocco>[];
    for (final e in corpo.childElements) {
      switch (e.name.local) {
        case 'p':
          if (_figlio(_figlio(e, 'pPr'), 'pageBreakBefore') != null) out.add(InterruzionePagina());
          final p = paragrafo(e);
          // interruzioni di pagina dentro il paragrafo
          final pezzi = <List<Segmento>>[[]];
          for (final s in p.segmenti) {
            if (s.testo == '\f') {
              pezzi.add([]);
            } else {
              pezzi.last.add(s);
            }
          }
          for (var k = 0; k < pezzi.length; k++) {
            if (k > 0) out.add(InterruzionePagina());
            out.add(Paragrafo(pezzi[k], allineamento: p.allineamento, titolo: p.titolo, segno: k == 0 ? p.segno : null, livello: p.livello, citazione: p.citazione, spazioPrima: p.spazioPrima, spazioDopo: p.spazioDopo, rientroPrimaRiga: p.rientroPrimaRiga));
          }
          out.addAll(immaginiDi(e));
        case 'tbl':
          final righe = <List<List<Paragrafo>>>[];
          for (final tr in _figli(e, 'tr')) {
            final riga = <List<Paragrafo>>[];
            for (final tc in _figli(tr, 'tc')) {
              riga.add([for (final p in _figli(tc, 'p')) paragrafo(p)]);
            }
            righe.add(riga);
          }
          final griglia = [for (final g in _figli(_figlio(e, 'tblGrid'), 'gridCol')) double.tryParse(_a(g, 'w') ?? '') ?? 1];
          out.add(Tabella(righe, intestazione: _figli(e, 'tr').isNotEmpty && _figlio(_figlio(_figli(e, 'tr').first, 'trPr'), 'tblHeader') != null, larghezze: griglia.isEmpty ? null : griglia));
        case 'sdt':
          final c = _figlio(e, 'sdtContent');
          if (c != null) out.addAll(dalCorpo(c));
      }
    }
    return out;
  }

  final corpo = doc.rootElement.childElements.firstWhere((e) => e.name.local == 'body', orElse: () => doc.rootElement);
  final blocchi = dalCorpo(corpo);
  // formato della pagina (twip → punti)
  var imp = const ImpostazioniPagina(famiglia: 'Times', dimensione: 11);
  final sect = corpo.descendants.whereType<XmlElement>().where((e) => e.name.local == 'sectPr').lastOrNull;
  if (sect != null) {
    final sz = _figlio(sect, 'pgSz'), mar = _figlio(sect, 'pgMar');
    double t(XmlElement? e, String k, double d) => (double.tryParse(_a(e, k) ?? '') ?? d * 20) / 20;
    final fam = predefinito?.famiglia ?? 'Times';
    imp = ImpostazioniPagina(
      larghezza: t(sz, 'w', 595.28),
      altezza: t(sz, 'h', 841.89),
      margineSu: t(mar, 'top', 72),
      margineGiu: t(mar, 'bottom', 72),
      margineSinistro: t(mar, 'left', 72),
      margineDestro: t(mar, 'right', 72),
      famiglia: fam,
      dimensione: predefinito?.dimensione ?? 11,
      interlinea: 1.25,
    );
  }
  return DocumentoWord(imp, blocchi);
}

Allineamento _allineamento(String jc) => switch (jc) {
      'center' => Allineamento.centro,
      'right' || 'end' => Allineamento.destra,
      'both' || 'distribute' => Allineamento.giustificato,
      _ => Allineamento.sinistra,
    };

String _romano(int n) {
  const v = [1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1];
  const s = ['m', 'cm', 'd', 'cd', 'c', 'xc', 'l', 'xl', 'x', 'ix', 'v', 'iv', 'i'];
  final b = StringBuffer();
  for (var i = 0; i < v.length; i++) {
    while (n >= v[i]) {
      b.write(s[i]);
      n -= v[i];
    }
  }
  return b.toString();
}
