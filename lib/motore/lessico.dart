// Lettura dei byte del PDF in oggetti (§7.2 e §7.3).
//
// Il lettore è tollerante: i PDF reali contengono spesso piccoli errori
// (numeri con due segni, parentesi non bilanciate, spazi mancanti) che
// Acrobat accetta; qui si fa lo stesso invece di rifiutare il file.

import 'dart:convert';
import 'dart:typed_data';

import 'oggetti.dart';

bool eSpazio(int c) => c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09 || c == 0x0C || c == 0x00;
bool eDelimitatore(int c) =>
    c == 0x28 || c == 0x29 || c == 0x3C || c == 0x3E || c == 0x5B || c == 0x5D || c == 0x7B || c == 0x7D || c == 0x2F || c == 0x25;
bool eRegolare(int c) => !eSpazio(c) && !eDelimitatore(c);

int? _esa(int c) {
  if (c >= 0x30 && c <= 0x39) return c - 0x30;
  if (c >= 0x41 && c <= 0x46) return c - 0x41 + 10;
  if (c >= 0x61 && c <= 0x66) return c - 0x61 + 10;
  return null;
}

class ErrorePdf implements Exception {
  final String messaggio;
  ErrorePdf(this.messaggio);
  @override
  String toString() => 'ErrorePdf: $messaggio';
}

/// Simbolo letto dal lessico.
class Simbolo {
  final TipoSimbolo tipo;
  final Object? valore;
  final int posizione;
  const Simbolo(this.tipo, this.valore, this.posizione);
  @override
  String toString() => '$tipo($valore)';
}

enum TipoSimbolo { numero, stringa, nome, parola, inizioArray, fineArray, inizioDiz, fineDiz, fine }

class Lessico {
  final Uint8List dati;
  int pos;
  final int limite;
  Lessico(this.dati, [this.pos = 0, int? limite]) : limite = limite ?? dati.length;

  bool get finito => pos >= limite;

  void saltaSpazi() {
    while (pos < limite) {
      final c = dati[pos];
      if (eSpazio(c)) {
        pos++;
      } else if (c == 0x25) {
        // commento fino a fine riga
        while (pos < limite && dati[pos] != 0x0A && dati[pos] != 0x0D) {
          pos++;
        }
      } else {
        break;
      }
    }
  }

  Simbolo prossimo() {
    saltaSpazi();
    final inizio = pos;
    if (pos >= limite) return Simbolo(TipoSimbolo.fine, null, inizio);
    final c = dati[pos];
    switch (c) {
      case 0x5B:
        pos++;
        return Simbolo(TipoSimbolo.inizioArray, null, inizio);
      case 0x5D:
        pos++;
        return Simbolo(TipoSimbolo.fineArray, null, inizio);
      case 0x7B:
      case 0x7D:
        pos++;
        return Simbolo(TipoSimbolo.parola, String.fromCharCode(c), inizio);
      case 0x28:
        return Simbolo(TipoSimbolo.stringa, _stringaLetterale(), inizio);
      case 0x2F:
        return Simbolo(TipoSimbolo.nome, _nome(), inizio);
      case 0x3C:
        if (pos + 1 < limite && dati[pos + 1] == 0x3C) {
          pos += 2;
          return Simbolo(TipoSimbolo.inizioDiz, null, inizio);
        }
        return Simbolo(TipoSimbolo.stringa, _stringaEsa(), inizio);
      case 0x3E:
        if (pos + 1 < limite && dati[pos + 1] == 0x3E) {
          pos += 2;
          return Simbolo(TipoSimbolo.fineDiz, null, inizio);
        }
        pos++; // '>' isolato: lo si ignora
        return prossimo();
      case 0x29:
        pos++; // ')' isolata: la si ignora
        return prossimo();
    }
    if ((c >= 0x30 && c <= 0x39) || c == 0x2B || c == 0x2D || c == 0x2E) {
      final n = _numero();
      if (n != null) return Simbolo(TipoSimbolo.numero, n, inizio);
    }
    final b = StringBuffer();
    while (pos < limite && eRegolare(dati[pos])) {
      b.writeCharCode(dati[pos++]);
    }
    if (b.isEmpty) {
      pos++;
      return prossimo();
    }
    return Simbolo(TipoSimbolo.parola, b.toString(), inizio);
  }

  num? _numero() {
    final inizio = pos;
    var segno = 1;
    var visto = false;
    // segni multipli ("--5", "+-3") tollerati come in Acrobat
    while (pos < limite && (dati[pos] == 0x2B || dati[pos] == 0x2D)) {
      if (dati[pos] == 0x2D) segno = -segno;
      pos++;
    }
    var intera = 0;
    var cifreIntere = 0;
    var grande = false;
    var b = StringBuffer();
    while (pos < limite && dati[pos] >= 0x30 && dati[pos] <= 0x39) {
      b.writeCharCode(dati[pos]);
      if (!grande) {
        intera = intera * 10 + (dati[pos] - 0x30);
        if (intera > 0x1FFFFFFFFFFFFF) grande = true;
      }
      cifreIntere++;
      pos++;
      visto = true;
    }
    if (pos < limite && dati[pos] == 0x2E) {
      pos++;
      b.write('.');
      while (pos < limite && dati[pos] >= 0x30 && dati[pos] <= 0x39) {
        b.writeCharCode(dati[pos++]);
        visto = true;
      }
      // un secondo punto o un segno dopo le cifre ("1.2.3", "5-3") si scartano
      while (pos < limite && (dati[pos] == 0x2E || (dati[pos] >= 0x30 && dati[pos] <= 0x39))) {
        pos++;
      }
      if (!visto) {
        pos = inizio;
        return null;
      }
      final s = b.toString();
      final v = double.tryParse(s.startsWith('.') ? '0$s' : s) ?? 0.0;
      return segno * v;
    }
    if (!visto) {
      pos = inizio;
      return null;
    }
    if (cifreIntere > 0 && pos < limite && eRegolare(dati[pos]) && dati[pos] != 0x2B && dati[pos] != 0x2D) {
      // "12abc": non è un numero ma una parola
      pos = inizio;
      return null;
    }
    if (grande) return segno * (double.tryParse(b.toString()) ?? 0.0);
    return segno * intera;
  }

  Uint8List _stringaLetterale() {
    pos++; // (
    final out = BytesBuilder(copy: false);
    final buf = <int>[];
    var profondita = 1;
    while (pos < limite) {
      var c = dati[pos++];
      if (c == 0x5C) {
        if (pos >= limite) break;
        c = dati[pos++];
        switch (c) {
          case 0x6E:
            buf.add(0x0A);
          case 0x72:
            buf.add(0x0D);
          case 0x74:
            buf.add(0x09);
          case 0x62:
            buf.add(0x08);
          case 0x66:
            buf.add(0x0C);
          case 0x0D:
            if (pos < limite && dati[pos] == 0x0A) pos++;
          case 0x0A:
            break;
          default:
            if (c >= 0x30 && c <= 0x37) {
              var v = c - 0x30;
              for (var k = 0; k < 2 && pos < limite && dati[pos] >= 0x30 && dati[pos] <= 0x37; k++) {
                v = v * 8 + (dati[pos++] - 0x30);
              }
              buf.add(v & 0xFF);
            } else {
              buf.add(c); // \( \) \\ e qualunque altro carattere
            }
        }
        continue;
      }
      if (c == 0x28) {
        profondita++;
      } else if (c == 0x29) {
        profondita--;
        if (profondita == 0) break;
      } else if (c == 0x0D) {
        // fine riga non protetta: diventa \n (§7.3.4.2)
        if (pos < limite && dati[pos] == 0x0A) pos++;
        c = 0x0A;
      }
      buf.add(c);
    }
    out.add(buf);
    return out.toBytes();
  }

  Uint8List _stringaEsa() {
    pos++; // <
    final buf = <int>[];
    int? alto;
    while (pos < limite) {
      final c = dati[pos++];
      if (c == 0x3E) break;
      final v = _esa(c);
      if (v == null) continue;
      if (alto == null) {
        alto = v;
      } else {
        buf.add((alto << 4) | v);
        alto = null;
      }
    }
    if (alto != null) buf.add(alto << 4);
    return Uint8List.fromList(buf);
  }

  String _nome() {
    pos++; // /
    final buf = <int>[];
    while (pos < limite && eRegolare(dati[pos])) {
      final c = dati[pos++];
      if (c == 0x23 && pos + 1 < limite) {
        final a = _esa(dati[pos]), b = _esa(dati[pos + 1]);
        if (a != null && b != null) {
          buf.add((a << 4) | b);
          pos += 2;
          continue;
        }
      }
      buf.add(c);
    }
    return utf8.decode(buf, allowMalformed: true);
  }
}

/// Costruisce oggetti a partire dai simboli.
class Analizzatore {
  final Lessico lessico;

  /// Se impostato, serve a conoscere /Length degli stream quando è un riferimento indiretto.
  final int? Function(PdfOggetto lunghezza)? risolviLunghezza;

  /// Nei content stream le parole sconosciute sono operatori e non errori.
  final bool contenuto;

  Analizzatore(this.lessico, {this.risolviLunghezza, this.contenuto = false});

  final List<Simbolo> _rimandati = [];

  Simbolo _leggi() => _rimandati.isNotEmpty ? _rimandati.removeLast() : lessico.prossimo();
  void _rimanda(Simbolo s) => _rimandati.add(s);

  Simbolo sbircia() {
    final s = _leggi();
    _rimanda(s);
    return s;
  }

  /// Legge un oggetto. Restituisce null a fine dati.
  PdfOggetto? oggetto() {
    final s = _leggi();
    return _daSimbolo(s);
  }

  PdfOggetto? _daSimbolo(Simbolo s) {
    switch (s.tipo) {
      case TipoSimbolo.fine:
        return null;
      case TipoSimbolo.numero:
        if (!contenuto && s.valore is int && (s.valore as int) >= 0) {
          // possibile riferimento "n g R"
          final s2 = _leggi();
          if (s2.tipo == TipoSimbolo.numero && s2.valore is int) {
            final s3 = _leggi();
            if (s3.tipo == TipoSimbolo.parola && s3.valore == 'R') {
              return PdfRif(s.valore as int, s2.valore as int);
            }
            _rimanda(s3);
          }
          _rimanda(s2);
        }
        return PdfNumero(s.valore as num);
      case TipoSimbolo.stringa:
        final esa = s.posizione < lessico.dati.length && lessico.dati[s.posizione] == 0x3C;
        return PdfStringa(s.valore as Uint8List, esadecimale: esa);
      case TipoSimbolo.nome:
        return PdfNome(s.valore as String);
      case TipoSimbolo.inizioArray:
        final a = PdfArray();
        while (true) {
          final t = _leggi();
          if (t.tipo == TipoSimbolo.fineArray || t.tipo == TipoSimbolo.fine) break;
          if (t.tipo == TipoSimbolo.fineDiz) continue;
          if (!contenuto && t.tipo == TipoSimbolo.parola && (t.valore == 'endobj' || t.valore == 'obj')) {
            _rimanda(t);
            break;
          }
          final o = _daSimbolo(t);
          if (o != null) a.add(o);
        }
        return a;
      case TipoSimbolo.inizioDiz:
        final d = PdfDizionario();
        while (true) {
          final t = _leggi();
          if (t.tipo == TipoSimbolo.fineDiz || t.tipo == TipoSimbolo.fine) break;
          if (t.tipo == TipoSimbolo.parola && (t.valore == 'endobj' || t.valore == 'stream' || t.valore == 'obj')) {
            _rimanda(t);
            break;
          }
          if (t.tipo != TipoSimbolo.nome) continue; // chiave non valida: la si salta
          final v = _leggi();
          if (v.tipo == TipoSimbolo.fineDiz) {
            d[t.valore as String] = PdfNull.istanza;
            break;
          }
          final o = _daSimbolo(v);
          if (o != null) d[t.valore as String] = o;
        }
        if (!contenuto) {
          // stream dopo il dizionario?
          final t = _leggi();
          if (t.tipo == TipoSimbolo.parola && t.valore == 'stream') {
            return _stream(d, t.posizione);
          }
          _rimanda(t);
        }
        return d;
      case TipoSimbolo.parola:
        final p = s.valore as String;
        switch (p) {
          case 'true':
            return const PdfBool(true);
          case 'false':
            return const PdfBool(false);
          case 'null':
            return PdfNull.istanza;
        }
        return PdfOperatore(p);
      default:
        return _daSimbolo(_leggi());
    }
  }

  PdfStream _stream(PdfDizionario d, int posParola) {
    final dati = lessico.dati;
    var p = posParola + 6; // dopo "stream"
    if (p < dati.length && dati[p] == 0x0D) p++;
    if (p < dati.length && dati[p] == 0x0A) p++;
    final inizio = p;
    int? lunghezza;
    final l = d['Length'];
    if (l is PdfNumero) {
      lunghezza = l.comeIntero;
    } else if (l is PdfRif && risolviLunghezza != null) {
      lunghezza = risolviLunghezza!(l);
    }
    var fine = -1;
    if (lunghezza != null && lunghezza >= 0 && inizio + lunghezza <= dati.length) {
      // verifica che dopo la lunghezza ci sia davvero "endstream"
      var q = inizio + lunghezza;
      while (q < dati.length && eSpazio(dati[q])) {
        q++;
      }
      if (_confronta(dati, q, 'endstream')) fine = inizio + lunghezza;
    }
    if (fine < 0) {
      // lunghezza errata: si cerca "endstream"
      final q = cerca(dati, 'endstream', inizio);
      fine = q < 0 ? dati.length : q;
      // si tolgono gli a capo prima di endstream
      if (fine > inizio && dati[fine - 1] == 0x0A) fine--;
      if (fine > inizio && dati[fine - 1] == 0x0D) fine--;
    }
    _rimandati.clear();
    var dopo = fine;
    final q = cerca(dati, 'endstream', fine);
    if (q >= 0 && q - fine < 64) dopo = q + 9;
    lessico.pos = dopo;
    return PdfStream(d, Uint8List.sublistView(dati, inizio, fine));
  }
}

bool _confronta(Uint8List d, int p, String s) {
  if (p + s.length > d.length) return false;
  for (var i = 0; i < s.length; i++) {
    if (d[p + i] != s.codeUnitAt(i)) return false;
  }
  return true;
}

/// Cerca una sequenza ASCII nei byte a partire da [da]. -1 se assente.
int cerca(Uint8List d, String s, [int da = 0, int? a]) {
  final fine = (a ?? d.length) - s.length;
  final primo = s.codeUnitAt(0);
  outer:
  for (var i = da; i <= fine; i++) {
    if (d[i] != primo) continue;
    for (var j = 1; j < s.length; j++) {
      if (d[i + j] != s.codeUnitAt(j)) continue outer;
    }
    return i;
  }
  return -1;
}

/// Cerca all'indietro. -1 se assente.
int cercaIndietro(Uint8List d, String s, [int? da]) {
  var i = (da ?? d.length) - s.length;
  final primo = s.codeUnitAt(0);
  outer:
  for (; i >= 0; i--) {
    if (d[i] != primo) continue;
    for (var j = 1; j < s.length; j++) {
      if (d[i + j] != s.codeUnitAt(j)) continue outer;
    }
    return i;
  }
  return -1;
}
