// Content stream delle pagine (§7.8.2): sequenza di operazioni "operandi operatore".

import 'dart:math';
import 'dart:typed_data';

import 'lessico.dart';
import 'oggetti.dart';
import 'scrittore.dart';

class Operazione {
  final String operatore;
  final List<PdfOggetto> operandi;

  /// Solo per le immagini in linea (BI ... ID dati EI): i byte dell'immagine.
  final Uint8List? datiInLinea;
  Operazione(this.operatore, [List<PdfOggetto>? operandi, this.datiInLinea]) : operandi = operandi ?? <PdfOggetto>[];

  num n(int i) => i < operandi.length ? (operandi[i].numero ?? 0) : 0;
  double d(int i) => n(i).toDouble();
  String? nome(int i) => i < operandi.length ? operandi[i].nomeStr : null;

  @override
  String toString() => '${operandi.join(' ')} $operatore';
}

/// Legge un content stream (già decodificato).
List<Operazione> leggiContenuto(Uint8List dati) {
  final l = Lessico(dati);
  final an = Analizzatore(l, contenuto: true);
  final out = <Operazione>[];
  var operandi = <PdfOggetto>[];
  while (true) {
    final o = an.oggetto();
    if (o == null) break;
    if (o is PdfOperatore) {
      if (o.nome == 'BI') {
        out.add(_immagineInLinea(l, an));
        operandi = <PdfOggetto>[];
        continue;
      }
      out.add(Operazione(o.nome, operandi));
      operandi = <PdfOggetto>[];
    } else {
      operandi.add(o);
      if (operandi.length > 64) operandi.removeAt(0); // dati spuri
    }
  }
  return out;
}

Operazione _immagineInLinea(Lessico l, Analizzatore an) {
  final diz = PdfDizionario();
  while (true) {
    final k = an.oggetto();
    if (k == null) break;
    if (k is PdfOperatore && k.nome == 'ID') break;
    if (k is PdfNome) {
      final v = an.oggetto();
      if (v == null) break;
      if (v is PdfOperatore && v.nome == 'ID') break;
      diz.voci[k.nome] = v;
    }
  }
  // dopo ID un solo spazio, poi i dati fino a "EI" preceduto da spazio e seguito da spazio/fine
  final d = l.dati;
  var inizio = l.pos;
  if (inizio < d.length && eSpazio(d[inizio])) inizio++;
  var q = inizio;
  var fine = d.length;
  while (q + 1 < d.length) {
    if (d[q] == 0x45 && d[q + 1] == 0x49 && q > inizio && eSpazio(d[q - 1]) && (q + 2 >= d.length || eSpazio(d[q + 2]) || eDelimitatore(d[q + 2]))) {
      // verifica: dopo EI ci devono essere operatori validi, non dati binari
      if (_sembraContenuto(d, q + 2)) {
        fine = q - 1;
        break;
      }
    }
    q++;
  }
  l.pos = fine < d.length ? q + 2 : d.length;
  return Operazione('BI', [diz], Uint8List.sublistView(d, inizio, fine < inizio ? inizio : fine));
}

bool _sembraContenuto(Uint8List d, int p) {
  var stampabili = 0, n = 0;
  for (var i = p; i < d.length && n < 32; i++, n++) {
    final c = d[i];
    if ((c >= 0x20 && c < 0x7F) || eSpazio(c)) stampabili++;
  }
  return n == 0 || stampabili >= n - 1;
}

/// Riscrive le operazioni come content stream.
Uint8List scriviContenuto(List<Operazione> ops) {
  final s = Scrittore();
  for (final op in ops) {
    if (op.operatore == 'BI') {
      s.ascii('BI');
      final diz = op.operandi.isNotEmpty && op.operandi[0] is PdfDizionario ? op.operandi[0] as PdfDizionario : PdfDizionario();
      diz.voci.forEach((k, v) {
        s.spazio();
        s.ascii(nomeCodificato(k));
        s.spazio();
        s.oggetto(v);
      });
      s.ascii(' ID ');
      s.byte(op.datiInLinea ?? Uint8List(0));
      s.ascii('\nEI');
      s.aCapo();
      continue;
    }
    for (final o in op.operandi) {
      s.oggetto(o);
    }
    s.spazio();
    s.ascii(op.operatore);
    s.aCapo();
  }
  return s.prendi();
}

// ---------------------------------------------------------------------------
// Matrici 2D (a b c d e f), §8.3.4

class Matrice {
  final double a, b, c, d, e, f;
  const Matrice(this.a, this.b, this.c, this.d, this.e, this.f);
  static const identita = Matrice(1, 0, 0, 1, 0, 0);
  factory Matrice.da(List<PdfOggetto> v) {
    double x(int i) => i < v.length ? (v[i].reale ?? 0) : 0;
    return Matrice(x(0), x(1), x(2), x(3), x(4), x(5));
  }
  factory Matrice.traslazione(double x, double y) => Matrice(1, 0, 0, 1, x, y);
  factory Matrice.scala(double x, double y) => Matrice(x, 0, 0, y, 0, 0);

  /// this × m (prima this, poi m)
  Matrice per(Matrice m) => Matrice(
        a * m.a + b * m.c,
        a * m.b + b * m.d,
        c * m.a + d * m.c,
        c * m.b + d * m.d,
        e * m.a + f * m.c + m.e,
        e * m.b + f * m.d + m.f,
      );

  (double, double) applica(double x, double y) => (a * x + c * y + e, b * x + d * y + f);

  Matrice? inversa() {
    final det = a * d - b * c;
    if (det.abs() < 1e-12) return null;
    return Matrice(d / det, -b / det, -c / det, a / det, (c * f - d * e) / det, (b * e - a * f) / det);
  }

  /// Fattore di scala medio (per convertire spessori e dimensioni dei caratteri).
  double get scalaMedia => (sqrt(a * a + b * b) + sqrt(c * c + d * d)) / 2;

  List<PdfOggetto> comeOperandi() => [for (final v in [a, b, c, d, e, f]) PdfNumero.reale(v)];
  @override
  String toString() => '[$a $b $c $d $e $f]';
}
