// Metriche dei 14 font standard (Adobe Core14 AFM): larghezze, ascendenti e discendenti.
// Le lettere accentate hanno la larghezza della lettera di base, come negli AFM originali.

import 'codifiche.dart';

const Map<String, int> _helvetica = {
  'space': 278, 'exclam': 278, 'quotedbl': 355, 'numbersign': 556, 'dollar': 556, 'percent': 889,
  'ampersand': 667, 'quoteright': 222, 'parenleft': 333, 'parenright': 333, 'asterisk': 389, 'plus': 584,
  'comma': 278, 'hyphen': 333, 'period': 278, 'slash': 278, 'zero': 556, 'one': 556,
  'two': 556, 'three': 556, 'four': 556, 'five': 556, 'six': 556, 'seven': 556,
  'eight': 556, 'nine': 556, 'colon': 278, 'semicolon': 278, 'less': 584, 'equal': 584,
  'greater': 584, 'question': 556, 'at': 1015, 'A': 667, 'B': 667, 'C': 722,
  'D': 722, 'E': 667, 'F': 611, 'G': 778, 'H': 722, 'I': 278,
  'J': 500, 'K': 667, 'L': 556, 'M': 833, 'N': 722, 'O': 778,
  'P': 667, 'Q': 778, 'R': 722, 'S': 667, 'T': 611, 'U': 722,
  'V': 667, 'W': 944, 'X': 667, 'Y': 667, 'Z': 611, 'bracketleft': 278,
  'backslash': 278, 'bracketright': 278, 'asciicircum': 469, 'underscore': 556, 'quoteleft': 222, 'a': 556,
  'b': 556, 'c': 500, 'd': 556, 'e': 556, 'f': 278, 'g': 556,
  'h': 556, 'i': 222, 'j': 222, 'k': 500, 'l': 222, 'm': 833,
  'n': 556, 'o': 556, 'p': 556, 'q': 556, 'r': 333, 's': 500,
  't': 278, 'u': 556, 'v': 500, 'w': 722, 'x': 500, 'y': 500,
  'z': 500, 'braceleft': 334, 'bar': 260, 'braceright': 334, 'asciitilde': 584, 'quotesingle': 191,
  'grave': 333, 'quotedblleft': 333, 'quotedblright': 333, 'quotesinglbase': 222, 'quotedblbase': 333, 'endash': 556,
  'emdash': 1000, 'bullet': 350, 'ellipsis': 1000, 'Euro': 556, 'degree': 400, 'copyright': 737,
  'registered': 737, 'trademark': 1000, 'guillemotleft': 556, 'guillemotright': 556, 'AE': 1000, 'ae': 889,
  'OE': 1000, 'oe': 944, 'germandbls': 611, 'fi': 500, 'fl': 500, 'dotlessi': 278,
  'section': 556, 'paragraph': 537, 'cent': 556, 'sterling': 556, 'yen': 556, 'exclamdown': 333,
  'questiondown': 611, 'dagger': 556, 'daggerdbl': 556, 'periodcentered': 278, 'multiply': 584, 'divide': 584,
  'plusminus': 584, 'mu': 556, 'ordfeminine': 370, 'ordmasculine': 365,
};

const Map<String, int> _helveticaGrassetto = {
  'space': 278, 'exclam': 333, 'quotedbl': 474, 'numbersign': 556, 'dollar': 556, 'percent': 889,
  'ampersand': 722, 'quoteright': 278, 'parenleft': 333, 'parenright': 333, 'asterisk': 389, 'plus': 584,
  'comma': 278, 'hyphen': 333, 'period': 278, 'slash': 278, 'zero': 556, 'one': 556,
  'two': 556, 'three': 556, 'four': 556, 'five': 556, 'six': 556, 'seven': 556,
  'eight': 556, 'nine': 556, 'colon': 333, 'semicolon': 333, 'less': 584, 'equal': 584,
  'greater': 584, 'question': 611, 'at': 975, 'A': 722, 'B': 722, 'C': 722,
  'D': 722, 'E': 667, 'F': 611, 'G': 778, 'H': 722, 'I': 278,
  'J': 556, 'K': 722, 'L': 611, 'M': 833, 'N': 722, 'O': 778,
  'P': 667, 'Q': 778, 'R': 722, 'S': 667, 'T': 611, 'U': 722,
  'V': 667, 'W': 944, 'X': 667, 'Y': 667, 'Z': 611, 'bracketleft': 333,
  'backslash': 278, 'bracketright': 333, 'asciicircum': 584, 'underscore': 556, 'quoteleft': 278, 'a': 556,
  'b': 611, 'c': 556, 'd': 611, 'e': 556, 'f': 333, 'g': 611,
  'h': 611, 'i': 278, 'j': 278, 'k': 556, 'l': 278, 'm': 889,
  'n': 611, 'o': 611, 'p': 611, 'q': 611, 'r': 389, 's': 556,
  't': 333, 'u': 611, 'v': 556, 'w': 778, 'x': 556, 'y': 556,
  'z': 500, 'braceleft': 389, 'bar': 280, 'braceright': 389, 'asciitilde': 584, 'quotesingle': 238,
  'grave': 333, 'quotedblleft': 500, 'quotedblright': 500, 'quotesinglbase': 278, 'quotedblbase': 500, 'endash': 556,
  'emdash': 1000, 'bullet': 350, 'ellipsis': 1000, 'Euro': 556, 'degree': 400, 'copyright': 737,
  'registered': 737, 'trademark': 1000, 'guillemotleft': 556, 'guillemotright': 556, 'AE': 1000, 'ae': 889,
  'OE': 1000, 'oe': 944, 'germandbls': 611, 'fi': 611, 'fl': 611, 'dotlessi': 278,
  'section': 556, 'paragraph': 556, 'cent': 556, 'sterling': 556, 'yen': 556, 'exclamdown': 333,
  'questiondown': 611, 'dagger': 556, 'daggerdbl': 556, 'periodcentered': 278, 'multiply': 584, 'divide': 584,
  'plusminus': 584, 'mu': 611, 'ordfeminine': 370, 'ordmasculine': 365,
};

const Map<String, int> _times = {
  'space': 250, 'exclam': 333, 'quotedbl': 408, 'numbersign': 500, 'dollar': 500, 'percent': 833,
  'ampersand': 778, 'quoteright': 333, 'parenleft': 333, 'parenright': 333, 'asterisk': 500, 'plus': 564,
  'comma': 250, 'hyphen': 333, 'period': 250, 'slash': 278, 'zero': 500, 'one': 500,
  'two': 500, 'three': 500, 'four': 500, 'five': 500, 'six': 500, 'seven': 500,
  'eight': 500, 'nine': 500, 'colon': 278, 'semicolon': 278, 'less': 564, 'equal': 564,
  'greater': 564, 'question': 444, 'at': 921, 'A': 722, 'B': 667, 'C': 667,
  'D': 722, 'E': 611, 'F': 556, 'G': 722, 'H': 722, 'I': 333,
  'J': 389, 'K': 722, 'L': 611, 'M': 889, 'N': 722, 'O': 722,
  'P': 556, 'Q': 722, 'R': 667, 'S': 556, 'T': 611, 'U': 722,
  'V': 722, 'W': 944, 'X': 722, 'Y': 722, 'Z': 611, 'bracketleft': 333,
  'backslash': 278, 'bracketright': 333, 'asciicircum': 469, 'underscore': 500, 'quoteleft': 333, 'a': 444,
  'b': 500, 'c': 444, 'd': 500, 'e': 444, 'f': 333, 'g': 500,
  'h': 500, 'i': 278, 'j': 278, 'k': 500, 'l': 278, 'm': 778,
  'n': 500, 'o': 500, 'p': 500, 'q': 500, 'r': 333, 's': 389,
  't': 278, 'u': 500, 'v': 500, 'w': 722, 'x': 500, 'y': 500,
  'z': 444, 'braceleft': 480, 'bar': 200, 'braceright': 480, 'asciitilde': 541, 'quotesingle': 180,
  'grave': 333, 'quotedblleft': 444, 'quotedblright': 444, 'quotesinglbase': 333, 'quotedblbase': 444, 'endash': 500,
  'emdash': 1000, 'bullet': 350, 'ellipsis': 1000, 'Euro': 500, 'degree': 400, 'copyright': 760,
  'registered': 760, 'trademark': 980, 'guillemotleft': 500, 'guillemotright': 500, 'AE': 889, 'ae': 667,
  'OE': 889, 'oe': 722, 'germandbls': 500, 'fi': 556, 'fl': 556, 'dotlessi': 278,
  'section': 500, 'paragraph': 453, 'cent': 500, 'sterling': 500, 'yen': 500, 'exclamdown': 333,
  'questiondown': 444, 'dagger': 500, 'daggerdbl': 500, 'periodcentered': 250, 'multiply': 564, 'divide': 564,
  'plusminus': 564, 'mu': 500, 'ordfeminine': 276, 'ordmasculine': 310,
};

const Map<String, int> _timesGrassetto = {
  'space': 250, 'exclam': 333, 'quotedbl': 555, 'numbersign': 500, 'dollar': 500, 'percent': 1000,
  'ampersand': 833, 'quoteright': 333, 'parenleft': 333, 'parenright': 333, 'asterisk': 500, 'plus': 570,
  'comma': 250, 'hyphen': 333, 'period': 250, 'slash': 278, 'zero': 500, 'one': 500,
  'two': 500, 'three': 500, 'four': 500, 'five': 500, 'six': 500, 'seven': 500,
  'eight': 500, 'nine': 500, 'colon': 333, 'semicolon': 333, 'less': 570, 'equal': 570,
  'greater': 570, 'question': 500, 'at': 930, 'A': 722, 'B': 667, 'C': 722,
  'D': 722, 'E': 667, 'F': 611, 'G': 778, 'H': 778, 'I': 389,
  'J': 500, 'K': 778, 'L': 667, 'M': 944, 'N': 722, 'O': 778,
  'P': 611, 'Q': 778, 'R': 722, 'S': 556, 'T': 667, 'U': 722,
  'V': 722, 'W': 1000, 'X': 722, 'Y': 722, 'Z': 667, 'bracketleft': 333,
  'backslash': 278, 'bracketright': 333, 'asciicircum': 581, 'underscore': 500, 'quoteleft': 333, 'a': 500,
  'b': 556, 'c': 444, 'd': 556, 'e': 444, 'f': 333, 'g': 500,
  'h': 556, 'i': 278, 'j': 333, 'k': 556, 'l': 278, 'm': 833,
  'n': 556, 'o': 500, 'p': 556, 'q': 556, 'r': 444, 's': 389,
  't': 333, 'u': 556, 'v': 500, 'w': 722, 'x': 500, 'y': 500,
  'z': 444, 'braceleft': 394, 'bar': 220, 'braceright': 394, 'asciitilde': 520, 'quotesingle': 278,
  'grave': 333, 'quotedblleft': 500, 'quotedblright': 500, 'quotesinglbase': 333, 'quotedblbase': 500, 'endash': 500,
  'emdash': 1000, 'bullet': 350, 'ellipsis': 1000, 'Euro': 500, 'degree': 400, 'copyright': 747,
  'registered': 747, 'trademark': 1000, 'guillemotleft': 500, 'guillemotright': 500, 'AE': 1000, 'ae': 722,
  'OE': 1000, 'oe': 722, 'germandbls': 556, 'fi': 556, 'fl': 556, 'dotlessi': 278,
  'section': 500, 'paragraph': 540, 'cent': 500, 'sterling': 500, 'yen': 500, 'exclamdown': 333,
  'questiondown': 500, 'dagger': 500, 'daggerdbl': 500, 'periodcentered': 250, 'multiply': 570, 'divide': 570,
  'plusminus': 570, 'mu': 556, 'ordfeminine': 300, 'ordmasculine': 330,
};


const _accenti = ['grave', 'acute', 'circumflex', 'tilde', 'dieresis', 'ring', 'cedilla', 'caron', 'macron', 'breve', 'ogonek', 'dotaccent', 'hungarumlaut', 'commaaccent', 'slash'];

String _base(String nome) {
  for (final a in _accenti) {
    if (nome.length > a.length && nome.endsWith(a)) {
      final b = nome.substring(0, nome.length - a.length);
      if (b.length == 1) return b;
    }
  }
  return nome;
}

enum _Famiglia { helvetica, times, courier, simbolo }

(_Famiglia, bool)? _famiglia(String nome) {
  final n = nome.toLowerCase().replaceAll(' ', '').replaceAll(',', '-');
  final grassetto = n.contains('bold') || n.contains('black') || n.contains('heavy');
  if (n.startsWith('courier') || n.contains('couriernew')) return (_Famiglia.courier, grassetto);
  if (n.startsWith('helvetica') || n.startsWith('arial') || n.contains('sans')) return (_Famiglia.helvetica, grassetto);
  if (n.startsWith('times') || n.contains('roman') || n.contains('serif') || n.contains('georgia') || n.contains('garamond')) return (_Famiglia.times, grassetto);
  if (n.startsWith('symbol') || n.startsWith('zapfdingbats') || n.startsWith('wingdings')) return (_Famiglia.simbolo, grassetto);
  return null;
}

/// Larghezza (unità /1000) del glifo in uno dei font standard, o in un font dal nome riconoscibile.
double? standard14Larghezza(String nomeFont, String glifo) {
  final f = _famiglia(nomeFont);
  if (f == null) return null;
  switch (f.$1) {
    case _Famiglia.courier:
      return 600;
    case _Famiglia.simbolo:
      return 600;
    case _Famiglia.helvetica:
      final t = f.$2 ? _helveticaGrassetto : _helvetica;
      return (t[glifo] ?? t[_base(glifo)])?.toDouble();
    case _Famiglia.times:
      final t = f.$2 ? _timesGrassetto : _times;
      return (t[glifo] ?? t[_base(glifo)])?.toDouble();
  }
}

double? standard14Ascendente(String nomeFont) {
  final f = _famiglia(nomeFont);
  if (f == null) return null;
  switch (f.$1) {
    case _Famiglia.courier:
      return 629;
    case _Famiglia.times:
      return 683;
    default:
      return 718;
  }
}

double? standard14Discendente(String nomeFont) {
  final f = _famiglia(nomeFont);
  if (f == null) return null;
  switch (f.$1) {
    case _Famiglia.courier:
      return -157;
    case _Famiglia.times:
      return -217;
    default:
      return -207;
  }
}

/// Codifica predefinita dei font standard (Symbol e ZapfDingbats hanno la loro: qui si usa la Standard).
List<String?>? standard14Codifica(String nomeFont) {
  final f = _famiglia(nomeFont);
  if (f == null || f.$1 == _Famiglia.simbolo) return null;
  return codificaStandard;
}
