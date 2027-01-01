// Conversione in blocchi impaginabili di Markdown, HTML e RTF.

import 'dart:convert';
import 'dart:typed_data';

import 'annotazioni.dart' show Colore;
import 'impaginatore.dart';

// ---------------------------------------------------------------------------
// Markdown

List<Segmento> segmentiMarkdown(String t, {bool grassetto = false, bool corsivo = false}) {
  final out = <Segmento>[];
  final re = RegExp(r'(\*\*\*|___)(.+?)\1|(\*\*|__)(.+?)\3|(\*|_)(.+?)\5|~~(.+?)~~|`([^`]+)`|\[([^\]]+)\]\(([^)\s]+)[^)]*\)');
  var i = 0;
  for (final m in re.allMatches(t)) {
    if (m.start > i) out.add(Segmento(t.substring(i, m.start), grassetto: grassetto, corsivo: corsivo));
    if (m.group(2) != null) {
      out.addAll(segmentiMarkdown(m.group(2)!, grassetto: true, corsivo: true));
    } else if (m.group(4) != null) {
      out.addAll(segmentiMarkdown(m.group(4)!, grassetto: true, corsivo: corsivo));
    } else if (m.group(6) != null) {
      out.addAll(segmentiMarkdown(m.group(6)!, grassetto: grassetto, corsivo: true));
    } else if (m.group(7) != null) {
      out.add(Segmento(m.group(7)!, barrato: true, grassetto: grassetto, corsivo: corsivo));
    } else if (m.group(8) != null) {
      out.add(Segmento(m.group(8)!, famiglia: 'Courier'));
    } else if (m.group(9) != null) {
      out.add(Segmento(m.group(9)!, collegamento: m.group(10), grassetto: grassetto, corsivo: corsivo));
    }
    i = m.end;
  }
  if (i < t.length) out.add(Segmento(t.substring(i), grassetto: grassetto, corsivo: corsivo));
  return out;
}

List<Blocco> blocchiDaMarkdown(String md, {Uint8List? Function(String percorso)? leggiImmagine}) {
  final out = <Blocco>[];
  final righe = md.replaceAll('\r\n', '\n').split('\n');
  final buf = <String>[];
  var numero = 0;
  void chiudi() {
    if (buf.isEmpty) return;
    out.add(Paragrafo(segmentiMarkdown(buf.join(' '))));
    buf.clear();
  }

  var i = 0;
  while (i < righe.length) {
    final r = righe[i];
    final t = r.trim();
    if (t.startsWith('```')) {
      chiudi();
      i++;
      while (i < righe.length && !righe[i].trim().startsWith('```')) {
        out.add(Paragrafo([Segmento(righe[i])], codice: true, spazioDopo: 0, interlinea: 1.2));
        i++;
      }
      i++;
      continue;
    }
    final titolo = RegExp(r'^(#{1,6})\s+(.*)$').firstMatch(t);
    if (titolo != null) {
      chiudi();
      out.add(Paragrafo(segmentiMarkdown(titolo.group(2)!.replaceAll(RegExp(r'\s*#+$'), '')), titolo: titolo.group(1)!.length));
      i++;
      continue;
    }
    if (RegExp(r'^(\*\s*){3,}$|^(-\s*){3,}$|^(_\s*){3,}$').hasMatch(t)) {
      chiudi();
      out.add(LineaOrizzontale());
      i++;
      continue;
    }
    final elenco = RegExp(r'^(\s*)([-*+]|\d+[.)])\s+(.*)$').firstMatch(r);
    if (elenco != null) {
      chiudi();
      final livello = elenco.group(1)!.replaceAll('\t', '    ').length ~/ 2;
      final ordinato = elenco.group(2)!.contains(RegExp(r'\d'));
      numero = ordinato ? int.parse(RegExp(r'\d+').firstMatch(elenco.group(2)!)!.group(0)!) : 0;
      var testo = elenco.group(3)!;
      var segno = ordinato ? '$numero.' : (livello == 0 ? '•' : '–');
      final casella = RegExp(r'^\[([ xX])\]\s+').firstMatch(testo);
      if (casella != null) {
        segno = casella.group(1)!.trim().isEmpty ? '□' : '☑';
        testo = testo.substring(casella.end);
        segno = segno == '□' ? '[ ]' : '[x]';
      }
      out.add(Paragrafo(segmentiMarkdown(testo), segno: segno, livello: livello));
      i++;
      continue;
    }
    if (t.startsWith('>')) {
      chiudi();
      final q = <String>[];
      while (i < righe.length && righe[i].trim().startsWith('>')) {
        q.add(righe[i].trim().substring(1).trim());
        i++;
      }
      out.add(Paragrafo(segmentiMarkdown(q.join(' ')), citazione: true));
      continue;
    }
    if (t.startsWith('|') && i + 1 < righe.length && RegExp(r'^\|?\s*:?-+').hasMatch(righe[i + 1].trim())) {
      chiudi();
      List<String> celle(String s) {
        var x = s.trim();
        if (x.startsWith('|')) x = x.substring(1);
        if (x.endsWith('|')) x = x.substring(0, x.length - 1);
        return x.split('|').map((c) => c.trim()).toList();
      }

      final tab = <List<List<Paragrafo>>>[];
      tab.add([for (final c in celle(t)) [Paragrafo(segmentiMarkdown(c, grassetto: true))]]);
      i += 2;
      while (i < righe.length && righe[i].trim().startsWith('|')) {
        tab.add([for (final c in celle(righe[i])) [Paragrafo(segmentiMarkdown(c))]]);
        i++;
      }
      out.add(Tabella(tab, intestazione: true));
      continue;
    }
    final img = RegExp(r'^!\[[^\]]*\]\(([^)\s]+)').firstMatch(t);
    if (img != null && leggiImmagine != null) {
      chiudi();
      final d = leggiImmagine(img.group(1)!);
      if (d != null) out.add(BloccoImmagine(dati: d));
      i++;
      continue;
    }
    if (t.isEmpty) {
      chiudi();
    } else {
      // due spazi finali = a capo
      buf.add(r.endsWith('  ') ? '${t}\n' : t);
    }
    i++;
  }
  chiudi();
  return out;
}

// ---------------------------------------------------------------------------
// HTML (pagine salvate, esportazioni di posta e di editor): tag principali e stili in linea.

String decodificaEntita(String s) {
  const nomi = {
    'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'", 'nbsp': '\u00A0', 'egrave': 'è', 'eacute': 'é', 'agrave': 'à',
    'ograve': 'ò', 'ugrave': 'ù', 'igrave': 'ì', 'Egrave': 'È', 'Eacute': 'É', 'Agrave': 'À', 'Ograve': 'Ò', 'Ugrave': 'Ù',
    'Igrave': 'Ì', 'laquo': '«', 'raquo': '»', 'hellip': '…', 'mdash': '—', 'ndash': '–', 'rsquo': '’', 'lsquo': '‘',
    'rdquo': '”', 'ldquo': '“', 'euro': '€', 'copy': '©', 'reg': '®', 'deg': '°', 'middot': '·', 'bull': '•', 'times': '×',
    'ccedil': 'ç', 'ntilde': 'ñ', 'auml': 'ä', 'ouml': 'ö', 'uuml': 'ü', 'szlig': 'ß', 'shy': '\u00AD', 'trade': '™',
  };
  return s.replaceAllMapped(RegExp(r'&(#x[0-9a-fA-F]+|#\d+|[a-zA-Z]+);'), (m) {
    final e = m.group(1)!;
    if (e.startsWith('#x')) return String.fromCharCode(int.parse(e.substring(2), radix: 16));
    if (e.startsWith('#')) return String.fromCharCode(int.parse(e.substring(1)));
    return nomi[e] ?? m.group(0)!;
  });
}

class _StileHtml {
  bool grassetto = false, corsivo = false, sottolineato = false, barrato = false, codice = false, apice = false, pedice = false;
  Colore? colore;
  double? dimensione;
  String? collegamento;
  _StileHtml copia() => _StileHtml()
    ..grassetto = grassetto
    ..corsivo = corsivo
    ..sottolineato = sottolineato
    ..barrato = barrato
    ..codice = codice
    ..apice = apice
    ..pedice = pedice
    ..colore = colore
    ..dimensione = dimensione
    ..collegamento = collegamento;
}

Colore? coloreCss(String v) {
  v = v.trim().toLowerCase();
  const nomi = {'black': 0x000000, 'white': 0xFFFFFF, 'red': 0xFF0000, 'green': 0x008000, 'blue': 0x0000FF, 'gray': 0x808080, 'grey': 0x808080, 'navy': 0x000080, 'maroon': 0x800000, 'purple': 0x800080, 'orange': 0xFFA500, 'teal': 0x008080};
  if (nomi.containsKey(v)) return Colore.argb(nomi[v]!);
  final h = RegExp(r'^#([0-9a-f]{3}|[0-9a-f]{6})$').firstMatch(v);
  if (h != null) {
    var x = h.group(1)!;
    if (x.length == 3) x = x.split('').map((c) => '$c$c').join();
    return Colore.argb(int.parse(x, radix: 16));
  }
  final rgb = RegExp(r'rgba?\((\d+)[,\s]+(\d+)[,\s]+(\d+)').firstMatch(v);
  if (rgb != null) return Colore(int.parse(rgb.group(1)!) / 255, int.parse(rgb.group(2)!) / 255, int.parse(rgb.group(3)!) / 255);
  return null;
}

List<Blocco> blocchiDaHtml(String html, {Uint8List? Function(String src)? leggiImmagine}) {
  // si tolgono intestazione, script e stili
  var s = html.replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '');
  s = s.replaceAll(RegExp(r'<(script|style|head|noscript|template)\b.*?</\1\s*>', caseSensitive: false, dotAll: true), '');
  final out = <Blocco>[];
  final pila = <_StileHtml>[_StileHtml()];
  var segmenti = <Segmento>[];
  var titolo = 0;
  var allineamento = Allineamento.sinistra;
  var citazione = false, pre = false;
  final elenchi = <(bool, int)>[]; // (ordinato, contatore)
  String? segno;
  List<List<List<Paragrafo>>>? tabella;
  List<List<Paragrafo>>? rigaTab;
  List<Paragrafo>? cella;
  var testaTab = false;

  void chiudi() {
    final testo = segmenti.map((x) => x.testo).join();
    if (testo.trim().isNotEmpty || segno != null) {
      // spazi iniziali e finali del paragrafo
      if (!pre && segmenti.isNotEmpty) {
        segmenti[0] = segmenti[0].conTesto(segmenti[0].testo.replaceFirst(RegExp(r'^\s+'), ''));
        final u = segmenti.length - 1;
        segmenti[u] = segmenti[u].conTesto(segmenti[u].testo.replaceFirst(RegExp(r'\s+$'), ''));
      }
      final p = Paragrafo(segmenti, titolo: titolo, allineamento: allineamento, citazione: citazione, codice: pre, segno: segno, livello: elenchi.isEmpty ? 0 : elenchi.length - 1);
      if (cella != null) {
        cella!.add(p);
      } else {
        out.add(p);
      }
    }
    segmenti = <Segmento>[];
    segno = null;
  }

  void testo(String t) {
    var x = decodificaEntita(t);
    if (!pre) x = x.replaceAll(RegExp(r'\s+'), ' ');
    if (x.isEmpty) return;
    final st = pila.last;
    segmenti.add(Segmento(x,
        grassetto: st.grassetto,
        corsivo: st.corsivo,
        sottolineato: st.sottolineato,
        barrato: st.barrato,
        famiglia: st.codice ? 'Courier' : null,
        colore: st.colore,
        dimensione: st.dimensione,
        collegamento: st.collegamento,
        apice: st.apice,
        pedice: st.pedice));
  }

  String? attributo(String tag, String nome) {
    final m = RegExp('$nome\\s*=\\s*("([^"]*)"|\'([^\']*)\'|([^\\s>]+))', caseSensitive: false).firstMatch(tag);
    return m == null ? null : decodificaEntita(m.group(2) ?? m.group(3) ?? m.group(4) ?? '');
  }

  void stile(String tag, _StileHtml st) {
    final css = attributo(tag, 'style');
    if (css == null) return;
    for (final decl in css.split(';')) {
      final kv = decl.split(':');
      if (kv.length < 2) continue;
      final k = kv[0].trim().toLowerCase(), v = kv.sublist(1).join(':').trim().toLowerCase();
      switch (k) {
        case 'font-weight':
          st.grassetto = v == 'bold' || (int.tryParse(v) ?? 400) >= 600;
        case 'font-style':
          st.corsivo = v == 'italic' || v == 'oblique';
        case 'text-decoration':
        case 'text-decoration-line':
          if (v.contains('underline')) st.sottolineato = true;
          if (v.contains('line-through')) st.barrato = true;
        case 'color':
          st.colore = coloreCss(v);
        case 'font-size':
          final n = double.tryParse(v.replaceAll(RegExp(r'[a-z%]+$'), ''));
          if (n != null) {
            if (v.endsWith('px')) st.dimensione = n * 0.75;
            if (v.endsWith('pt')) st.dimensione = n;
            if (v.endsWith('em')) st.dimensione = n * 11.5;
          }
        case 'text-align':
          allineamento = switch (v) { 'center' => Allineamento.centro, 'right' => Allineamento.destra, 'justify' => Allineamento.giustificato, _ => Allineamento.sinistra };
      }
    }
  }

  final re = RegExp(r'<(/?)([a-zA-Z][a-zA-Z0-9]*)\b([^>]*)>|([^<]+)', dotAll: true);
  for (final m in re.allMatches(s)) {
    if (m.group(4) != null) {
      testo(m.group(4)!);
      continue;
    }
    final chiusura = m.group(1) == '/';
    final tag = m.group(2)!.toLowerCase();
    final attr = m.group(3) ?? '';
    const blocchi = {'p', 'div', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'li', 'blockquote', 'pre', 'section', 'article', 'header', 'footer', 'tr', 'td', 'th', 'dt', 'dd', 'figure', 'figcaption', 'address'};
    if (blocchi.contains(tag)) chiudi();
    if (!chiusura) {
      final st = pila.last.copia();
      switch (tag) {
        case 'b':
        case 'strong':
          st.grassetto = true;
        case 'i':
        case 'em':
        case 'cite':
        case 'var':
          st.corsivo = true;
        case 'u':
        case 'ins':
          st.sottolineato = true;
        case 's':
        case 'del':
        case 'strike':
          st.barrato = true;
        case 'code':
        case 'kbd':
        case 'tt':
          st.codice = true;
        case 'sup':
          st.apice = true;
        case 'sub':
          st.pedice = true;
        case 'a':
          st.collegamento = attributo(attr, 'href');
        case 'font':
          final c = attributo(attr, 'color');
          if (c != null) st.colore = coloreCss(c);
        case 'h1':
        case 'h2':
        case 'h3':
        case 'h4':
        case 'h5':
        case 'h6':
          titolo = int.parse(tag.substring(1));
        case 'blockquote':
          citazione = true;
        case 'pre':
          pre = true;
          st.codice = true;
        case 'ul':
          elenchi.add((false, 0));
        case 'ol':
          elenchi.add((true, int.tryParse(attributo(attr, 'start') ?? '') ?? 1));
        case 'li':
          if (elenchi.isNotEmpty) {
            final (ord, n) = elenchi.last;
            segno = ord ? '$n.' : (elenchi.length == 1 ? '•' : '–');
            if (ord) elenchi[elenchi.length - 1] = (true, n + 1);
          } else {
            segno = '•';
          }
        case 'br':
          if (segmenti.isNotEmpty) segmenti.add(const Segmento('\n'));
          continue;
        case 'hr':
          chiudi();
          out.add(LineaOrizzontale());
          continue;
        case 'img':
          final src = attributo(attr, 'src');
          if (src != null) {
            Uint8List? d;
            final dati = RegExp(r'^data:image/[a-z]+;base64,(.*)$', dotAll: true).firstMatch(src);
            if (dati != null) {
              try {
                d = base64Decode(dati.group(1)!.replaceAll(RegExp(r'\s'), ''));
              } catch (_) {}
            } else if (leggiImmagine != null) {
              d = leggiImmagine(src);
            }
            if (d != null) {
              chiudi();
              final w = double.tryParse(attributo(attr, 'width') ?? '');
              out.add(BloccoImmagine(dati: d, larghezzaPunti: w == null ? null : w * 0.75));
            }
          }
          continue;
        case 'table':
          chiudi();
          tabella = [];
          testaTab = false;
        case 'tr':
          rigaTab = [];
          tabella?.add(rigaTab!);
        case 'td':
        case 'th':
          cella = [];
          rigaTab?.add(cella!);
          if (tag == 'th') {
            st.grassetto = true;
            if (tabella != null && tabella!.length == 1) testaTab = true;
          }
        case 'p':
        case 'div':
          break;
      }
      stile(attr, st);
      if (!const {'meta', 'link', 'input', 'col', 'wbr', 'source', 'area', 'base'}.contains(tag) && !attr.trimRight().endsWith('/')) {
        pila.add(st);
      }
    } else {
      switch (tag) {
        case 'h1':
        case 'h2':
        case 'h3':
        case 'h4':
        case 'h5':
        case 'h6':
          titolo = 0;
        case 'blockquote':
          citazione = false;
        case 'pre':
          pre = false;
        case 'ul':
        case 'ol':
          if (elenchi.isNotEmpty) elenchi.removeLast();
        case 'td':
        case 'th':
          cella = null;
        case 'table':
          if (tabella != null && tabella!.isNotEmpty) out.add(Tabella(tabella!, intestazione: testaTab));
          tabella = null;
          rigaTab = null;
          cella = null;
      }
      if (pila.length > 1) pila.removeLast();
      if (blocchi.contains(tag)) allineamento = Allineamento.sinistra;
    }
  }
  chiudi();
  return out;
}

// ---------------------------------------------------------------------------
// RTF (WordPad, TextEdit, esportazioni di Word)

List<Blocco> blocchiDaRtf(String rtf) {
  final out = <Blocco>[];
  var segmenti = <Segmento>[];
  final colori = <Colore>[];
  final pila = <Map<String, Object?>>[];
  var st = <String, Object?>{'b': false, 'i': false, 'ul': false, 'strike': false, 'fs': null, 'cf': 0, 'salta': false, 'uc': 1, 'super': false, 'sub': false};
  var allineamento = Allineamento.sinistra;
  var elenco = false;
  final buf = StringBuffer();
  var daSaltare = 0;

  void svuota() {
    if (buf.isEmpty) return;
    final c = (st['cf'] as int) < colori.length ? colori[st['cf'] as int] : null;
    segmenti.add(Segmento(buf.toString(),
        grassetto: st['b'] as bool,
        corsivo: st['i'] as bool,
        sottolineato: st['ul'] as bool,
        barrato: st['strike'] as bool,
        dimensione: st['fs'] as double?,
        colore: (st['cf'] as int) == 0 ? null : c,
        apice: st['super'] as bool,
        pedice: st['sub'] as bool));
    buf.clear();
  }

  void paragrafo() {
    svuota();
    final t = segmenti.map((s) => s.testo).join();
    if (t.trim().isNotEmpty) {
      out.add(Paragrafo(segmenti, allineamento: allineamento, segno: elenco ? '•' : null));
    } else {
      out.add(Paragrafo([const Segmento('')], spazioDopo: 0));
    }
    segmenti = <Segmento>[];
  }

  var i = 0;
  var inTabellaColori = false;
  var coloreCorrente = [0, 0, 0];
  while (i < rtf.length) {
    final c = rtf[i];
    if (c == '{') {
      svuota();
      pila.add(Map.of(st));
      i++;
      // destinazioni da ignorare
      final resto = rtf.substring(i, (i + 40).clamp(0, rtf.length));
      if (RegExp(r'^\\\*').hasMatch(resto) ||
          RegExp(r'^\\(fonttbl|stylesheet|info|pict|object|header|footer|headerl|headerr|footerl|footerr|listtable|listoverridetable|rsidtbl|generator|xmlnstbl|themedata|colorschememapping|latentstyles|datastore)\b').hasMatch(resto)) {
        st['salta'] = true;
      }
      if (resto.startsWith('\\colortbl')) {
        inTabellaColori = true;
        st['salta'] = true;
      }
      continue;
    }
    if (c == '}') {
      svuota();
      if (pila.isNotEmpty) st = pila.removeLast();
      inTabellaColori = false;
      i++;
      continue;
    }
    if (c == '\\') {
      i++;
      if (i >= rtf.length) break;
      final n = rtf[i];
      if (n == '\\' || n == '{' || n == '}') {
        if (!(st['salta'] as bool)) buf.write(n);
        i++;
        continue;
      }
      if (n == "'") {
        final h = int.tryParse(rtf.substring(i + 1, (i + 3).clamp(0, rtf.length)), radix: 16);
        i += 3;
        if (daSaltare > 0) {
          daSaltare--;
          continue;
        }
        if (h != null && !(st['salta'] as bool)) buf.write(latin1.decode([h]).replaceAll('\u0080', '€'));
        continue;
      }
      if (n == '~') {
        if (!(st['salta'] as bool)) buf.write('\u00A0');
        i++;
        continue;
      }
      if (n == '-' || n == '_') {
        i++;
        continue;
      }
      final m = RegExp(r'^([a-zA-Z]+)(-?\d+)? ?').matchAsPrefix(rtf, i);
      if (m == null) {
        i++;
        continue;
      }
      i = m.end;
      final parola = m.group(1)!;
      final v = m.group(2) == null ? null : int.parse(m.group(2)!);
      if (inTabellaColori) {
        switch (parola) {
          case 'red':
            coloreCorrente[0] = v ?? 0;
          case 'green':
            coloreCorrente[1] = v ?? 0;
          case 'blue':
            coloreCorrente[2] = v ?? 0;
        }
        continue;
      }
      if (st['salta'] as bool) continue;
      switch (parola) {
        case 'par':
          paragrafo();
        case 'line':
          buf.write('\n');
        case 'tab':
          buf.write('    ');
        case 'pard':
          svuota();
          allineamento = Allineamento.sinistra;
          elenco = false;
        case 'plain':
          svuota();
          st['b'] = false;
          st['i'] = false;
          st['ul'] = false;
          st['strike'] = false;
          st['fs'] = null;
          st['cf'] = 0;
          st['super'] = false;
          st['sub'] = false;
        case 'b':
          svuota();
          st['b'] = v != 0;
        case 'i':
          svuota();
          st['i'] = v != 0;
        case 'ul':
          svuota();
          st['ul'] = v != 0;
        case 'ulnone':
          svuota();
          st['ul'] = false;
        case 'strike':
          svuota();
          st['strike'] = v != 0;
        case 'super':
          svuota();
          st['super'] = true;
        case 'sub':
          svuota();
          st['sub'] = true;
        case 'nosupersub':
          svuota();
          st['super'] = false;
          st['sub'] = false;
        case 'fs':
          svuota();
          st['fs'] = (v ?? 24) / 2;
        case 'cf':
          svuota();
          st['cf'] = v ?? 0;
        case 'qc':
          allineamento = Allineamento.centro;
        case 'qr':
          allineamento = Allineamento.destra;
        case 'qj':
          allineamento = Allineamento.giustificato;
        case 'ql':
          allineamento = Allineamento.sinistra;
        case 'pntext':
        case 'ls':
          elenco = true;
        case 'page':
          paragrafo();
          out.add(InterruzionePagina());
        case 'uc':
          st['uc'] = v ?? 1;
        case 'u':
          var cp = v ?? 0;
          if (cp < 0) cp += 65536;
          buf.writeCharCode(cp);
          daSaltare = st['uc'] as int;
        case 'emdash':
          buf.write('—');
        case 'endash':
          buf.write('–');
        case 'bullet':
          buf.write('•');
        case 'lquote':
          buf.write('‘');
        case 'rquote':
          buf.write('’');
        case 'ldblquote':
          buf.write('“');
        case 'rdblquote':
          buf.write('”');
      }
      continue;
    }
    if (c == ';' && inTabellaColori) {
      colori.add(Colore(coloreCorrente[0] / 255, coloreCorrente[1] / 255, coloreCorrente[2] / 255));
      coloreCorrente = [0, 0, 0];
      i++;
      continue;
    }
    if (c == '\r' || c == '\n') {
      i++;
      continue;
    }
    if (daSaltare > 0) {
      daSaltare--;
      i++;
      continue;
    }
    if (!(st['salta'] as bool)) buf.write(c);
    i++;
  }
  paragrafo();
  // si tolgono i paragrafi vuoti in fondo
  while (out.isNotEmpty && out.last is Paragrafo && (out.last as Paragrafo).testo.trim().isEmpty) {
    out.removeLast();
  }
  return out;
}
