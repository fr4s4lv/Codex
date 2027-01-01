// Cifrari e derivazioni di chiave dei file PKCS#12 (.p12, .pfx): 3DES, RC2, PBKDF2, KDF PKCS#12.

import 'dart:typed_data';

import 'package:crypto/crypto.dart' as h;

import '../cifratura.dart' show Aes;

// ---------------------------------------------------------------------------
// DES e Triple DES (FIPS 46-3)

const _pc1 = [57, 49, 41, 33, 25, 17, 9, 1, 58, 50, 42, 34, 26, 18, 10, 2, 59, 51, 43, 35, 27, 19, 11, 3, 60, 52, 44, 36, 63, 55, 47, 39, 31, 23, 15, 7, 62, 54, 46, 38, 30, 22, 14, 6, 61, 53, 45, 37, 29, 21, 13, 5, 28, 20, 12, 4];
const _pc2 = [14, 17, 11, 24, 1, 5, 3, 28, 15, 6, 21, 10, 23, 19, 12, 4, 26, 8, 16, 7, 27, 20, 13, 2, 41, 52, 31, 37, 47, 55, 30, 40, 51, 45, 33, 48, 44, 49, 39, 56, 34, 53, 46, 42, 50, 36, 29, 32];
const _spostamenti = [1, 1, 2, 2, 2, 2, 2, 2, 1, 2, 2, 2, 2, 2, 2, 1];
const _ip = [58, 50, 42, 34, 26, 18, 10, 2, 60, 52, 44, 36, 28, 20, 12, 4, 62, 54, 46, 38, 30, 22, 14, 6, 64, 56, 48, 40, 32, 24, 16, 8, 57, 49, 41, 33, 25, 17, 9, 1, 59, 51, 43, 35, 27, 19, 11, 3, 61, 53, 45, 37, 29, 21, 13, 5, 63, 55, 47, 39, 31, 23, 15, 7];
const _fp = [40, 8, 48, 16, 56, 24, 64, 32, 39, 7, 47, 15, 55, 23, 63, 31, 38, 6, 46, 14, 54, 22, 62, 30, 37, 5, 45, 13, 53, 21, 61, 29, 36, 4, 44, 12, 52, 20, 60, 28, 35, 3, 43, 11, 51, 19, 59, 27, 34, 2, 42, 10, 50, 18, 58, 26, 33, 1, 41, 9, 49, 17, 57, 25];
const _e = [32, 1, 2, 3, 4, 5, 4, 5, 6, 7, 8, 9, 8, 9, 10, 11, 12, 13, 12, 13, 14, 15, 16, 17, 16, 17, 18, 19, 20, 21, 20, 21, 22, 23, 24, 25, 24, 25, 26, 27, 28, 29, 28, 29, 30, 31, 32, 1];
const _p = [16, 7, 20, 21, 29, 12, 28, 17, 1, 15, 23, 26, 5, 18, 31, 10, 2, 8, 24, 14, 32, 27, 3, 9, 19, 13, 30, 6, 22, 11, 4, 25];
const _s = [
  [14, 4, 13, 1, 2, 15, 11, 8, 3, 10, 6, 12, 5, 9, 0, 7, 0, 15, 7, 4, 14, 2, 13, 1, 10, 6, 12, 11, 9, 5, 3, 8, 4, 1, 14, 8, 13, 6, 2, 11, 15, 12, 9, 7, 3, 10, 5, 0, 15, 12, 8, 2, 4, 9, 1, 7, 5, 11, 3, 14, 10, 0, 6, 13],
  [15, 1, 8, 14, 6, 11, 3, 4, 9, 7, 2, 13, 12, 0, 5, 10, 3, 13, 4, 7, 15, 2, 8, 14, 12, 0, 1, 10, 6, 9, 11, 5, 0, 14, 7, 11, 10, 4, 13, 1, 5, 8, 12, 6, 9, 3, 2, 15, 13, 8, 10, 1, 3, 15, 4, 2, 11, 6, 7, 12, 0, 5, 14, 9],
  [10, 0, 9, 14, 6, 3, 15, 5, 1, 13, 12, 7, 11, 4, 2, 8, 13, 7, 0, 9, 3, 4, 6, 10, 2, 8, 5, 14, 12, 11, 15, 1, 13, 6, 4, 9, 8, 15, 3, 0, 11, 1, 2, 12, 5, 10, 14, 7, 1, 10, 13, 0, 6, 9, 8, 7, 4, 15, 14, 3, 11, 5, 2, 12],
  [7, 13, 14, 3, 0, 6, 9, 10, 1, 2, 8, 5, 11, 12, 4, 15, 13, 8, 11, 5, 6, 15, 0, 3, 4, 7, 2, 12, 1, 10, 14, 9, 10, 6, 9, 0, 12, 11, 7, 13, 15, 1, 3, 14, 5, 2, 8, 4, 3, 15, 0, 6, 10, 1, 13, 8, 9, 4, 5, 11, 12, 7, 2, 14],
  [2, 12, 4, 1, 7, 10, 11, 6, 8, 5, 3, 15, 13, 0, 14, 9, 14, 11, 2, 12, 4, 7, 13, 1, 5, 0, 15, 10, 3, 9, 8, 6, 4, 2, 1, 11, 10, 13, 7, 8, 15, 9, 12, 5, 6, 3, 0, 14, 11, 8, 12, 7, 1, 14, 2, 13, 6, 15, 0, 9, 10, 4, 5, 3],
  [12, 1, 10, 15, 9, 2, 6, 8, 0, 13, 3, 4, 14, 7, 5, 11, 10, 15, 4, 2, 7, 12, 9, 5, 6, 1, 13, 14, 0, 11, 3, 8, 9, 14, 15, 5, 2, 8, 12, 3, 7, 0, 4, 10, 1, 13, 11, 6, 4, 3, 2, 12, 9, 5, 15, 10, 11, 14, 1, 7, 6, 0, 8, 13],
  [4, 11, 2, 14, 15, 0, 8, 13, 3, 12, 9, 7, 5, 10, 6, 1, 13, 0, 11, 7, 4, 9, 1, 10, 14, 3, 5, 12, 2, 15, 8, 6, 1, 4, 11, 13, 12, 3, 7, 14, 10, 15, 6, 8, 0, 5, 9, 2, 6, 11, 13, 8, 1, 4, 10, 7, 9, 5, 0, 15, 14, 2, 3, 12],
  [13, 2, 8, 4, 6, 15, 11, 1, 10, 9, 3, 14, 5, 0, 12, 7, 1, 15, 13, 8, 10, 3, 7, 4, 12, 5, 6, 11, 0, 14, 9, 2, 7, 11, 4, 1, 9, 12, 14, 2, 0, 6, 10, 13, 15, 3, 5, 8, 2, 1, 14, 7, 4, 10, 8, 13, 15, 12, 9, 0, 3, 5, 6, 11],
];

List<int> _bit(List<int> byte) => [for (final b in byte) for (var i = 7; i >= 0; i--) (b >> i) & 1];
List<int> _byte(List<int> bit) => [for (var i = 0; i < bit.length; i += 8) bit.sublist(i, i + 8).fold(0, (a, b) => (a << 1) | b)];
List<int> _perm(List<int> v, List<int> t) => [for (final i in t) v[i - 1]];

class Des {
  final List<List<int>> _sotto;
  Des(List<int> chiave) : _sotto = _chiavi(chiave);

  static List<List<int>> _chiavi(List<int> k) {
    final b = _perm(_bit(k), _pc1);
    var c = b.sublist(0, 28), d = b.sublist(28);
    final out = <List<int>>[];
    for (final s in _spostamenti) {
      c = [...c.sublist(s), ...c.sublist(0, s)];
      d = [...d.sublist(s), ...d.sublist(0, s)];
      out.add(_perm([...c, ...d], _pc2));
    }
    return out;
  }

  List<int> _f(List<int> r, List<int> k) {
    final x = _perm(r, _e);
    for (var i = 0; i < 48; i++) {
      x[i] ^= k[i];
    }
    final o = <int>[];
    for (var i = 0; i < 8; i++) {
      final b = x.sublist(6 * i, 6 * i + 6);
      final riga = (b[0] << 1) | b[5];
      final col = (b[1] << 3) | (b[2] << 2) | (b[3] << 1) | b[4];
      final v = _s[i][riga * 16 + col];
      o.addAll([(v >> 3) & 1, (v >> 2) & 1, (v >> 1) & 1, v & 1]);
    }
    return _perm(o, _p);
  }

  List<int> blocco(List<int> dati, {bool decifra = false}) {
    final b = _perm(_bit(dati), _ip);
    var l = b.sublist(0, 32), r = b.sublist(32);
    for (var i = 0; i < 16; i++) {
      final k = _sotto[decifra ? 15 - i : i];
      final f = _f(r, k);
      final nr = [for (var j = 0; j < 32; j++) l[j] ^ f[j]];
      l = r;
      r = nr;
    }
    return _byte(_perm([...r, ...l], _fp));
  }
}

class TripleDes {
  final Des a, b, c;
  TripleDes(List<int> k)
      : a = Des(k.sublist(0, 8)),
        b = Des(k.sublist(8, 16)),
        c = Des(k.length >= 24 ? k.sublist(16, 24) : k.sublist(0, 8));
  List<int> decifra(List<int> x) => a.blocco(b.blocco(c.blocco(x, decifra: true)), decifra: true);
  List<int> cifra(List<int> x) => c.blocco(b.blocco(a.blocco(x), decifra: true));
}

// ---------------------------------------------------------------------------
// RC2 (RFC 2268)

const _pitable = [
  0xd9, 0x78, 0xf9, 0xc4, 0x19, 0xdd, 0xb5, 0xed, 0x28, 0xe9, 0xfd, 0x79, 0x4a, 0xa0, 0xd8, 0x9d, 0xc6, 0x7e, 0x37, 0x83, 0x2b, 0x76, 0x53, 0x8e, 0x62, 0x4c, 0x64, 0x88, 0x44, 0x8b, 0xfb, 0xa2,
  0x17, 0x9a, 0x59, 0xf5, 0x87, 0xb3, 0x4f, 0x13, 0x61, 0x45, 0x6d, 0x8d, 0x09, 0x81, 0x7d, 0x32, 0xbd, 0x8f, 0x40, 0xeb, 0x86, 0xb7, 0x7b, 0x0b, 0xf0, 0x95, 0x21, 0x22, 0x5c, 0x6b, 0x4e, 0x82,
  0x54, 0xd6, 0x65, 0x93, 0xce, 0x60, 0xb2, 0x1c, 0x73, 0x56, 0xc0, 0x14, 0xa7, 0x8c, 0xf1, 0xdc, 0x12, 0x75, 0xca, 0x1f, 0x3b, 0xbe, 0xe4, 0xd1, 0x42, 0x3d, 0xd4, 0x30, 0xa3, 0x3c, 0xb6, 0x26,
  0x6f, 0xbf, 0x0e, 0xda, 0x46, 0x69, 0x07, 0x57, 0x27, 0xf2, 0x1d, 0x9b, 0xbc, 0x94, 0x43, 0x03, 0xf8, 0x11, 0xc7, 0xf6, 0x90, 0xef, 0x3e, 0xe7, 0x06, 0xc3, 0xd5, 0x2f, 0xc8, 0x66, 0x1e, 0xd7,
  0x08, 0xe8, 0xea, 0xde, 0x80, 0x52, 0xee, 0xf7, 0x84, 0xaa, 0x72, 0xac, 0x35, 0x4d, 0x6a, 0x2a, 0x96, 0x1a, 0xd2, 0x71, 0x5a, 0x15, 0x49, 0x74, 0x4b, 0x9f, 0xd0, 0x5e, 0x04, 0x18, 0xa4, 0xec,
  0xc2, 0xe0, 0x41, 0x6e, 0x0f, 0x51, 0xcb, 0xcc, 0x24, 0x91, 0xaf, 0x50, 0xa1, 0xf4, 0x70, 0x39, 0x99, 0x7c, 0x3a, 0x85, 0x23, 0xb8, 0xb4, 0x7a, 0xfc, 0x02, 0x36, 0x5b, 0x25, 0x55, 0x97, 0x31,
  0x2d, 0x5d, 0xfa, 0x98, 0xe3, 0x8a, 0x92, 0xae, 0x05, 0xdf, 0x29, 0x10, 0x67, 0x6c, 0xba, 0xc9, 0xd3, 0x00, 0xe6, 0xcf, 0xe1, 0x9e, 0xa8, 0x2c, 0x63, 0x16, 0x01, 0x3f, 0x58, 0xe2, 0x89, 0xa9,
  0x0d, 0x38, 0x34, 0x1b, 0xab, 0x33, 0xff, 0xb0, 0xbb, 0x48, 0x0c, 0x5f, 0xb9, 0xb1, 0xcd, 0x2e, 0xc5, 0xf3, 0xdb, 0x47, 0xe5, 0xa5, 0x9c, 0x77, 0x0a, 0xa6, 0x20, 0x68, 0xfe, 0x7f, 0xc1, 0xad,
];

class Rc2 {
  final List<int> k = List.filled(64, 0);
  Rc2(List<int> chiave, int bitEffettivi) {
    final l = List<int>.filled(128, 0);
    for (var i = 0; i < chiave.length; i++) {
      l[i] = chiave[i];
    }
    final t = chiave.length;
    for (var i = t; i < 128; i++) {
      l[i] = _pitable[(l[i - 1] + l[i - t]) & 0xFF];
    }
    final t8 = (bitEffettivi + 7) >> 3;
    final tm = 0xFF >> (8 * t8 - bitEffettivi);
    l[128 - t8] = _pitable[l[128 - t8] & tm];
    for (var i = 127 - t8; i >= 0; i--) {
      l[i] = _pitable[l[i + 1] ^ l[i + t8]];
    }
    for (var i = 0; i < 64; i++) {
      k[i] = l[2 * i] | (l[2 * i + 1] << 8);
    }
  }

  List<int> decifra(List<int> b) {
    final r = [for (var i = 0; i < 4; i++) b[2 * i] | (b[2 * i + 1] << 8)];
    int ror(int x, int s) => ((x >> s) | (x << (16 - s))) & 0xFFFF;
    var j = 63;
    void giro() {
      r[3] = ror(r[3], 5);
      r[3] = (r[3] - k[j--] - (r[2] & r[1]) - ((~r[2]) & r[0])) & 0xFFFF;
      r[2] = ror(r[2], 3);
      r[2] = (r[2] - k[j--] - (r[1] & r[0]) - ((~r[1]) & r[3])) & 0xFFFF;
      r[1] = ror(r[1], 2);
      r[1] = (r[1] - k[j--] - (r[0] & r[3]) - ((~r[0]) & r[2])) & 0xFFFF;
      r[0] = ror(r[0], 1);
      r[0] = (r[0] - k[j--] - (r[3] & r[2]) - ((~r[3]) & r[1])) & 0xFFFF;
    }

    void rimescola() {
      r[3] = (r[3] - k[r[2] & 63]) & 0xFFFF;
      r[2] = (r[2] - k[r[1] & 63]) & 0xFFFF;
      r[1] = (r[1] - k[r[0] & 63]) & 0xFFFF;
      r[0] = (r[0] - k[r[3] & 63]) & 0xFFFF;
    }

    for (var i = 0; i < 5; i++) {
      giro();
    }
    rimescola();
    for (var i = 0; i < 6; i++) {
      giro();
    }
    rimescola();
    for (var i = 0; i < 5; i++) {
      giro();
    }
    return [for (final x in r) ...[x & 0xFF, x >> 8]];
  }
}

// ---------------------------------------------------------------------------
// CBC e derivazioni di chiave

Uint8List decifraCbc(List<int> Function(List<int>) blocco, int lato, List<int> iv, List<int> dati) {
  final out = <int>[];
  var prec = List<int>.of(iv);
  for (var i = 0; i + lato <= dati.length; i += lato) {
    final c = dati.sublist(i, i + lato);
    final p = blocco(c);
    for (var k = 0; k < lato; k++) {
      out.add(p[k] ^ prec[k]);
    }
    prec = c;
  }
  if (out.isNotEmpty) {
    final pad = out.last;
    if (pad >= 1 && pad <= lato && out.length >= pad) out.removeRange(out.length - pad, out.length);
  }
  return Uint8List.fromList(out);
}

Uint8List pbkdf2(List<int> password, List<int> sale, int iterazioni, int lunghezza, {h.Hash algoritmo = h.sha256}) {
  final hmac = h.Hmac(algoritmo, password);
  final out = <int>[];
  var i = 1;
  while (out.length < lunghezza) {
    var u = hmac.convert([...sale, (i >> 24) & 0xFF, (i >> 16) & 0xFF, (i >> 8) & 0xFF, i & 0xFF]).bytes;
    final t = List<int>.of(u);
    for (var k = 1; k < iterazioni; k++) {
      u = hmac.convert(u).bytes;
      for (var j = 0; j < t.length; j++) {
        t[j] ^= u[j];
      }
    }
    out.addAll(t);
    i++;
  }
  return Uint8List.fromList(out.sublist(0, lunghezza));
}

/// KDF di PKCS#12 (RFC 7292, appendice B) con SHA-1. [id]: 1 chiave, 2 IV, 3 MAC.
Uint8List kdfPkcs12(String password, List<int> sale, int iterazioni, int id, int n) {
  const u = 20, v = 64;
  final pw = <int>[for (final c in password.codeUnits) ...[c >> 8, c & 0xFF], 0, 0];
  final d = List<int>.filled(v, id);
  List<int> riempi(List<int> x) => x.isEmpty ? [] : [for (var i = 0; i < v * ((x.length + v - 1) ~/ v); i++) x[i % x.length]];
  final i0 = [...riempi(sale), ...riempi(pw)];
  final out = <int>[];
  var ii = List<int>.of(i0);
  while (out.length < n) {
    var a = h.sha1.convert([...d, ...ii]).bytes;
    for (var k = 1; k < iterazioni; k++) {
      a = h.sha1.convert(a).bytes;
    }
    out.addAll(a);
    final b = [for (var k = 0; k < v; k++) a[k % u]];
    for (var j = 0; j < ii.length; j += v) {
      var riporto = 1;
      for (var k = v - 1; k >= 0; k--) {
        final s = ii[j + k] + b[k] + riporto;
        ii[j + k] = s & 0xFF;
        riporto = s >> 8;
      }
    }
  }
  return Uint8List.fromList(out.sublist(0, n));
}

Uint8List decifraAesCbc(List<int> chiave, List<int> iv, List<int> dati) => Aes(chiave).decifraCbc(dati, iv);
