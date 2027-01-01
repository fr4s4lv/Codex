// ASN.1 DER: lettura e scrittura (certificati X.509, PKCS#12, CMS).

import 'dart:convert';
import 'dart:typed_data';

class Asn1 {
  final int tag;
  final Uint8List valore;

  /// Byte completi dell'elemento (intestazione compresa), per calcolare le impronte.
  final Uint8List intero;
  Asn1(this.tag, this.valore, this.intero);

  bool get costruito => (tag & 0x20) != 0;
  int get classe => tag >> 6;
  int get numero => tag & 0x1F;

  List<Asn1> get figli {
    final out = <Asn1>[];
    var p = 0;
    while (p < valore.length) {
      final (e, n) = leggiAsn1(valore, p);
      out.add(e);
      p = n;
    }
    return out;
  }

  Asn1 operator [](int i) => figli[i];

  BigInt get intero_ {
    var v = BigInt.zero;
    for (final b in valore) {
      v = (v << 8) | BigInt.from(b);
    }
    if (valore.isNotEmpty && (valore[0] & 0x80) != 0) v -= BigInt.one << (8 * valore.length);
    return v;
  }

  BigInt get positivo {
    var v = BigInt.zero;
    for (final b in valore) {
      v = (v << 8) | BigInt.from(b);
    }
    return v;
  }

  int get piccolo => intero_.toInt();

  String get oid {
    final b = valore;
    if (b.isEmpty) return '';
    final parti = <int>[b[0] ~/ 40, b[0] % 40];
    var v = 0;
    for (var i = 1; i < b.length; i++) {
      v = (v << 7) | (b[i] & 0x7F);
      if ((b[i] & 0x80) == 0) {
        parti.add(v);
        v = 0;
      }
    }
    return parti.join('.');
  }

  String get testo {
    switch (tag) {
      case 0x1E: // BMPString
        return String.fromCharCodes([for (var i = 0; i + 1 < valore.length; i += 2) (valore[i] << 8) | valore[i + 1]]);
      case 0x0C: // UTF8
        return utf8.decode(valore, allowMalformed: true);
      default:
        return latin1.decode(valore);
    }
  }

  /// Contenuto di [n] implicito o esplicito.
  bool eContesto(int n) => classe == 2 && numero == n;
}

(Asn1, int) leggiAsn1(Uint8List d, [int p = 0]) {
  final inizio = p;
  final tag = d[p++];
  var l = d[p++];
  if (l & 0x80 != 0) {
    final n = l & 0x7F;
    if (n == 0) {
      // lunghezza indefinita (BER): si cerca la fine 00 00 tra i figli
      var q = p;
      while (q + 1 < d.length && !(d[q] == 0 && d[q + 1] == 0)) {
        final (_, nq) = leggiAsn1(d, q);
        q = nq;
      }
      return (Asn1(tag, Uint8List.sublistView(d, p, q), Uint8List.sublistView(d, inizio, q + 2)), q + 2);
    }
    l = 0;
    for (var i = 0; i < n; i++) {
      l = (l << 8) | d[p++];
    }
  }
  final fine = p + l;
  return (Asn1(tag, Uint8List.sublistView(d, p, fine), Uint8List.sublistView(d, inizio, fine)), fine);
}

Asn1 asn1(Uint8List d) => leggiAsn1(d).$1;

// ---------------------------------------------------------------------------
// Scrittura

Uint8List _lunghezza(int n) {
  if (n < 0x80) return Uint8List.fromList([n]);
  final b = <int>[];
  while (n > 0) {
    b.insert(0, n & 0xFF);
    n >>= 8;
  }
  return Uint8List.fromList([0x80 | b.length, ...b]);
}

Uint8List der(int tag, List<int> valore) => Uint8List.fromList([tag, ..._lunghezza(valore.length), ...valore]);
Uint8List seq(List<Uint8List> e) => der(0x30, [for (final x in e) ...x]);
Uint8List insieme(List<Uint8List> e) {
  // SET OF in DER: elementi ordinati
  final l = List.of(e)..sort((a, b) => _confronta(a, b));
  return der(0x31, [for (final x in l) ...x]);
}

int _confronta(Uint8List a, Uint8List b) {
  for (var i = 0; i < a.length && i < b.length; i++) {
    if (a[i] != b[i]) return a[i] - b[i];
  }
  return a.length - b.length;
}

Uint8List contesto(int n, Uint8List e, {bool costruito = true}) => der(0xA0 | n, e);
Uint8List implicito(int n, List<int> valore, {bool costruito = true}) => der((costruito ? 0xA0 : 0x80) | n, valore);

Uint8List intero(BigInt v) {
  if (v == BigInt.zero) return der(0x02, [0]);
  final b = <int>[];
  var x = v;
  while (x > BigInt.zero) {
    b.insert(0, (x & BigInt.from(0xFF)).toInt());
    x >>= 8;
  }
  if (b[0] & 0x80 != 0) b.insert(0, 0);
  return der(0x02, b);
}

Uint8List interoPiccolo(int v) => intero(BigInt.from(v));

Uint8List oid(String s) {
  final p = s.split('.').map(int.parse).toList();
  final b = <int>[p[0] * 40 + p[1]];
  for (var i = 2; i < p.length; i++) {
    var v = p[i];
    final t = <int>[v & 0x7F];
    v >>= 7;
    while (v > 0) {
      t.insert(0, 0x80 | (v & 0x7F));
      v >>= 7;
    }
    b.addAll(t);
  }
  return der(0x06, b);
}

Uint8List nullo() => Uint8List.fromList([0x05, 0x00]);
Uint8List ottetti(List<int> v) => der(0x04, v);
Uint8List bit(List<int> v) => der(0x03, [0, ...v]);
Uint8List utf8Asn1(String s) => der(0x0C, utf8.encode(s));
Uint8List stampabile(String s) => der(0x13, latin1.encode(s));

Uint8List tempo(DateTime t) {
  final u = t.toUtc();
  String d2(int v) => v.toString().padLeft(2, '0');
  if (u.year >= 2050) return der(0x18, latin1.encode('${u.year}${d2(u.month)}${d2(u.day)}${d2(u.hour)}${d2(u.minute)}${d2(u.second)}Z'));
  return der(0x17, latin1.encode('${d2(u.year % 100)}${d2(u.month)}${d2(u.day)}${d2(u.hour)}${d2(u.minute)}${d2(u.second)}Z'));
}

DateTime? leggiTempo(Asn1 a) {
  final s = latin1.decode(a.valore);
  final m = RegExp(r'^(\d{2,4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})?').firstMatch(s);
  if (m == null) return null;
  var y = int.parse(m.group(1)!);
  if (m.group(1)!.length == 2) y += y < 50 ? 2000 : 1900;
  return DateTime.utc(y, int.parse(m.group(2)!), int.parse(m.group(3)!), int.parse(m.group(4)!), int.parse(m.group(5)!), int.parse(m.group(6) ?? '0'));
}

const oidNomi = {
  '2.5.4.3': 'CN',
  '2.5.4.6': 'C',
  '2.5.4.7': 'L',
  '2.5.4.8': 'ST',
  '2.5.4.10': 'O',
  '2.5.4.11': 'OU',
  '2.5.4.5': 'SERIALNUMBER',
  '2.5.4.4': 'SN',
  '2.5.4.42': 'GN',
  '1.2.840.113549.1.9.1': 'E',
  '2.5.4.97': 'OI',
};

/// Nome distinto leggibile (CN=…, O=…).
String nomeDistinto(Asn1 nome) {
  final parti = <String>[];
  for (final rdn in nome.figli) {
    for (final atv in rdn.figli) {
      final f = atv.figli;
      if (f.length < 2) continue;
      parti.add('${oidNomi[f[0].oid] ?? f[0].oid}=${f[1].testo}');
    }
  }
  return parti.join(', ');
}

String? attributoNome(Asn1 nome, String chiave) {
  for (final rdn in nome.figli) {
    for (final atv in rdn.figli) {
      final f = atv.figli;
      if (f.length >= 2 && (oidNomi[f[0].oid] ?? f[0].oid) == chiave) return f[1].testo;
    }
  }
  return null;
}

Uint8List bigABytes(BigInt v, int lunghezza) {
  final b = Uint8List(lunghezza);
  var x = v;
  for (var i = lunghezza - 1; i >= 0; i--) {
    b[i] = (x & BigInt.from(0xFF)).toInt();
    x >>= 8;
  }
  return b;
}

BigInt bytesABig(List<int> b) {
  var v = BigInt.zero;
  for (final x in b) {
    v = (v << 8) | BigInt.from(x);
  }
  return v;
}
