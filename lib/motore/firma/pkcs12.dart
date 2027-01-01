// ID digitali: file PKCS#12 (.p12/.pfx) e ID creati da Codex; chiavi RSA e certificati X.509.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as h;

import '../cifratura.dart' show Aes;
import 'asn1.dart';
import 'cifrari.dart';

class ChiaveRsa {
  final BigInt n, e, d;
  final BigInt? p, q;
  ChiaveRsa(this.n, this.e, this.d, {this.p, this.q});
  int get byte => (n.bitLength + 7) ~/ 8;

  /// Firma PKCS#1 v1.5 dell'impronta SHA-256.
  Uint8List firmaSha256(List<int> impronta) {
    final info = seq([seq([oid('2.16.840.1.101.3.4.2.1'), nullo()]), ottetti(impronta)]);
    final k = byte;
    final em = Uint8List(k);
    em[0] = 0;
    em[1] = 1;
    for (var i = 2; i < k - info.length - 1; i++) {
      em[i] = 0xFF;
    }
    em[k - info.length - 1] = 0;
    em.setRange(k - info.length, k, info);
    final s = bytesABig(em).modPow(d, n);
    return bigABytes(s, k);
  }
}

class Certificato {
  final Uint8List der;
  late final Asn1 _tbs;
  Certificato(this.der) {
    _tbs = asn1(der)[0];
  }

  List<Asn1> get _c => _tbs.figli;
  int get _o => _c[0].eContesto(0) ? 1 : 0;
  BigInt get seriale => _c[_o].intero_;
  Asn1 get emittente => _c[_o + 2];
  Asn1 get soggetto => _c[_o + 4];
  String get nomeSoggetto => attributoNome(soggetto, 'CN') ?? nomeDistinto(soggetto);
  String get nomeEmittente => attributoNome(emittente, 'CN') ?? nomeDistinto(emittente);
  String get soggettoCompleto => nomeDistinto(soggetto);
  String? get email => attributoNome(soggetto, 'E');
  DateTime? get validoDal => leggiTempo(_c[_o + 3][0]);
  DateTime? get validoAl => leggiTempo(_c[_o + 3][1]);
  bool get autofirmato => _confronta(emittente.intero, soggetto.intero);
  String get impronta => h.sha256.convert(der).toString().toUpperCase();

  /// Chiave pubblica RSA (n, e).
  (BigInt, BigInt)? get chiavePubblica {
    final spki = _c[_o + 5];
    if (spki[0][0].oid != '1.2.840.113549.1.1.1') return null;
    final b = spki[1].valore.sublist(1);
    final k = asn1(Uint8List.fromList(b));
    return (k[0].positivo, k[1].positivo);
  }

  static bool _confronta(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

class IdDigitale {
  final ChiaveRsa chiave;
  final Certificato certificato;
  final List<Certificato> catena;
  IdDigitale(this.chiave, this.certificato, [this.catena = const []]);
}

class PasswordP12Errata implements Exception {
  @override
  String toString() => 'Password dell\'ID digitale errata';
}

ChiaveRsa _chiavePrivata(Uint8List pkcs8) {
  var a = asn1(pkcs8);
  // PrivateKeyInfo → RSAPrivateKey
  if (a.figli.length >= 3 && a[1].tag == 0x30) a = asn1(Uint8List.fromList(a[2].valore));
  final f = a.figli;
  return ChiaveRsa(f[1].positivo, f[2].positivo, f[3].positivo, p: f[4].positivo, q: f[5].positivo);
}

Uint8List _decifraPbe(Asn1 algoritmo, List<int> dati, String password) {
  final id = algoritmo[0].oid;
  if (id == '1.2.840.113549.1.5.13') {
    // PBES2
    final par = algoritmo[1];
    final kdf = par[0], schema = par[1];
    final kp = kdf[1];
    final sale = kp[0].valore;
    final iter = kp[1].piccolo;
    var prf = h.sha1 as h.Hash;
    var lung = 0;
    for (final x in kp.figli.skip(2)) {
      if (x.tag == 0x02) lung = x.piccolo;
      if (x.tag == 0x30) {
        final o = x[0].oid;
        prf = switch (o) { '1.2.840.113549.2.9' => h.sha256, '1.2.840.113549.2.10' => h.sha384, '1.2.840.113549.2.11' => h.sha512, _ => h.sha1 };
      }
    }
    final cifrario = schema[0].oid;
    final iv = schema[1].valore;
    final pw = utf8.encode(password);
    switch (cifrario) {
      case '2.16.840.1.101.3.4.1.42': // AES-256-CBC
      case '2.16.840.1.101.3.4.1.22':
      case '2.16.840.1.101.3.4.1.2':
        final n = cifrario.endsWith('42') ? 32 : (cifrario.endsWith('22') ? 24 : 16);
        final k = pbkdf2(pw, sale, iter, lung > 0 ? lung : n, algoritmo: prf);
        return Aes(k).decifraCbc(dati, iv);
      case '1.2.840.113549.3.7': // DES-EDE3-CBC
        final k = pbkdf2(pw, sale, iter, 24, algoritmo: prf);
        final t = TripleDes(k);
        return decifraCbc(t.decifra, 8, iv, dati);
    }
    throw UnsupportedError('Cifratura dell\'ID digitale non supportata ($cifrario)');
  }
  // PKCS#12 PBE (con SHA-1)
  final par = algoritmo[1];
  final sale = par[0].valore;
  final iter = par[1].piccolo;
  switch (id) {
    case '1.2.840.113549.1.12.1.3': // 3DES a 3 chiavi
    case '1.2.840.113549.1.12.1.4': // 3DES a 2 chiavi
      final k = kdfPkcs12(password, sale, iter, 1, 24);
      final iv = kdfPkcs12(password, sale, iter, 2, 8);
      final t = TripleDes(id.endsWith('.4') ? [...k.sublist(0, 16), ...k.sublist(0, 8)] : k);
      return decifraCbc(t.decifra, 8, iv, dati);
    case '1.2.840.113549.1.12.1.6': // RC2 a 40 bit
    case '1.2.840.113549.1.12.1.5': // RC2 a 128 bit
      final n = id.endsWith('.6') ? 5 : 16;
      final k = kdfPkcs12(password, sale, iter, 1, n);
      final iv = kdfPkcs12(password, sale, iter, 2, 8);
      final r = Rc2(k, n * 8);
      return decifraCbc(r.decifra, 8, iv, dati);
  }
  throw UnsupportedError('Cifratura dell\'ID digitale non supportata ($id)');
}

Uint8List _ottetti(Asn1 a) => a.costruito ? Uint8List.fromList([for (final x in a.figli) ..._ottetti(x)]) : Uint8List.fromList(a.valore);

/// Legge un file .p12/.pfx. Lancia [PasswordP12Errata] se la password non va.
IdDigitale leggiPkcs12(Uint8List dati, String password) {
  final pfx = asn1(dati);
  final auth = pfx[1];
  final contenuto = asn1(_ottetti(auth[1][0])); // AuthenticatedSafe (OCTET STRING → SEQUENCE)
  final chiavi = <(Uint8List?, ChiaveRsa)>[];
  final certificati = <(Uint8List?, Certificato)>[];
  void borse(Asn1 safe) {
    for (final b in safe.figli) {
      final tipo = b[0].oid;
      final v = b[1][0];
      Uint8List? idLocale;
      if (b.figli.length > 2) {
        for (final at in b[2].figli) {
          if (at[0].oid == '1.2.840.113549.1.9.21') idLocale = Uint8List.fromList(at[1][0].valore);
        }
      }
      switch (tipo) {
        case '1.2.840.113549.1.12.10.1.2': // chiave cifrata
          final alg = v[0];
          try {
            final chiaro = _decifraPbe(alg, v[1].valore, password);
            chiavi.add((idLocale, _chiavePrivata(chiaro)));
          } on UnsupportedError {
            rethrow;
          } catch (_) {
            throw PasswordP12Errata();
          }
        case '1.2.840.113549.1.12.10.1.1': // chiave in chiaro
          chiavi.add((idLocale, _chiavePrivata(Uint8List.fromList(v.intero))));
        case '1.2.840.113549.1.12.10.1.3': // certificato
          if (v[0].oid == '1.2.840.113549.1.9.22.1') certificati.add((idLocale, Certificato(Uint8List.fromList(v[1][0].valore))));
      }
    }
  }

  for (final ci in contenuto.figli) {
    final tipo = ci[0].oid;
    if (tipo == '1.2.840.113549.1.7.1') {
      borse(asn1(_ottetti(ci[1][0])));
    } else if (tipo == '1.2.840.113549.1.7.6') {
      // EncryptedData
      final ed = ci[1][0];
      final eci = ed[1];
      final alg = eci[1];
      // il contenuto cifrato è [0] IMPLICIT OCTET STRING (a volte spezzato in più pezzi)
      final c = eci[2];
      final byte = c.costruito ? [for (final x in c.figli) ...x.valore] : c.valore;
      Uint8List chiaro;
      try {
        chiaro = _decifraPbe(alg, byte, password);
        borse(asn1(chiaro));
      } on UnsupportedError {
        rethrow;
      } on PasswordP12Errata {
        rethrow;
      } catch (_) {
        throw PasswordP12Errata();
      }
    }
  }
  if (chiavi.isEmpty || certificati.isEmpty) throw PasswordP12Errata();
  final (idChiave, chiave) = chiavi.first;
  // il certificato della chiave: stesso localKeyId, oppure stesso modulo RSA
  var cert = certificati.first.$2;
  for (final (id, c) in certificati) {
    if (id != null && idChiave != null && Certificato._confronta(id, idChiave)) cert = c;
    if (c.chiavePubblica?.$1 == chiave.n) cert = c;
  }
  if (cert.chiavePubblica?.$1 != chiave.n) throw PasswordP12Errata();
  return IdDigitale(chiave, cert, [for (final (_, c) in certificati) if (!identical(c, cert)) c]);
}

// ---------------------------------------------------------------------------
// ID digitale creato da Codex (certificato autofirmato, come «Crea ID digitale» di Acrobat)

BigInt _casuale(int bit, math.Random r) {
  var v = BigInt.zero;
  for (var i = 0; i < bit; i += 32) {
    v = (v << 32) | BigInt.from(r.nextInt(1 << 32));
  }
  return v & ((BigInt.one << bit) - BigInt.one);
}

bool _primo(BigInt n, math.Random r) {
  if (n < BigInt.two) return false;
  for (final p in const [2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53, 59, 61, 67, 71, 73, 79, 83, 89, 97]) {
    if (n == BigInt.from(p)) return true;
    if (n % BigInt.from(p) == BigInt.zero) return false;
  }
  var d = n - BigInt.one;
  var s = 0;
  while (d.isEven) {
    d >>= 1;
    s++;
  }
  for (var k = 0; k < 24; k++) {
    final a = BigInt.two + _casuale(n.bitLength - 2, r) % (n - BigInt.from(4));
    var x = a.modPow(d, n);
    if (x == BigInt.one || x == n - BigInt.one) continue;
    var composto = true;
    for (var i = 1; i < s; i++) {
      x = x.modPow(BigInt.two, n);
      if (x == n - BigInt.one) {
        composto = false;
        break;
      }
    }
    if (composto) return false;
  }
  return true;
}

BigInt _generaPrimo(int bit, math.Random r) {
  while (true) {
    var c = _casuale(bit, r) | (BigInt.one << (bit - 1)) | (BigInt.one << (bit - 2)) | BigInt.one;
    for (var i = 0; i < 2000; i++, c += BigInt.two) {
      if (_primo(c, r)) return c;
    }
  }
}

/// Nuovo ID digitale RSA 2048 con certificato autofirmato valido [anni] anni.
IdDigitale creaIdDigitale({required String nome, String? organizzazione, String? email, String paese = 'IT', int anni = 5}) {
  final r = math.Random.secure();
  final e = BigInt.from(65537);
  late BigInt p, q, n, d;
  while (true) {
    p = _generaPrimo(1024, r);
    q = _generaPrimo(1024, r);
    if (p == q) continue;
    n = p * q;
    final phi = (p - BigInt.one) * (q - BigInt.one);
    if (phi.gcd(e) != BigInt.one || n.bitLength != 2048) continue;
    d = e.modInverse(phi);
    break;
  }
  final chiave = ChiaveRsa(n, e, d, p: p, q: q);
  Uint8List attr(String o, String v, {bool stampa = false}) => insieme([seq([oid(o), stampa ? stampabile(v) : utf8Asn1(v)])]);
  final nomeDn = seq([
    attr('2.5.4.6', paese, stampa: true),
    if (organizzazione != null && organizzazione.isNotEmpty) attr('2.5.4.10', organizzazione),
    attr('2.5.4.3', nome),
    if (email != null && email.isNotEmpty) insieme([seq([oid('1.2.840.113549.1.9.1'), der(0x16, ascii.encode(email))])]),
  ]);
  final ora = DateTime.now().toUtc();
  final spki = seq([seq([oid('1.2.840.113549.1.1.1'), nullo()]), bit(seq([intero(n), intero(e)]))]);
  final algo = seq([oid('1.2.840.113549.1.1.11'), nullo()]);
  // estensioni: uso della chiave per firma e non ripudio, protezione dei documenti
  final estensioni = contesto(3, seq([
    seq([oid('2.5.29.15'), der(0x01, [0xFF]), ottetti(bit([0xC0]))]),
    seq([oid('2.5.29.37'), ottetti(seq([oid('1.3.6.1.5.5.7.3.4'), oid('1.3.6.1.4.1.311.10.3.12')]))]),
  ]));
  final tbs = seq([
    contesto(0, interoPiccolo(2)),
    intero(_casuale(63, r) + BigInt.one),
    algo,
    nomeDn,
    seq([tempo(ora.subtract(const Duration(minutes: 5))), tempo(DateTime.utc(ora.year + anni, ora.month, ora.day))]),
    nomeDn,
    spki,
    estensioni,
  ]);
  final firma = chiave.firmaSha256(h.sha256.convert(tbs).bytes);
  final cert = seq([tbs, algo, bit(firma)]);
  return IdDigitale(chiave, Certificato(cert));
}

/// Salvataggio dell'ID creato da Codex: chiave cifrata con AES-256 e PBKDF2 (come PKCS#8), certificato in chiaro.
Map<String, dynamic> esportaId(IdDigitale id, String password) {
  final r = math.Random.secure();
  final sale = List<int>.generate(16, (_) => r.nextInt(256));
  final iv = List<int>.generate(16, (_) => r.nextInt(256));
  final k = pbkdf2(utf8.encode(password), sale, 100000, 32);
  final c = id.chiave;
  final chiaro = utf8.encode(jsonEncode({'n': c.n.toRadixString(16), 'e': c.e.toRadixString(16), 'd': c.d.toRadixString(16)}));
  return {
    'certificato': base64Encode(id.certificato.der),
    'sale': base64Encode(sale),
    'iv': base64Encode(iv),
    'chiave': base64Encode(Aes(k).cifraCbc(chiaro, iv)),
    'nome': id.certificato.nomeSoggetto,
    if (id.catena.isNotEmpty) 'catena': [for (final c in id.catena) base64Encode(c.der)],
  };
}

IdDigitale importaId(Map<String, dynamic> j, String password) {
  final k = pbkdf2(utf8.encode(password), base64Decode(j['sale'] as String), 100000, 32);
  final chiaro = Aes(k).decifraCbc(base64Decode(j['chiave'] as String), base64Decode(j['iv'] as String));
  Map<String, dynamic> v;
  try {
    v = jsonDecode(utf8.decode(chiaro)) as Map<String, dynamic>;
  } catch (_) {
    throw PasswordP12Errata();
  }
  BigInt b(String x) => BigInt.parse(v[x] as String, radix: 16);
  return IdDigitale(ChiaveRsa(b('n'), b('e'), b('d')), Certificato(base64Decode(j['certificato'] as String)),
      [for (final c in (j['catena'] as List? ?? const [])) Certificato(base64Decode(c as String))]);
}
