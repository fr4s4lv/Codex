// Codificatore JPEG baseline (ITU T.81): per ricomprimere le immagini nell'ottimizzazione dei PDF.

import 'dart:math' as math;
import 'dart:typed_data';

const _zigzag = [
  0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, 12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6, 7, 14, 21, 28, //
  35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51, 58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63,
];

const _qLum = [
  16, 11, 10, 16, 24, 40, 51, 61, 12, 12, 14, 19, 26, 58, 60, 55, 14, 13, 16, 24, 40, 57, 69, 56, 14, 17, 22, 29, 51, 87, 80, 62, //
  18, 22, 37, 56, 68, 109, 103, 77, 24, 35, 55, 64, 81, 104, 113, 92, 49, 64, 78, 87, 103, 121, 120, 101, 72, 92, 95, 98, 112, 100, 103, 99,
];

const _qCrom = [
  17, 18, 24, 47, 99, 99, 99, 99, 18, 21, 26, 66, 99, 99, 99, 99, 24, 26, 56, 99, 99, 99, 99, 99, 47, 66, 99, 99, 99, 99, 99, 99, //
  99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99,
];

const bitsDcLum = [0, 1, 5, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0];
const valDc = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11];
const bitsDcCrom = [0, 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0];
const bitsAcLum = [0, 2, 1, 3, 3, 2, 4, 3, 5, 5, 4, 4, 0, 0, 1, 0x7d];
const valAcLum = [
  0x01, 0x02, 0x03, 0x00, 0x04, 0x11, 0x05, 0x12, 0x21, 0x31, 0x41, 0x06, 0x13, 0x51, 0x61, 0x07, 0x22, 0x71, 0x14, 0x32, 0x81, 0x91, 0xa1, 0x08, //
  0x23, 0x42, 0xb1, 0xc1, 0x15, 0x52, 0xd1, 0xf0, 0x24, 0x33, 0x62, 0x72, 0x82, 0x09, 0x0a, 0x16, 0x17, 0x18, 0x19, 0x1a, 0x25, 0x26, 0x27, 0x28,
  0x29, 0x2a, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3a, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49, 0x4a, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59,
  0x5a, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6a, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7a, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89,
  0x8a, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9a, 0xa2, 0xa3, 0xa4, 0xa5, 0xa6, 0xa7, 0xa8, 0xa9, 0xaa, 0xb2, 0xb3, 0xb4, 0xb5, 0xb6,
  0xb7, 0xb8, 0xb9, 0xba, 0xc2, 0xc3, 0xc4, 0xc5, 0xc6, 0xc7, 0xc8, 0xc9, 0xca, 0xd2, 0xd3, 0xd4, 0xd5, 0xd6, 0xd7, 0xd8, 0xd9, 0xda, 0xe1, 0xe2,
  0xe3, 0xe4, 0xe5, 0xe6, 0xe7, 0xe8, 0xe9, 0xea, 0xf1, 0xf2, 0xf3, 0xf4, 0xf5, 0xf6, 0xf7, 0xf8, 0xf9, 0xfa,
];
const bitsAcCrom = [0, 2, 1, 2, 4, 4, 3, 4, 7, 5, 4, 4, 0, 1, 2, 0x77];
const valAcCrom = [
  0x00, 0x01, 0x02, 0x03, 0x11, 0x04, 0x05, 0x21, 0x31, 0x06, 0x12, 0x41, 0x51, 0x07, 0x61, 0x71, 0x13, 0x22, 0x32, 0x81, 0x08, 0x14, 0x42, 0x91, //
  0xa1, 0xb1, 0xc1, 0x09, 0x23, 0x33, 0x52, 0xf0, 0x15, 0x62, 0x72, 0xd1, 0x0a, 0x16, 0x24, 0x34, 0xe1, 0x25, 0xf1, 0x17, 0x18, 0x19, 0x1a, 0x26,
  0x27, 0x28, 0x29, 0x2a, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3a, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49, 0x4a, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58,
  0x59, 0x5a, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6a, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7a, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87,
  0x88, 0x89, 0x8a, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9a, 0xa2, 0xa3, 0xa4, 0xa5, 0xa6, 0xa7, 0xa8, 0xa9, 0xaa, 0xb2, 0xb3, 0xb4,
  0xb5, 0xb6, 0xb7, 0xb8, 0xb9, 0xba, 0xc2, 0xc3, 0xc4, 0xc5, 0xc6, 0xc7, 0xc8, 0xc9, 0xca, 0xd2, 0xd3, 0xd4, 0xd5, 0xd6, 0xd7, 0xd8, 0xd9, 0xda,
  0xe2, 0xe3, 0xe4, 0xe5, 0xe6, 0xe7, 0xe8, 0xe9, 0xea, 0xf2, 0xf3, 0xf4, 0xf5, 0xf6, 0xf7, 0xf8, 0xf9, 0xfa,
];

/// Codici di Huffman: per ogni simbolo (codice, lunghezza).
List<(int, int)> _codici(List<int> bits, List<int> valori) {
  final out = List<(int, int)>.filled(256, (0, 0));
  var codice = 0, k = 0;
  for (var l = 1; l <= 16; l++) {
    for (var i = 0; i < bits[l - 1]; i++) {
      out[valori[k++]] = (codice, l);
      codice++;
    }
    codice <<= 1;
  }
  return out;
}

class _Bit {
  final BytesBuilder out = BytesBuilder(copy: false);
  int _acc = 0, _n = 0;

  void scrivi(int codice, int lunghezza) {
    for (var i = lunghezza - 1; i >= 0; i--) {
      _acc = (_acc << 1) | ((codice >> i) & 1);
      _n++;
      if (_n == 8) {
        out.addByte(_acc);
        if (_acc == 0xFF) out.addByte(0);
        _acc = 0;
        _n = 0;
      }
    }
  }

  void chiudi() {
    if (_n > 0) scrivi((1 << (8 - _n)) - 1, 8 - _n);
  }
}

final _coseni = List<double>.generate(64, (i) {
  final x = i ~/ 8, u = i % 8;
  return math.cos((2 * x + 1) * u * math.pi / 16);
});

List<int> _tabellaQ(List<int> base, int qualita) {
  final q = qualita.clamp(1, 100);
  final s = q < 50 ? 5000 ~/ q : 200 - q * 2;
  return [for (final v in base) ((v * s + 50) ~/ 100).clamp(1, 255)];
}

/// Codifica pixel RGB (3 canali) o grigi (1 canale) in JPEG. Colore con sottocampionamento 4:2:0.
Uint8List codificaJpeg(int w, int h, Uint8List px, int canali, {int qualita = 75}) {
  final grigio = canali == 1;
  final qY = _tabellaQ(_qLum, qualita), qC = _tabellaQ(_qCrom, qualita);
  final dcY = _codici(bitsDcLum, valDc), acY = _codici(bitsAcLum, valAcLum);
  final dcC = _codici(bitsDcCrom, valDc), acC = _codici(bitsAcCrom, valAcCrom);
  final out = BytesBuilder(copy: false);
  void parola(int v) => out.add([(v >> 8) & 0xFF, v & 0xFF]);
  out.add([0xFF, 0xD8]);
  // APP0 JFIF
  out.add([0xFF, 0xE0]);
  parola(16);
  out.add([0x4A, 0x46, 0x49, 0x46, 0, 1, 1, 0, 0, 1, 0, 1, 0, 0]);
  // tabelle di quantizzazione (in ordine a zigzag)
  out.add([0xFF, 0xDB]);
  parola(grigio ? 67 : 132);
  out.addByte(0);
  out.add([for (final z in _zigzag) qY[z]]);
  if (!grigio) {
    out.addByte(1);
    out.add([for (final z in _zigzag) qC[z]]);
  }
  // SOF0
  out.add([0xFF, 0xC0]);
  parola(grigio ? 11 : 17);
  out.addByte(8);
  parola(h);
  parola(w);
  if (grigio) {
    out.add([1, 1, 0x11, 0]);
  } else {
    out.add([3, 1, 0x22, 0, 2, 0x11, 1, 3, 0x11, 1]);
  }
  // tabelle di Huffman
  void dht(int classe, List<int> bits, List<int> valori) {
    out.add([0xFF, 0xC4]);
    parola(3 + 16 + valori.length);
    out.addByte(classe);
    out.add(bits);
    out.add(valori);
  }

  dht(0x00, bitsDcLum, valDc);
  dht(0x10, bitsAcLum, valAcLum);
  if (!grigio) {
    dht(0x01, bitsDcCrom, valDc);
    dht(0x11, bitsAcCrom, valAcCrom);
  }
  // SOS
  out.add([0xFF, 0xDA]);
  if (grigio) {
    parola(8);
    out.add([1, 1, 0x00, 0, 63, 0]);
  } else {
    parola(12);
    out.add([3, 1, 0x00, 2, 0x11, 3, 0x11, 0, 63, 0]);
  }
  // piani Y, Cb, Cr
  final n = w * h;
  final pY = Float64List(n);
  Float64List? pCb, pCr;
  if (grigio) {
    for (var i = 0; i < n; i++) {
      pY[i] = px[i] - 128.0;
    }
  } else {
    pCb = Float64List(n);
    pCr = Float64List(n);
    for (var i = 0; i < n; i++) {
      final r = px[i * canali].toDouble(), g = px[i * canali + 1].toDouble(), b = px[i * canali + 2].toDouble();
      pY[i] = 0.299 * r + 0.587 * g + 0.114 * b - 128;
      pCb[i] = -0.168736 * r - 0.331264 * g + 0.5 * b;
      pCr[i] = 0.5 * r - 0.418688 * g - 0.081312 * b;
    }
  }
  final bit = _Bit();
  final blocco = Float64List(64), coef = Float64List(64);
  final q = Int32List(64);
  final dcPrec = [0, 0, 0];

  void codificaBlocco(List<int> tq, List<(int, int)> dc, List<(int, int)> ac, int comp) {
    // DCT 2D separabile
    for (var v = 0; v < 8; v++) {
      for (var u = 0; u < 8; u++) {
        var s = 0.0;
        for (var x = 0; x < 8; x++) {
          s += blocco[v * 8 + x] * _coseni[x * 8 + u];
        }
        coef[v * 8 + u] = s;
      }
    }
    for (var u = 0; u < 8; u++) {
      for (var v = 0; v < 8; v++) {
        var s = 0.0;
        for (var y = 0; y < 8; y++) {
          s += coef[y * 8 + u] * _coseni[y * 8 + v];
        }
        final cu = u == 0 ? math.sqrt1_2 : 1.0, cv = v == 0 ? math.sqrt1_2 : 1.0;
        final f = 0.25 * cu * cv * s;
        final i = v * 8 + u;
        q[i] = (f / tq[i]).round();
      }
    }
    int categoria(int v) {
      var a = v.abs(), c = 0;
      while (a > 0) {
        c++;
        a >>= 1;
      }
      return c;
    }

    int valore(int v, int c) => v >= 0 ? v : v + (1 << c) - 1;
    final diff = q[0] - dcPrec[comp];
    dcPrec[comp] = q[0];
    final cd = categoria(diff);
    bit.scrivi(dc[cd].$1, dc[cd].$2);
    if (cd > 0) bit.scrivi(valore(diff, cd), cd);
    var zeri = 0;
    for (var k = 1; k < 64; k++) {
      final v = q[_zigzag[k]];
      if (v == 0) {
        zeri++;
        continue;
      }
      while (zeri > 15) {
        bit.scrivi(ac[0xF0].$1, ac[0xF0].$2);
        zeri -= 16;
      }
      final c = categoria(v);
      final s = (zeri << 4) | c;
      bit.scrivi(ac[s].$1, ac[s].$2);
      bit.scrivi(valore(v, c), c);
      zeri = 0;
    }
    if (zeri > 0) bit.scrivi(ac[0].$1, ac[0].$2);
  }

  void prendi(Float64List piano, int x0, int y0) {
    for (var y = 0; y < 8; y++) {
      final yy = math.min(h - 1, y0 + y);
      for (var x = 0; x < 8; x++) {
        blocco[y * 8 + x] = piano[yy * w + math.min(w - 1, x0 + x)];
      }
    }
  }

  void prendiMedia(Float64List piano, int x0, int y0) {
    for (var y = 0; y < 8; y++) {
      final ya = math.min(h - 1, y0 + y * 2), yb = math.min(h - 1, y0 + y * 2 + 1);
      for (var x = 0; x < 8; x++) {
        final xa = math.min(w - 1, x0 + x * 2), xb = math.min(w - 1, x0 + x * 2 + 1);
        blocco[y * 8 + x] = (piano[ya * w + xa] + piano[ya * w + xb] + piano[yb * w + xa] + piano[yb * w + xb]) / 4;
      }
    }
  }

  if (grigio) {
    for (var y = 0; y < h; y += 8) {
      for (var x = 0; x < w; x += 8) {
        prendi(pY, x, y);
        codificaBlocco(qY, dcY, acY, 0);
      }
    }
  } else {
    for (var y = 0; y < h; y += 16) {
      for (var x = 0; x < w; x += 16) {
        for (final (dx, dy) in const [(0, 0), (8, 0), (0, 8), (8, 8)]) {
          prendi(pY, x + dx, y + dy);
          codificaBlocco(qY, dcY, acY, 0);
        }
        prendiMedia(pCb!, x, y);
        codificaBlocco(qC, dcC, acC, 1);
        prendiMedia(pCr!, x, y);
        codificaBlocco(qC, dcC, acC, 2);
      }
    }
  }
  bit.chiudi();
  out.add(bit.out.toBytes());
  out.add([0xFF, 0xD9]);
  return out.toBytes();
}

/// Riduzione (media sui riquadri) di pixel con [canali] canali alle nuove misure.
Uint8List riduci(Uint8List px, int w, int h, int canali, int nw, int nh) {
  final out = Uint8List(nw * nh * canali);
  final sx = w / nw, sy = h / nh;
  final somma = List<double>.filled(canali, 0);
  for (var y = 0; y < nh; y++) {
    final y0 = (y * sy).floor(), y1 = math.max(y0 + 1, math.min(h, ((y + 1) * sy).ceil()));
    for (var x = 0; x < nw; x++) {
      final x0 = (x * sx).floor(), x1 = math.max(x0 + 1, math.min(w, ((x + 1) * sx).ceil()));
      for (var c = 0; c < canali; c++) {
        somma[c] = 0;
      }
      var k = 0;
      for (var yy = y0; yy < y1; yy++) {
        for (var xx = x0; xx < x1; xx++) {
          final i = (yy * w + xx) * canali;
          for (var c = 0; c < canali; c++) {
            somma[c] += px[i + c];
          }
          k++;
        }
      }
      final o = (y * nw + x) * canali;
      for (var c = 0; c < canali; c++) {
        out[o + c] = (somma[c] / k).round();
      }
    }
  }
  return out;
}
