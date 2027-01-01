// Oggetti del formato PDF (ISO 32000-1, §7.3).
//
// Ogni valore presente in un file PDF è uno di questi tipi: null, booleano,
// numero, stringa, nome, array, dizionario, stream o riferimento indiretto.

import 'dart:convert';
import 'dart:typed_data';

abstract class PdfOggetto {
  const PdfOggetto();
}

class PdfNull extends PdfOggetto {
  const PdfNull._();
  static const PdfNull istanza = PdfNull._();
  @override
  String toString() => 'null';
}

class PdfBool extends PdfOggetto {
  final bool valore;
  const PdfBool(this.valore);
  @override
  bool operator ==(Object other) => other is PdfBool && other.valore == valore;
  @override
  int get hashCode => valore.hashCode;
  @override
  String toString() => valore ? 'true' : 'false';
}

class PdfNumero extends PdfOggetto {
  final num valore;

  /// true se nel file era scritto come intero (senza punto decimale).
  final bool intero;
  const PdfNumero(this.valore, {bool? intero}) : intero = intero ?? valore is int;
  factory PdfNumero.reale(double v) => PdfNumero(v, intero: false);
  int get comeIntero => valore.toInt();
  double get comeReale => valore.toDouble();
  @override
  bool operator ==(Object other) => other is PdfNumero && other.valore == valore;
  @override
  int get hashCode => valore.hashCode;
  @override
  String toString() => valore.toString();
}

class PdfStringa extends PdfOggetto {
  final Uint8List byte;

  /// true se nel file era scritta in esadecimale (<...>): la si riscrive allo stesso modo.
  final bool esadecimale;
  PdfStringa(this.byte, {this.esadecimale = false});

  /// Stringa di testo: PDFDocEncoding se possibile, altrimenti UTF-16BE con BOM.
  factory PdfStringa.testo(String s) {
    final soloLatino = s.runes.every((r) => r < 128 || pdfDocInverso.containsKey(r));
    if (soloLatino) {
      return PdfStringa(Uint8List.fromList(
          s.runes.map((r) => r < 128 ? r : pdfDocInverso[r]!).toList()));
    }
    final b = BytesBuilder();
    b.add([0xFE, 0xFF]);
    for (final u in s.codeUnits) {
      b.add([u >> 8, u & 0xFF]);
    }
    return PdfStringa(b.toBytes());
  }

  factory PdfStringa.ascii(String s) => PdfStringa(Uint8List.fromList(latin1.encode(s)));

  /// Decodifica come "text string" (§7.9.2.2): UTF-16BE con BOM, UTF-8 con BOM, oppure PDFDocEncoding.
  String get testo {
    if (byte.length >= 2 && byte[0] == 0xFE && byte[1] == 0xFF) {
      final unita = <int>[];
      for (var i = 2; i + 1 < byte.length; i += 2) {
        unita.add((byte[i] << 8) | byte[i + 1]);
      }
      return String.fromCharCodes(unita);
    }
    if (byte.length >= 3 && byte[0] == 0xEF && byte[1] == 0xBB && byte[2] == 0xBF) {
      return utf8.decode(byte.sublist(3), allowMalformed: true);
    }
    return String.fromCharCodes(byte.map((c) => pdfDocEncoding[c]));
  }

  String get latino => latin1.decode(byte, allowInvalid: true);

  @override
  bool operator ==(Object other) {
    if (other is! PdfStringa || other.byte.length != byte.length) return false;
    for (var i = 0; i < byte.length; i++) {
      if (other.byte[i] != byte[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(byte);
  @override
  String toString() => '($testo)';
}

class PdfNome extends PdfOggetto {
  final String nome;
  const PdfNome(this.nome);
  @override
  bool operator ==(Object other) => other is PdfNome && other.nome == nome;
  @override
  int get hashCode => nome.hashCode;
  @override
  String toString() => '/$nome';
}

class PdfArray extends PdfOggetto {
  final List<PdfOggetto> elementi;
  PdfArray([List<PdfOggetto>? e]) : elementi = e ?? <PdfOggetto>[];
  factory PdfArray.numeri(Iterable<num> v) => PdfArray(v.map((n) => PdfNumero(n)).toList());
  int get length => elementi.length;
  PdfOggetto operator [](int i) => elementi[i];
  void operator []=(int i, PdfOggetto v) => elementi[i] = v;
  void add(PdfOggetto v) => elementi.add(v);
  @override
  String toString() => '[${elementi.join(' ')}]';
}

class PdfDizionario extends PdfOggetto {
  final Map<String, PdfOggetto> voci;
  PdfDizionario([Map<String, PdfOggetto>? v]) : voci = v ?? <String, PdfOggetto>{};
  PdfOggetto? operator [](String k) => voci[k];
  void operator []=(String k, PdfOggetto? v) {
    if (v == null || v is PdfNull) {
      voci.remove(k);
    } else {
      voci[k] = v;
    }
  }

  bool contiene(String k) => voci.containsKey(k);
  void rimuovi(String k) => voci.remove(k);
  String? nome(String k) {
    final v = voci[k];
    return v is PdfNome ? v.nome : null;
  }

  PdfDizionario copia() => PdfDizionario(Map.of(voci));
  @override
  String toString() => '<<${voci.entries.map((e) => '/${e.key} ${e.value}').join(' ')}>>';
}

class PdfStream extends PdfOggetto {
  final PdfDizionario dizionario;

  /// Byte così come sono nel file (ancora compressi/filtrati).
  Uint8List grezzo;
  PdfStream(this.dizionario, this.grezzo);
  @override
  String toString() => 'stream${dizionario}[${grezzo.length} byte]';
}

class PdfRif extends PdfOggetto {
  final int numero;
  final int generazione;
  const PdfRif(this.numero, [this.generazione = 0]);
  @override
  bool operator ==(Object other) => other is PdfRif && other.numero == numero && other.generazione == generazione;
  @override
  int get hashCode => numero * 31 + generazione;
  @override
  String toString() => '$numero $generazione R';
}

/// Operatore dentro un content stream (non è un oggetto del file, ma lo produce lo stesso lessico).
class PdfOperatore extends PdfOggetto {
  final String nome;
  const PdfOperatore(this.nome);
  @override
  String toString() => nome;
}

// ---------------------------------------------------------------------------
// PDFDocEncoding (Allegato D.2): differisce da Latin-1 in 0x18–0x1F e 0x80–0xA0.

final List<int> pdfDocEncoding = _costruisciPdfDoc();
final Map<int, int> pdfDocInverso = {
  for (var i = 128; i < 256; i++)
    if (pdfDocEncoding[i] != 0xFFFD) pdfDocEncoding[i]: i,
};

List<int> _costruisciPdfDoc() {
  final t = List<int>.generate(256, (i) => i);
  const speciali = {
    0x18: 0x02D8, 0x19: 0x02C7, 0x1A: 0x02C6, 0x1B: 0x02D9, 0x1C: 0x02DD, 0x1D: 0x02DB, 0x1E: 0x02DA, 0x1F: 0x02DC,
    0x80: 0x2022, 0x81: 0x2020, 0x82: 0x2021, 0x83: 0x2026, 0x84: 0x2014, 0x85: 0x2013, 0x86: 0x0192, 0x87: 0x2044,
    0x88: 0x2039, 0x89: 0x203A, 0x8A: 0x2212, 0x8B: 0x2030, 0x8C: 0x201E, 0x8D: 0x201C, 0x8E: 0x201D, 0x8F: 0x2018,
    0x90: 0x2019, 0x91: 0x201A, 0x92: 0x2122, 0x93: 0xFB01, 0x94: 0xFB02, 0x95: 0x0141, 0x96: 0x0152, 0x97: 0x0160,
    0x98: 0x0178, 0x99: 0x017D, 0x9A: 0x0131, 0x9B: 0x0142, 0x9C: 0x0153, 0x9D: 0x0161, 0x9E: 0x017E, 0x9F: 0xFFFD,
    0xA0: 0x20AC, 0xAD: 0xFFFD,
  };
  speciali.forEach((k, v) => t[k] = v);
  return t;
}

// ---------------------------------------------------------------------------
// Aiuti di lettura con valori predefiniti.

extension AiutiOggetto on PdfOggetto? {
  num? get numero => this is PdfNumero ? (this as PdfNumero).valore : null;
  double? get reale => this is PdfNumero ? (this as PdfNumero).comeReale : null;
  int? get intero => this is PdfNumero ? (this as PdfNumero).comeIntero : null;
  String? get nomeStr => this is PdfNome ? (this as PdfNome).nome : null;
  bool? get booleano => this is PdfBool ? (this as PdfBool).valore : null;
}
