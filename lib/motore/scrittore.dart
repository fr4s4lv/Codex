// Scrittura degli oggetti PDF in byte (§7.3).

import 'dart:convert';
import 'dart:typed_data';

import 'oggetti.dart';

String formatoNumero(num v) {
  if (v is int) return v.toString();
  final d = v.toDouble();
  if (d.isNaN || d.isInfinite) return '0';
  if (d == d.roundToDouble() && d.abs() < 1e15) return d.toInt().toString();
  var s = d.toStringAsFixed(d.abs() >= 1000 ? 3 : 5);
  if (s.contains('.')) {
    s = s.replaceFirst(RegExp(r'0+$'), '');
    if (s.endsWith('.')) s = s.substring(0, s.length - 1);
  }
  if (s == '-0') return '0';
  return s;
}

class Scrittore {
  final BytesBuilder _b = BytesBuilder(copy: false);
  int get lunghezza => _b.length;

  void ascii(String s) => _b.add(latin1.encode(s));
  void byte(List<int> d) => _b.add(d);
  Uint8List prendi() => _b.takeBytes();

  /// Il carattere precedente, per sapere se serve uno spazio di separazione.
  int _ultimo = 0x20;

  void _scrivi(String s) {
    if (s.isEmpty) return;
    _b.add(latin1.encode(s));
    _ultimo = s.codeUnitAt(s.length - 1);
  }

  void _sep() {
    if (_ultimo != 0x20 && _ultimo != 0x0A && _ultimo != 0x5B && _ultimo != 0x3C && _ultimo != 0x28 && _ultimo != 0x3E && _ultimo != 0x5D && _ultimo != 0x29) {
      _scrivi(' ');
    }
  }

  void oggetto(PdfOggetto o) {
    if (o is PdfNull) {
      _sep();
      _scrivi('null');
    } else if (o is PdfBool) {
      _sep();
      _scrivi(o.valore ? 'true' : 'false');
    } else if (o is PdfNumero) {
      _sep();
      _scrivi(formatoNumero(o.valore));
    } else if (o is PdfNome) {
      _scrivi(nomeCodificato(o.nome));
    } else if (o is PdfStringa) {
      stringa(o);
    } else if (o is PdfArray) {
      _scrivi('[');
      for (final e in o.elementi) {
        oggetto(e);
      }
      _scrivi(']');
    } else if (o is PdfStream) {
      oggetto(o.dizionario);
      _scrivi('\nstream\n');
      _b.add(o.grezzo);
      _scrivi('\nendstream');
    } else if (o is PdfDizionario) {
      _scrivi('<<');
      o.voci.forEach((k, v) {
        _scrivi(nomeCodificato(k));
        oggetto(v);
      });
      _scrivi('>>');
    } else if (o is PdfRif) {
      _sep();
      _scrivi('${o.numero} ${o.generazione} R');
    } else if (o is PdfOperatore) {
      _sep();
      _scrivi(o.nome);
    }
  }

  void stringa(PdfStringa s) {
    if (s.esadecimale || _convieneEsa(s.byte)) {
      final sb = StringBuffer('<');
      for (final c in s.byte) {
        sb.write(c.toRadixString(16).padLeft(2, '0'));
      }
      sb.write('>');
      _scrivi(sb.toString());
      return;
    }
    final out = <int>[0x28];
    for (final c in s.byte) {
      switch (c) {
        case 0x28:
        case 0x29:
        case 0x5C:
          out.addAll([0x5C, c]);
        case 0x0A:
          out.addAll([0x5C, 0x6E]);
        case 0x0D:
          out.addAll([0x5C, 0x72]);
        default:
          out.add(c);
      }
    }
    out.add(0x29);
    _b.add(out);
    _ultimo = 0x29;
  }

  bool _convieneEsa(Uint8List b) {
    var strani = 0;
    for (final c in b) {
      if (c < 0x20 && c != 0x0A && c != 0x0D && c != 0x09) strani++;
    }
    return strani > b.length ~/ 4 && b.length > 2;
  }

  /// Aggiunge a capo (usato tra le operazioni nei content stream).
  void aCapo() {
    _b.addByte(0x0A);
    _ultimo = 0x0A;
  }

  void spazio() {
    _b.addByte(0x20);
    _ultimo = 0x20;
  }
}

String nomeCodificato(String n) {
  final sb = StringBuffer('/');
  for (final c in utf8.encode(n)) {
    if (c < 0x21 || c > 0x7E || c == 0x23 || '()<>[]{}/%'.codeUnits.contains(c)) {
      sb.write('#${c.toRadixString(16).padLeft(2, '0').toUpperCase()}');
    } else {
      sb.writeCharCode(c);
    }
  }
  return sb.toString();
}

Uint8List serializza(PdfOggetto o) {
  final s = Scrittore();
  s.oggetto(o);
  return s.prendi();
}
