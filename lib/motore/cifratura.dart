// Cifratura dei PDF: gestore di sicurezza standard (§7.6), revisioni 2–6.
// RC4 40–128 bit, AES-128 (AESV2) e AES-256 (AESV3).

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;

import 'oggetti.dart';

final Uint8List _riempimento = Uint8List.fromList([
  0x28, 0xBF, 0x4E, 0x5E, 0x4E, 0x75, 0x8A, 0x41, 0x64, 0x00, 0x4E, 0x56, 0xFF, 0xFA, 0x01, 0x08, //
  0x2E, 0x2E, 0x00, 0xB6, 0xD0, 0x68, 0x3E, 0x80, 0x2F, 0x0C, 0xA9, 0xFE, 0x64, 0x53, 0x69, 0x7A,
]);

Uint8List md5(List<int> d) => Uint8List.fromList(hash.md5.convert(d).bytes);
Uint8List sha256(List<int> d) => Uint8List.fromList(hash.sha256.convert(d).bytes);
Uint8List sha384(List<int> d) => Uint8List.fromList(hash.sha384.convert(d).bytes);
Uint8List sha512(List<int> d) => Uint8List.fromList(hash.sha512.convert(d).bytes);

Uint8List rc4(List<int> chiave, List<int> dati) {
  final s = List<int>.generate(256, (i) => i);
  var j = 0;
  for (var i = 0; i < 256; i++) {
    j = (j + s[i] + chiave[i % chiave.length]) & 0xFF;
    final t = s[i];
    s[i] = s[j];
    s[j] = t;
  }
  final out = Uint8List(dati.length);
  var i = 0;
  j = 0;
  for (var k = 0; k < dati.length; k++) {
    i = (i + 1) & 0xFF;
    j = (j + s[i]) & 0xFF;
    final t = s[i];
    s[i] = s[j];
    s[j] = t;
    out[k] = dati[k] ^ s[(s[i] + s[j]) & 0xFF];
  }
  return out;
}

// ---------------------------------------------------------------------------
// AES (FIPS-197), chiavi da 128 e 256 bit, modalità CBC.

class Aes {
  static final List<int> _sbox = _creaSbox();
  static final List<int> _inv = _creaInversa(_sbox);

  static List<int> _creaSbox() {
    final s = List<int>.filled(256, 0);
    var p = 1, q = 1;
    do {
      p = p ^ ((p << 1) & 0xFF) ^ ((p & 0x80) != 0 ? 0x1B : 0);
      q ^= q << 1;
      q ^= q << 2;
      q ^= q << 4;
      q &= 0xFF;
      if ((q & 0x80) != 0) q ^= 0x09;
      final x = q ^ _rot(q, 1) ^ _rot(q, 2) ^ _rot(q, 3) ^ _rot(q, 4);
      s[p] = (x ^ 0x63) & 0xFF;
    } while (p != 1);
    s[0] = 0x63;
    return s;
  }

  static int _rot(int x, int n) => ((x << n) | (x >> (8 - n))) & 0xFF;

  static List<int> _creaInversa(List<int> s) {
    final inv = List<int>.filled(256, 0);
    for (var i = 0; i < 256; i++) {
      inv[s[i]] = i;
    }
    return inv;
  }

  static int _xt(int x) => ((x << 1) ^ ((x & 0x80) != 0 ? 0x1B : 0)) & 0xFF;
  static int _mul(int a, int b) {
    var r = 0;
    while (b > 0) {
      if ((b & 1) != 0) r ^= a;
      a = _xt(a);
      b >>= 1;
    }
    return r;
  }

  final List<int> _w;
  final int _giri;

  Aes(List<int> chiave)
      : _giri = chiave.length ~/ 4 + 6,
        _w = _espandi(chiave);

  static List<int> _espandi(List<int> k) {
    final nk = k.length ~/ 4;
    final giri = nk + 6;
    final w = List<int>.filled(16 * (giri + 1), 0);
    for (var i = 0; i < k.length; i++) {
      w[i] = k[i];
    }
    var rcon = 1;
    for (var i = nk; i < 4 * (giri + 1); i++) {
      var t0 = w[4 * i - 4], t1 = w[4 * i - 3], t2 = w[4 * i - 2], t3 = w[4 * i - 1];
      if (i % nk == 0) {
        final tmp = t0;
        t0 = _sbox[t1] ^ rcon;
        t1 = _sbox[t2];
        t2 = _sbox[t3];
        t3 = _sbox[tmp];
        rcon = _xt(rcon);
      } else if (nk > 6 && i % nk == 4) {
        t0 = _sbox[t0];
        t1 = _sbox[t1];
        t2 = _sbox[t2];
        t3 = _sbox[t3];
      }
      w[4 * i] = w[4 * (i - nk)] ^ t0;
      w[4 * i + 1] = w[4 * (i - nk) + 1] ^ t1;
      w[4 * i + 2] = w[4 * (i - nk) + 2] ^ t2;
      w[4 * i + 3] = w[4 * (i - nk) + 3] ^ t3;
    }
    return w;
  }

  void _aggiungi(List<int> s, int giro) {
    for (var i = 0; i < 16; i++) {
      s[i] ^= _w[giro * 16 + i];
    }
  }

  List<int> cifraBlocco(List<int> b) {
    final s = List<int>.of(b);
    _aggiungi(s, 0);
    for (var g = 1; g <= _giri; g++) {
      for (var i = 0; i < 16; i++) {
        s[i] = _sbox[s[i]];
      }
      // shift rows
      var t = s[1];
      s[1] = s[5];
      s[5] = s[9];
      s[9] = s[13];
      s[13] = t;
      t = s[2];
      s[2] = s[10];
      s[10] = t;
      t = s[6];
      s[6] = s[14];
      s[14] = t;
      t = s[15];
      s[15] = s[11];
      s[11] = s[7];
      s[7] = s[3];
      s[3] = t;
      if (g != _giri) {
        for (var c = 0; c < 4; c++) {
          final a0 = s[4 * c], a1 = s[4 * c + 1], a2 = s[4 * c + 2], a3 = s[4 * c + 3];
          s[4 * c] = _xt(a0) ^ _xt(a1) ^ a1 ^ a2 ^ a3;
          s[4 * c + 1] = a0 ^ _xt(a1) ^ _xt(a2) ^ a2 ^ a3;
          s[4 * c + 2] = a0 ^ a1 ^ _xt(a2) ^ _xt(a3) ^ a3;
          s[4 * c + 3] = _xt(a0) ^ a0 ^ a1 ^ a2 ^ _xt(a3);
        }
      }
      _aggiungi(s, g);
    }
    return s;
  }

  List<int> decifraBlocco(List<int> b) {
    final s = List<int>.of(b);
    _aggiungi(s, _giri);
    for (var g = _giri - 1; g >= 0; g--) {
      // shift rows inverso
      var t = s[13];
      s[13] = s[9];
      s[9] = s[5];
      s[5] = s[1];
      s[1] = t;
      t = s[2];
      s[2] = s[10];
      s[10] = t;
      t = s[6];
      s[6] = s[14];
      s[14] = t;
      t = s[3];
      s[3] = s[7];
      s[7] = s[11];
      s[11] = s[15];
      s[15] = t;
      for (var i = 0; i < 16; i++) {
        s[i] = _inv[s[i]];
      }
      _aggiungi(s, g);
      if (g != 0) {
        for (var c = 0; c < 4; c++) {
          final a0 = s[4 * c], a1 = s[4 * c + 1], a2 = s[4 * c + 2], a3 = s[4 * c + 3];
          s[4 * c] = _mul(a0, 14) ^ _mul(a1, 11) ^ _mul(a2, 13) ^ _mul(a3, 9);
          s[4 * c + 1] = _mul(a0, 9) ^ _mul(a1, 14) ^ _mul(a2, 11) ^ _mul(a3, 13);
          s[4 * c + 2] = _mul(a0, 13) ^ _mul(a1, 9) ^ _mul(a2, 14) ^ _mul(a3, 11);
          s[4 * c + 3] = _mul(a0, 11) ^ _mul(a1, 13) ^ _mul(a2, 9) ^ _mul(a3, 14);
        }
      }
    }
    return s;
  }

  Uint8List cifraCbc(List<int> dati, List<int> iv, {bool riempi = true}) {
    final pad = riempi ? 16 - dati.length % 16 : 0;
    final d = [...dati, ...List.filled(pad, pad)];
    final out = Uint8List(d.length);
    var prec = List<int>.of(iv);
    for (var i = 0; i < d.length; i += 16) {
      final blocco = List<int>.generate(16, (k) => d[i + k] ^ prec[k]);
      prec = cifraBlocco(blocco);
      out.setRange(i, i + 16, prec);
    }
    return out;
  }

  Uint8List decifraCbc(List<int> dati, List<int> iv, {bool togliRiempimento = true}) {
    final n = dati.length - dati.length % 16;
    final out = Uint8List(n);
    var prec = List<int>.of(iv);
    for (var i = 0; i < n; i += 16) {
      final blocco = dati.sublist(i, i + 16);
      final p = decifraBlocco(blocco);
      for (var k = 0; k < 16; k++) {
        out[i + k] = p[k] ^ prec[k];
      }
      prec = blocco;
    }
    if (togliRiempimento && n > 0) {
      final pad = out[n - 1];
      if (pad >= 1 && pad <= 16) return Uint8List.sublistView(out, 0, n - pad);
    }
    return out;
  }
}

// ---------------------------------------------------------------------------

enum MetodoCifratura { nessuno, rc4, aesv2, aesv3 }

/// Permessi del documento (§7.6.3.2, tabella 22).
class Permessi {
  final int p;
  const Permessi(this.p);
  bool get stampa => (p & 4) != 0;
  bool get modifica => (p & 8) != 0;
  bool get copia => (p & 16) != 0;
  bool get annotazioni => (p & 32) != 0;
  bool get compilazione => (p & 256) != 0;
  bool get accessibilita => (p & 512) != 0;
  bool get assemblaggio => (p & 1024) != 0;
  bool get stampaAlta => (p & 2048) != 0;
  static const tutti = Permessi(-4);
}

class GestoreSicurezza {
  final Uint8List chiave;
  final MetodoCifratura metodoStream;
  final MetodoCifratura metodoStringhe;
  final bool cifraMetadati;
  final Permessi permessi;

  /// true se è stata usata la password del proprietario (o se non serviva): nessun limite.
  final bool proprietario;
  final PdfDizionario dizionario;

  GestoreSicurezza._(this.chiave, this.metodoStream, this.metodoStringhe, this.cifraMetadati, this.permessi,
      this.proprietario, this.dizionario);

  /// Prova ad aprire la cifratura con la password (vuota se non data). Null se la password è errata.
  static GestoreSicurezza? apri(PdfDizionario enc, Uint8List id0, String password) {
    if (enc.nome('Filter') != 'Standard') {
      throw UnsupportedError('Cifratura non standard (${enc.nome('Filter')}): serve il programma che l\'ha creata.');
    }
    final v = enc['V'].intero ?? 0;
    final r = enc['R'].intero ?? 2;
    final o = _byte(enc['O']);
    final u = _byte(enc['U']);
    final p = enc['P'].intero ?? -4;
    final cifraMeta = enc['EncryptMetadata'].booleano ?? true;
    var mStream = MetodoCifratura.rc4, mStringhe = MetodoCifratura.rc4;
    var lunghezza = (enc['Length'].intero ?? 40) ~/ 8;
    if (v == 1) lunghezza = 5;
    if (v >= 4) {
      final cf = enc['CF'];
      MetodoCifratura metodo(String? nome) {
        if (nome == null || nome == 'Identity') return MetodoCifratura.nessuno;
        final filtro = cf is PdfDizionario ? cf[nome] : null;
        final cfm = filtro is PdfDizionario ? filtro.nome('CFM') : null;
        if (filtro is PdfDizionario && filtro['Length'] is PdfNumero) {
          final l = filtro['Length'].intero!;
          lunghezza = l > 32 ? l ~/ 8 : l;
        }
        switch (cfm) {
          case 'AESV2':
            return MetodoCifratura.aesv2;
          case 'AESV3':
            return MetodoCifratura.aesv3;
          case 'None':
            return MetodoCifratura.nessuno;
          default:
            return MetodoCifratura.rc4;
        }
      }

      mStream = metodo(enc.nome('StmF'));
      mStringhe = metodo(enc.nome('StrF'));
    }
    if (r >= 5) {
      final pw = _pwUtf8(password);
      final oe = _byte(enc['OE']);
      final ue = _byte(enc['UE']);
      // proprietario
      if (o.length >= 48 && u.length >= 48) {
        final h = _hashR6(pw, o.sublist(32, 40), u.sublist(0, 48), r);
        if (_uguali(h, o.sublist(0, 32))) {
          final k = _hashR6(pw, o.sublist(40, 48), u.sublist(0, 48), r);
          final fk = Aes(k).decifraCbc(oe, Uint8List(16), togliRiempimento: false);
          return GestoreSicurezza._(fk, mStream, mStringhe, cifraMeta, Permessi(p), true, enc);
        }
        final hu = _hashR6(pw, u.sublist(32, 40), Uint8List(0), r);
        if (_uguali(hu, u.sublist(0, 32))) {
          final k = _hashR6(pw, u.sublist(40, 48), Uint8List(0), r);
          final fk = Aes(k).decifraCbc(ue, Uint8List(16), togliRiempimento: false);
          return GestoreSicurezza._(fk, mStream, mStringhe, cifraMeta, Permessi(p), false, enc);
        }
      }
      return null;
    }
    final pw = _pwLatino(password);
    // prima come utente
    final ku = _chiaveR4(pw, o, p, id0, r, lunghezza, cifraMeta);
    if (_verificaUtente(ku, u, id0, r)) {
      // se la password vuota è anche quella del proprietario, nessun limite
      final proprietario = _verificaProprietario(pw, o, u, p, id0, r, lunghezza, cifraMeta) != null;
      return GestoreSicurezza._(ku, mStream, mStringhe, cifraMeta, Permessi(p), proprietario, enc);
    }
    final kp = _verificaProprietario(pw, o, u, p, id0, r, lunghezza, cifraMeta);
    if (kp != null) return GestoreSicurezza._(kp, mStream, mStringhe, cifraMeta, Permessi(p), true, enc);
    return null;
  }

  static Uint8List _byte(PdfOggetto? o) => o is PdfStringa ? o.byte : Uint8List(0);

  static Uint8List _pwLatino(String s) {
    final b = <int>[];
    for (final r in s.runes) {
      b.add(r < 256 ? r : (pdfDocInverso[r] ?? 0x3F));
    }
    return Uint8List.fromList(b.length > 32 ? b.sublist(0, 32) : b);
  }

  static Uint8List _pwUtf8(String s) {
    final b = utf8.encode(s);
    return Uint8List.fromList(b.length > 127 ? b.sublist(0, 127) : b);
  }

  static Uint8List _riempi(Uint8List pw) => Uint8List.fromList([...pw, ..._riempimento].sublist(0, 32));

  static Uint8List _chiaveR4(Uint8List pw, Uint8List o, int p, Uint8List id0, int r, int n, bool cifraMeta) {
    final d = <int>[..._riempi(pw), ...o.length >= 32 ? o.sublist(0, 32) : o, p & 0xFF, (p >> 8) & 0xFF, (p >> 16) & 0xFF, (p >> 24) & 0xFF, ...id0];
    if (r >= 4 && !cifraMeta) d.addAll([0xFF, 0xFF, 0xFF, 0xFF]);
    var h = md5(d);
    if (r >= 3) {
      for (var i = 0; i < 50; i++) {
        h = md5(h.sublist(0, n));
      }
    }
    return h.sublist(0, n);
  }

  static bool _verificaUtente(Uint8List k, Uint8List u, Uint8List id0, int r) {
    if (r == 2) return _uguali(rc4(k, _riempimento), u.length >= 32 ? u.sublist(0, 32) : u);
    var x = rc4(k, md5([..._riempimento, ...id0]));
    for (var i = 1; i <= 19; i++) {
      x = rc4(k.map((b) => b ^ i).toList(), x);
    }
    return u.length >= 16 && _uguali(x.sublist(0, 16), u.sublist(0, 16));
  }

  static Uint8List? _verificaProprietario(Uint8List pw, Uint8List o, Uint8List u, int p, Uint8List id0, int r, int n, bool cm) {
    var h = md5(_riempi(pw));
    if (r >= 3) {
      for (var i = 0; i < 50; i++) {
        h = md5(h);
      }
    }
    final k = h.sublist(0, n);
    Uint8List utente;
    if (r == 2) {
      utente = rc4(k, o);
    } else {
      utente = Uint8List.fromList(o);
      for (var i = 19; i >= 0; i--) {
        utente = rc4(k.map((b) => b ^ i).toList(), utente);
      }
    }
    // la password utente ricavata è riempita: la si usa così com'è
    final ku = _chiaveR4Riempita(utente, o, p, id0, r, n, cm);
    return _verificaUtente(ku, u, id0, r) ? ku : null;
  }

  static Uint8List _chiaveR4Riempita(Uint8List riempita, Uint8List o, int p, Uint8List id0, int r, int n, bool cm) {
    final d = <int>[...riempita.sublist(0, 32), ...o.length >= 32 ? o.sublist(0, 32) : o, p & 0xFF, (p >> 8) & 0xFF, (p >> 16) & 0xFF, (p >> 24) & 0xFF, ...id0];
    if (r >= 4 && !cm) d.addAll([0xFF, 0xFF, 0xFF, 0xFF]);
    var h = md5(d);
    if (r >= 3) {
      for (var i = 0; i < 50; i++) {
        h = md5(h.sublist(0, n));
      }
    }
    return h.sublist(0, n);
  }

  /// Algoritmo 2.B (ISO 32000-2) per R6; per R5 basta SHA-256.
  static Uint8List _hashR6(Uint8List pw, List<int> sale, List<int> udata, int r) {
    var k = sha256([...pw, ...sale, ...udata]);
    if (r == 5) return k;
    var giro = 0;
    while (true) {
      final k1 = <int>[];
      final unita = [...pw, ...k, ...udata];
      for (var i = 0; i < 64; i++) {
        k1.addAll(unita);
      }
      final e = Aes(k.sublist(0, 16)).cifraCbc(k1, k.sublist(16, 32), riempi: false);
      var somma = 0;
      for (var i = 0; i < 16; i++) {
        somma += e[i];
      }
      switch (somma % 3) {
        case 0:
          k = sha256(e);
        case 1:
          k = sha384(e);
        default:
          k = sha512(e);
      }
      giro++;
      if (giro >= 64 && e[e.length - 1] <= giro - 32) break;
    }
    return k.sublist(0, 32);
  }

  static bool _uguali(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Uint8List _chiaveOggetto(int num, int gen, MetodoCifratura m) {
    if (m == MetodoCifratura.aesv3) return chiave;
    final d = <int>[...chiave, num & 0xFF, (num >> 8) & 0xFF, (num >> 16) & 0xFF, gen & 0xFF, (gen >> 8) & 0xFF];
    if (m == MetodoCifratura.aesv2) d.addAll([0x73, 0x41, 0x6C, 0x54]);
    final h = md5(d);
    final n = chiave.length + 5 > 16 ? 16 : chiave.length + 5;
    return h.sublist(0, n);
  }

  Uint8List _decifra(Uint8List dati, int num, int gen, MetodoCifratura m) {
    if (m == MetodoCifratura.nessuno || dati.isEmpty) return dati;
    final k = _chiaveOggetto(num, gen, m);
    if (m == MetodoCifratura.rc4) return rc4(k, dati);
    if (dati.length < 16) return Uint8List(0);
    return Aes(k).decifraCbc(dati.sublist(16), dati.sublist(0, 16));
  }

  Uint8List _cifra(Uint8List dati, int num, int gen, MetodoCifratura m) {
    if (m == MetodoCifratura.nessuno) return dati;
    final k = _chiaveOggetto(num, gen, m);
    if (m == MetodoCifratura.rc4) return rc4(k, dati);
    final rnd = Random.secure();
    final iv = List<int>.generate(16, (_) => rnd.nextInt(256));
    return Uint8List.fromList([...iv, ...Aes(k).cifraCbc(dati, iv)]);
  }

  Uint8List decifraStream(Uint8List d, int num, int gen) => _decifra(d, num, gen, metodoStream);
  Uint8List cifraStream(Uint8List d, int num, int gen) => _cifra(d, num, gen, metodoStream);
  Uint8List decifraStringa(Uint8List d, int num, int gen) => _decifra(d, num, gen, metodoStringhe);
  Uint8List cifraStringa(Uint8List d, int num, int gen) => _cifra(d, num, gen, metodoStringhe);

  /// Applica [f] a tutte le stringhe e agli stream contenuti in [o] (che appartiene all'oggetto num/gen).
  PdfOggetto trasforma(PdfOggetto o, int num, int gen, {required bool cifrare}) {
    if (o is PdfStringa) {
      final b = cifrare ? cifraStringa(o.byte, num, gen) : decifraStringa(o.byte, num, gen);
      return PdfStringa(b, esadecimale: o.esadecimale || cifrare);
    }
    if (o is PdfArray) {
      return PdfArray([for (final e in o.elementi) trasforma(e, num, gen, cifrare: cifrare)]);
    }
    if (o is PdfStream) {
      final d = _trasformaDiz(o.dizionario, num, gen, cifrare);
      final tipo = o.dizionario.nome('Type');
      if (tipo == 'XRef') return PdfStream(d, o.grezzo);
      if (tipo == 'Metadata' && !cifraMetadati) return PdfStream(d, o.grezzo);
      // filtro Crypt con Identity: nessuna cifratura
      final f = o.dizionario['Filter'];
      if (f is PdfArray && f.elementi.isNotEmpty && f[0] is PdfNome && (f[0] as PdfNome).nome == 'Crypt') {
        return PdfStream(d, o.grezzo);
      }
      return PdfStream(d, cifrare ? cifraStream(o.grezzo, num, gen) : decifraStream(o.grezzo, num, gen));
    }
    if (o is PdfDizionario) return _trasformaDiz(o, num, gen, cifrare);
    return o;
  }

  PdfDizionario _trasformaDiz(PdfDizionario d, int num, int gen, bool cifrare) {
    final n = PdfDizionario();
    final firma = d.nome('Type') == 'Sig' || d.contiene('ByteRange');
    d.voci.forEach((k, v) {
      // il valore /Contents delle firme non è cifrato (§7.6.2)
      if (firma && k == 'Contents') {
        n.voci[k] = v;
      } else {
        n.voci[k] = trasforma(v, num, gen, cifrare: cifrare);
      }
    });
    return n;
  }

  // -------------------------------------------------------------------------
  // Creazione di una nuova cifratura (per "Proteggi con password").

  /// Crea il dizionario /Encrypt AES-256 (R6) e il gestore corrispondente.
  static GestoreSicurezza nuovoAes256({required String utente, required String proprietario, required int permessi}) {
    final rnd = Random.secure();
    List<int> casuali(int n) => List<int>.generate(n, (_) => rnd.nextInt(256));
    final fk = Uint8List.fromList(casuali(32));
    final pu = _pwUtf8(utente);
    final po = _pwUtf8(proprietario.isEmpty ? utente : proprietario);
    final uSale = casuali(16);
    final uHash = _hashR6(pu, uSale.sublist(0, 8), Uint8List(0), 6);
    final u = Uint8List.fromList([...uHash, ...uSale]);
    final ue = Aes(_hashR6(pu, uSale.sublist(8, 16), Uint8List(0), 6)).cifraCbc(fk, Uint8List(16), riempi: false);
    final oSale = casuali(16);
    final oHash = _hashR6(po, oSale.sublist(0, 8), u, 6);
    final o = Uint8List.fromList([...oHash, ...oSale]);
    final oe = Aes(_hashR6(po, oSale.sublist(8, 16), u, 6)).cifraCbc(fk, Uint8List(16), riempi: false);
    final p = permessi | 0xFFFFF0C0; // bit riservati a 1
    final pFirmato = p.toSigned(32);
    // Perms: P, 0xFFFFFFFF, 'T' (metadati cifrati), 'adb', 4 byte casuali; cifrato AES-256 ECB
    final perms = <int>[pFirmato & 0xFF, (pFirmato >> 8) & 0xFF, (pFirmato >> 16) & 0xFF, (pFirmato >> 24) & 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x54, 0x61, 0x64, 0x62, ...casuali(4)];
    final permsCifrato = Aes(fk).cifraBlocco(perms);
    final enc = PdfDizionario({
      'Filter': const PdfNome('Standard'),
      'V': const PdfNumero(5),
      'R': const PdfNumero(6),
      'Length': const PdfNumero(256),
      'CF': PdfDizionario({
        'StdCF': PdfDizionario({
          'AuthEvent': const PdfNome('DocOpen'),
          'CFM': const PdfNome('AESV3'),
          'Length': const PdfNumero(32),
        }),
      }),
      'StmF': const PdfNome('StdCF'),
      'StrF': const PdfNome('StdCF'),
      'O': PdfStringa(o, esadecimale: true),
      'U': PdfStringa(u, esadecimale: true),
      'OE': PdfStringa(oe, esadecimale: true),
      'UE': PdfStringa(ue, esadecimale: true),
      'P': PdfNumero(pFirmato),
      'Perms': PdfStringa(Uint8List.fromList(permsCifrato), esadecimale: true),
      'EncryptMetadata': const PdfBool(true),
    });
    return GestoreSicurezza._(fk, MetodoCifratura.aesv3, MetodoCifratura.aesv3, true, Permessi(pFirmato), true, enc);
  }
}
