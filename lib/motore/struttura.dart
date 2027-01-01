// Segnalibri (§12.3.3), destinazioni (§12.3.2), proprietà del documento (§14.3) e alberi di nomi (§7.9.6).

import 'documento.dart';
import 'oggetti.dart';
import 'pagine.dart';

class Destinazione {
  final int pagina;

  /// Punto in alto a sinistra da mostrare (spazio della pagina), se indicato.
  final double? x, y;
  final double? zoom;
  final String tipo;
  const Destinazione(this.pagina, {this.x, this.y, this.zoom, this.tipo = 'XYZ'});
}

class Segnalibro {
  final String titolo;
  final Destinazione? destinazione;
  final String? uri;
  final List<Segnalibro> figli;
  final bool aperto;
  final bool grassetto, corsivo;
  final List<double>? colore;
  final PdfRif? rif;
  Segnalibro(this.titolo, this.destinazione, this.figli,
      {this.uri, this.aperto = false, this.grassetto = false, this.corsivo = false, this.colore, this.rif});
}

extension StrutturaDocumento on PdfDocumento {
  /// Valore di un albero di nomi (Names → Dests, EmbeddedFiles…).
  PdfOggetto? cercaNome(PdfOggetto? albero, String chiave) {
    final visti = <int>{};
    PdfOggetto? cerca(PdfOggetto? nodo, int prof) {
      if (prof > 32) return null;
      if (nodo is PdfRif && !visti.add(nodo.numero)) return null;
      final d = dizionario(nodo);
      if (d == null) return null;
      final nomi = array(d['Names']);
      if (nomi != null) {
        for (var i = 0; i + 1 < nomi.length; i += 2) {
          final k = risolvi(nomi[i]);
          if (k is PdfStringa && k.testo == chiave) return nomi[i + 1];
          if (k is PdfStringa && k.latino == chiave) return nomi[i + 1];
        }
      }
      final kids = array(d['Kids']);
      if (kids != null) {
        for (final k in kids.elementi) {
          final kd = dizionario(k);
          final lim = array(kd?['Limits']);
          if (lim != null && lim.length >= 2) {
            final a = risolvi(lim[0]), b = risolvi(lim[1]);
            if (a is PdfStringa && b is PdfStringa && (chiave.compareTo(a.latino) < 0 || chiave.compareTo(b.latino) > 0)) {
              continue;
            }
          }
          final r = cerca(k, prof + 1);
          if (r != null) return r;
        }
      }
      return null;
    }

    return cerca(albero, 0);
  }

  /// Tutte le coppie di un albero di nomi.
  List<(String, PdfOggetto)> vociAlberoNomi(PdfOggetto? albero) {
    final out = <(String, PdfOggetto)>[];
    final visti = <int>{};
    void visita(PdfOggetto? nodo, int prof) {
      if (prof > 32) return;
      if (nodo is PdfRif && !visti.add(nodo.numero)) return;
      final d = dizionario(nodo);
      if (d == null) return;
      final nomi = array(d['Names']);
      if (nomi != null) {
        for (var i = 0; i + 1 < nomi.length; i += 2) {
          final k = risolvi(nomi[i]);
          out.add((k is PdfStringa ? k.testo : '', nomi[i + 1]));
        }
      }
      final kids = array(d['Kids']);
      if (kids != null) {
        for (final k in kids.elementi) {
          visita(k, prof + 1);
        }
      }
    }

    visita(albero, 0);
    return out;
  }

  /// Interpreta una destinazione (array, nome o stringa) rispetto all'elenco delle pagine.
  Destinazione? destinazione(PdfOggetto? o, List<PdfPagina> pagine) {
    var d = risolvi(o);
    if (d is PdfNome || d is PdfStringa) {
      final nome = d is PdfNome ? d.nome : (d as PdfStringa).latino;
      PdfOggetto? v = cercaNome(dizionario(radice?['Names'])?['Dests'], nome);
      v ??= dizionario(radice?['Dests'])?[nome];
      d = risolvi(v);
      if (d is PdfDizionario) d = risolvi(d['D']);
    }
    if (d is! PdfArray || d.length == 0) return null;
    final arr = d;
    final p = arr[0];
    var indice = -1;
    if (p is PdfRif) {
      indice = pagine.indexWhere((x) => x.rif.numero == p.numero);
    } else if (p is PdfNumero) {
      indice = p.comeIntero; // destinazioni remote: numero di pagina
    }
    if (indice < 0) return null;
    final tipo = arr.length > 1 ? (risolvi(arr[1]).nomeStr ?? 'XYZ') : 'Fit';
    double? n(int i) => i < arr.length ? risolvi(arr[i]).reale : null;
    switch (tipo) {
      case 'XYZ':
        return Destinazione(indice, x: n(2), y: n(3), zoom: (n(4) ?? 0) == 0 ? null : n(4), tipo: tipo);
      case 'FitH':
      case 'FitBH':
        return Destinazione(indice, y: n(2), tipo: tipo);
      case 'FitV':
      case 'FitBV':
        return Destinazione(indice, x: n(2), tipo: tipo);
      case 'FitR':
        return Destinazione(indice, x: n(2), y: n(5), tipo: tipo);
      default:
        return Destinazione(indice, tipo: tipo);
    }
  }

  /// Destinazione di un'azione (GoTo) o di un link; per le azioni URI restituisce l'indirizzo.
  (Destinazione?, String?) azione(PdfOggetto? a, List<PdfPagina> pagine) {
    final d = dizionario(a);
    if (d == null) return (null, null);
    switch (d.nome('S')) {
      case 'GoTo':
        return (destinazione(d['D'], pagine), null);
      case 'URI':
        final u = risolvi(d['URI']);
        return (null, u is PdfStringa ? u.latino : null);
      case 'Named':
        final n = d.nome('N');
        final tot = pagine.length;
        switch (n) {
          case 'FirstPage':
            return (Destinazione(0, tipo: 'Fit'), null);
          case 'LastPage':
            return (Destinazione(tot - 1, tipo: 'Fit'), null);
        }
    }
    return (null, null);
  }

  List<Segnalibro> segnalibri() {
    final ol = dizionario(radice?['Outlines']);
    if (ol == null) return const [];
    final pagine = this.pagine();
    final visti = <int>{};
    List<Segnalibro> fratelli(PdfOggetto? primo, int prof) {
      final out = <Segnalibro>[];
      var cur = primo;
      while (cur is PdfRif && visti.add(cur.numero) && prof < 32) {
        final d = dizionario(cur);
        if (d == null) break;
        final t = risolvi(d['Title']);
        Destinazione? dest;
        String? uri;
        if (d['Dest'] != null) {
          dest = destinazione(d['Dest'], pagine);
        } else if (d['A'] != null) {
          final (a, u) = azione(d['A'], pagine);
          dest = a;
          uri = u;
        }
        final f = risolvi(d['F']).intero ?? 0;
        final c = array(d['C']);
        out.add(Segnalibro(
          t is PdfStringa ? t.testo.replaceAll(RegExp(r'[\r\n]+'), ' ').trim() : '',
          dest,
          fratelli(d['First'], prof + 1),
          uri: uri,
          aperto: (risolvi(d['Count']).intero ?? 0) > 0,
          corsivo: (f & 1) != 0,
          grassetto: (f & 2) != 0,
          colore: c == null ? null : [for (final e in c.elementi) risolvi(e).reale ?? 0],
          rif: cur,
        ));
        cur = d['Next'];
      }
      return out;
    }

    return fratelli(ol['First'], 0);
  }

  /// Collegamenti della pagina: riquadro (spazio della pagina), destinazione interna o indirizzo.
  List<(Rettangolo, Destinazione?, String?)> collegamenti(PdfPagina pagina, List<PdfPagina> pagine) {
    final out = <(Rettangolo, Destinazione?, String?)>[];
    for (final r in pagina.annotazioniRif) {
      final a = dizionario(r);
      if (a == null || a.nome('Subtype') != 'Link') continue;
      final rett = Rettangolo.da(risolvi(a['Rect']));
      if (rett == null) continue;
      if (a['Dest'] != null) {
        out.add((rett, destinazione(a['Dest'], pagine), null));
      } else {
        final (d, u) = azione(a['A'], pagine);
        if (d != null || u != null) out.add((rett, d, u));
      }
    }
    return out;
  }

  /// Etichette delle pagine (§12.4.2): "i", "ii", "1", "A-1"…
  List<String> etichettePagine(int numeroPagine) {
    final out = [for (var i = 0; i < numeroPagine; i++) '${i + 1}'];
    final pl = dizionario(radice?['PageLabels']);
    if (pl == null) return out;
    final voci = <(int, PdfDizionario)>[];
    final visti = <int>{};
    void visita(PdfOggetto? n, int prof) {
      if (prof > 32 || (n is PdfRif && !visti.add(n.numero))) return;
      final d = dizionario(n);
      if (d == null) return;
      final nums = array(d['Nums']);
      if (nums != null) {
        for (var i = 0; i + 1 < nums.length; i += 2) {
          final k = risolvi(nums[i]).intero;
          final v = dizionario(nums[i + 1]);
          if (k != null && v != null) voci.add((k, v));
        }
      }
      final kids = array(d['Kids']);
      if (kids != null) {
        for (final k in kids.elementi) {
          visita(k, prof + 1);
        }
      }
    }

    visita(pl, 0);
    voci.sort((a, b) => a.$1.compareTo(b.$1));
    for (var v = 0; v < voci.length; v++) {
      final inizio = voci[v].$1;
      final fine = v + 1 < voci.length ? voci[v + 1].$1 : numeroPagine;
      final d = voci[v].$2;
      final stile = d.nome('S');
      final pr = risolvi(d['P']);
      final prefisso = pr is PdfStringa ? pr.testo : '';
      final primo = risolvi(d['St']).intero ?? 1;
      for (var i = inizio; i < fine && i < numeroPagine; i++) {
        final n = primo + i - inizio;
        String s;
        switch (stile) {
          case 'D':
            s = '$n';
          case 'R':
            s = romano(n).toUpperCase();
          case 'r':
            s = romano(n);
          case 'A':
            s = lettere(n).toUpperCase();
          case 'a':
            s = lettere(n);
          default:
            s = '';
        }
        if (i >= 0) out[i] = '$prefisso$s';
      }
    }
    return out;
  }

  /// Proprietà del documento (dizionario Info).
  Map<String, String> proprieta() {
    final out = <String, String>{};
    final d = info;
    if (d == null) return out;
    for (final e in d.voci.entries) {
      final v = risolvi(e.value);
      if (v is PdfStringa) out[e.key] = e.key.endsWith('Date') ? v.latino : v.testo;
      if (v is PdfNome) out[e.key] = v.nome;
    }
    return out;
  }

  void impostaProprieta(Map<String, String?> valori) {
    var r = trailer['Info'];
    final d = (info ?? PdfDizionario()).copia();
    valori.forEach((k, v) {
      if (v == null || v.isEmpty) {
        d.rimuovi(k);
      } else {
        d[k] = k.endsWith('Date') ? PdfStringa.ascii(v) : PdfStringa.testo(v);
      }
    });
    d['ModDate'] = PdfStringa.ascii(dataPdf(DateTime.now()));
    if (r is PdfRif) {
      imposta(r, d);
    } else {
      r = aggiungi(d);
      trailer['Info'] = r;
    }
  }
}

String romano(int n) {
  if (n <= 0 || n > 4999) return '$n';
  const v = [1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1];
  const s = ['m', 'cm', 'd', 'cd', 'c', 'xc', 'l', 'xl', 'x', 'ix', 'v', 'iv', 'i'];
  final b = StringBuffer();
  for (var i = 0; i < v.length; i++) {
    while (n >= v[i]) {
      b.write(s[i]);
      n -= v[i];
    }
  }
  return b.toString();
}

/// a, b, … z, aa, bb, … (come in §12.4.2)
String lettere(int n) {
  if (n <= 0) return '';
  final c = String.fromCharCode(0x61 + (n - 1) % 26);
  return c * ((n - 1) ~/ 26 + 1);
}

/// Data nel formato PDF: D:AAAAMMGGHHmmSS+HH'mm'
String dataPdf(DateTime t) {
  String d2(int v) => v.toString().padLeft(2, '0');
  final off = t.timeZoneOffset;
  final segno = off.isNegative ? '-' : '+';
  final h = off.inHours.abs(), m = off.inMinutes.abs() % 60;
  return "D:${t.year}${d2(t.month)}${d2(t.day)}${d2(t.hour)}${d2(t.minute)}${d2(t.second)}$segno${d2(h)}'${d2(m)}'";
}

DateTime? leggiDataPdf(String s) {
  final m = RegExp(r"^(?:D:)?(\d{4})(\d{2})?(\d{2})?(\d{2})?(\d{2})?(\d{2})?([+\-Z])?(\d{2})?'?(\d{2})?").firstMatch(s.trim());
  if (m == null) return null;
  int g(int i, int d) => m.group(i) == null ? d : int.parse(m.group(i)!);
  var t = DateTime.utc(g(1, 2000), g(2, 1), g(3, 1), g(4, 0), g(5, 0), g(6, 0));
  final z = m.group(7);
  if (z == '+' || z == '-') {
    final off = Duration(hours: g(8, 0), minutes: g(9, 0));
    t = z == '+' ? t.subtract(off) : t.add(off);
  } else if (z == null) {
    return DateTime(g(1, 2000), g(2, 1), g(3, 1), g(4, 0), g(5, 0), g(6, 0));
  }
  return t.toLocal();
}
