// Filtri degli stream (§7.4): decodifica e codifica.
//
// I filtri di immagine (DCTDecode, JPXDecode, CCITTFaxDecode, JBIG2Decode)
// non si decodificano qui: quei dati restano com'erano e li legge il
// visualizzatore nativo o il decodificatore di immagini.

import 'dart:io' show ZLibDecoder, ZLibEncoder;
import 'dart:typed_data';

import 'oggetti.dart';

const filtriImmagine = {'DCTDecode', 'DCT', 'JPXDecode', 'CCITTFaxDecode', 'CCF', 'JBIG2Decode'};

class _Raccogli implements Sink<List<int>> {
  final BytesBuilder b = BytesBuilder(copy: false);
  @override
  void add(List<int> data) => b.add(data);
  @override
  void close() {}
}

/// Decompressione zlib tollerante: se i dati sono danneggiati restituisce quanto è stato possibile leggere.
Uint8List inflate(Uint8List dati) {
  if (dati.isEmpty) return Uint8List(0);
  final haIntestazione = dati.length >= 2 && (dati[0] & 0x0F) == 8 && ((dati[0] << 8) | dati[1]) % 31 == 0;
  Uint8List prova(bool raw, Uint8List d) {
    final r = _Raccogli();
    final s = ZLibDecoder(raw: raw).startChunkedConversion(r);
    try {
      // a pezzi, così un errore in fondo non fa perdere l'inizio
      const pezzo = 16384;
      for (var i = 0; i < d.length; i += pezzo) {
        s.add(Uint8List.sublistView(d, i, i + pezzo > d.length ? d.length : i + pezzo));
      }
      s.close();
    } catch (_) {}
    return r.b.toBytes();
  }

  if (haIntestazione) {
    final out = prova(false, dati);
    if (out.isNotEmpty) return out;
    return prova(true, Uint8List.sublistView(dati, 2));
  }
  final out = prova(true, dati);
  if (out.isNotEmpty) return out;
  return prova(false, dati);
}

Uint8List deflate(Uint8List dati, {int livello = 6}) =>
    Uint8List.fromList(ZLibEncoder(level: livello).convert(dati));

List<String> nomiFiltri(PdfDizionario d) {
  final f = d['Filter'] ?? d['F'];
  if (f is PdfNome) return [f.nome];
  if (f is PdfArray) return f.elementi.whereType<PdfNome>().map((n) => n.nome).toList();
  return const [];
}

List<PdfDizionario?> parametriFiltri(PdfDizionario d, int n, PdfOggetto? Function(PdfOggetto?) risolvi) {
  final p = risolvi(d['DecodeParms'] ?? d['DP']);
  if (p is PdfDizionario) return [p, ...List.filled(n > 0 ? n - 1 : 0, null)];
  if (p is PdfArray) {
    return List.generate(n, (i) {
      if (i >= p.length) return null;
      final v = risolvi(p[i]);
      return v is PdfDizionario ? v : null;
    });
  }
  return List.filled(n, null);
}

/// Applica i filtri di decodifica. Se [fermaAImmagini] è vero, si ferma al primo filtro di immagine
/// e lo restituisce in [filtroRimasto].
class Decodificato {
  final Uint8List dati;
  final String? filtroRimasto;
  final PdfDizionario? parametriRimasti;
  Decodificato(this.dati, [this.filtroRimasto, this.parametriRimasti]);
}

Decodificato decodifica(Uint8List grezzo, List<String> filtri, List<PdfDizionario?> parametri) {
  var d = grezzo;
  for (var i = 0; i < filtri.length; i++) {
    final f = filtri[i];
    final p = i < parametri.length ? parametri[i] : null;
    switch (f) {
      case 'FlateDecode':
      case 'Fl':
        d = _predittore(inflate(d), p);
      case 'LZWDecode':
      case 'LZW':
        final ec = p?['EarlyChange'].intero ?? 1;
        d = _predittore(lzwDecodifica(d, ec), p);
      case 'ASCIIHexDecode':
      case 'AHx':
        d = esaDecodifica(d);
      case 'ASCII85Decode':
      case 'A85':
        d = a85Decodifica(d);
      case 'RunLengthDecode':
      case 'RL':
        d = rlDecodifica(d);
      case 'Crypt':
        break; // gestito dalla cifratura del documento
      default:
        return Decodificato(d, f, p);
    }
  }
  return Decodificato(d);
}

// ---------------------------------------------------------------------------
// Predittori PNG e TIFF (§7.4.4.4)

Uint8List _predittore(Uint8List d, PdfDizionario? p) {
  if (p == null) return d;
  final pred = p['Predictor'].intero ?? 1;
  if (pred <= 1) return d;
  final colori = p['Colors'].intero ?? 1;
  final bpc = p['BitsPerComponent'].intero ?? 8;
  final colonne = p['Columns'].intero ?? 1;
  final bpp = ((colori * bpc) + 7) ~/ 8;
  final riga = (colori * bpc * colonne + 7) ~/ 8;
  if (pred == 2) {
    if (bpc != 8) return d; // TIFF con bpc diversi da 8: raro, lasciato com'è
    final out = Uint8List.fromList(d);
    for (var r = 0; r + riga <= out.length; r += riga) {
      for (var i = bpp; i < riga; i++) {
        out[r + i] = (out[r + i] + out[r + i - bpp]) & 0xFF;
      }
    }
    return out;
  }
  // PNG: ogni riga preceduta da un byte di tipo
  final out = BytesBuilder(copy: false);
  var prec = Uint8List(riga);
  var i = 0;
  while (i < d.length) {
    final tipo = d[i++];
    final cur = Uint8List(riga);
    final n = (d.length - i) < riga ? d.length - i : riga;
    cur.setRange(0, n, d, i);
    i += riga;
    switch (tipo) {
      case 1:
        for (var k = bpp; k < riga; k++) {
          cur[k] = (cur[k] + cur[k - bpp]) & 0xFF;
        }
      case 2:
        for (var k = 0; k < riga; k++) {
          cur[k] = (cur[k] + prec[k]) & 0xFF;
        }
      case 3:
        for (var k = 0; k < riga; k++) {
          final a = k >= bpp ? cur[k - bpp] : 0;
          cur[k] = (cur[k] + ((a + prec[k]) >> 1)) & 0xFF;
        }
      case 4:
        for (var k = 0; k < riga; k++) {
          final a = k >= bpp ? cur[k - bpp] : 0;
          final b = prec[k];
          final c = k >= bpp ? prec[k - bpp] : 0;
          final pp = a + b - c;
          final pa = (pp - a).abs(), pb = (pp - b).abs(), pc = (pp - c).abs();
          final pr = (pa <= pb && pa <= pc) ? a : (pb <= pc ? b : c);
          cur[k] = (cur[k] + pr) & 0xFF;
        }
    }
    out.add(cur);
    prec = cur;
  }
  return out.toBytes();
}

/// Applica il predittore PNG "Up" in codifica (per gli stream di riferimenti incrociati).
Uint8List predittorePngSu(Uint8List d, int colonne) {
  final out = BytesBuilder(copy: false);
  var prec = Uint8List(colonne);
  for (var r = 0; r < d.length; r += colonne) {
    final cur = Uint8List.sublistView(d, r, r + colonne);
    final riga = Uint8List(colonne + 1);
    riga[0] = 2;
    for (var k = 0; k < colonne; k++) {
      riga[k + 1] = (cur[k] - prec[k]) & 0xFF;
    }
    out.add(riga);
    prec = cur;
  }
  return out.toBytes();
}

// ---------------------------------------------------------------------------

Uint8List lzwDecodifica(Uint8List d, int earlyChange) {
  final out = BytesBuilder(copy: false);
  final tabella = <Uint8List>[for (var i = 0; i < 256; i++) Uint8List.fromList([i]), Uint8List(0), Uint8List(0)];
  var bit = 9;
  var buffer = 0, nbit = 0, i = 0;
  Uint8List? prec;
  while (true) {
    while (nbit < bit && i < d.length) {
      buffer = (buffer << 8) | d[i++];
      nbit += 8;
    }
    if (nbit < bit) break;
    final codice = (buffer >> (nbit - bit)) & ((1 << bit) - 1);
    nbit -= bit;
    buffer &= (1 << nbit) - 1;
    if (codice == 256) {
      tabella.length = 258;
      bit = 9;
      prec = null;
      continue;
    }
    if (codice == 257) break;
    Uint8List voce;
    if (codice < tabella.length) {
      voce = tabella[codice];
      if (prec != null) tabella.add(Uint8List.fromList([...prec, voce[0]]));
    } else if (prec != null) {
      voce = Uint8List.fromList([...prec, prec[0]]);
      tabella.add(voce);
    } else {
      break;
    }
    out.add(voce);
    prec = voce;
    if (tabella.length + earlyChange >= (1 << bit) && bit < 12) bit++;
  }
  return out.toBytes();
}

Uint8List esaDecodifica(Uint8List d) {
  final out = <int>[];
  int? alto;
  for (final c in d) {
    if (c == 0x3E) break;
    int? v;
    if (c >= 0x30 && c <= 0x39) v = c - 0x30;
    if (c >= 0x41 && c <= 0x46) v = c - 0x37;
    if (c >= 0x61 && c <= 0x66) v = c - 0x57;
    if (v == null) continue;
    if (alto == null) {
      alto = v;
    } else {
      out.add((alto << 4) | v);
      alto = null;
    }
  }
  if (alto != null) out.add(alto << 4);
  return Uint8List.fromList(out);
}

Uint8List a85Decodifica(Uint8List d) {
  final out = BytesBuilder(copy: false);
  final gruppo = <int>[];
  var i = 0;
  if (d.length >= 2 && d[0] == 0x3C && d[1] == 0x7E) i = 2;
  void emetti(int n) {
    var v = 0;
    for (var k = 0; k < 5; k++) {
      v = v * 85 + (k < gruppo.length ? gruppo[k] : 84);
    }
    final b = [(v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF];
    out.add(b.sublist(0, n));
  }

  for (; i < d.length; i++) {
    final c = d[i];
    if (c == 0x7E) break;
    if (c == 0x7A && gruppo.isEmpty) {
      out.add([0, 0, 0, 0]);
      continue;
    }
    if (c < 0x21 || c > 0x75) continue;
    gruppo.add(c - 0x21);
    if (gruppo.length == 5) {
      emetti(4);
      gruppo.clear();
    }
  }
  if (gruppo.length > 1) emetti(gruppo.length - 1);
  return out.toBytes();
}

Uint8List rlDecodifica(Uint8List d) {
  final out = BytesBuilder(copy: false);
  var i = 0;
  while (i < d.length) {
    final n = d[i++];
    if (n == 128) break;
    if (n < 128) {
      final fine = (i + n + 1) > d.length ? d.length : i + n + 1;
      out.add(Uint8List.sublistView(d, i, fine));
      i += n + 1;
    } else if (i < d.length) {
      out.add(List.filled(257 - n, d[i++]));
    }
  }
  return out.toBytes();
}
