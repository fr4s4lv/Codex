// Immagini nel PDF (§8.9): JPEG incorporati così come sono, PNG con i predittori del PDF,
// pixel RGBA con la trasparenza in una maschera morbida (SMask).

import 'dart:typed_data';

import 'documento.dart';
import 'filtri.dart';
import 'oggetti.dart';

class ImmaginePdf {
  final PdfRif rif;
  final int larghezza, altezza;
  ImmaginePdf(this.rif, this.larghezza, this.altezza);
  double get proporzione => altezza == 0 ? 1 : larghezza / altezza;
}

/// Misure e componenti di un JPEG (dal marcatore SOF).
(int, int, int, bool)? _infoJpeg(Uint8List d) {
  if (d.length < 4 || d[0] != 0xFF || d[1] != 0xD8) return null;
  var i = 2;
  var adobe = false;
  while (i + 9 < d.length) {
    if (d[i] != 0xFF) {
      i++;
      continue;
    }
    final m = d[i + 1];
    if (m == 0xFF) {
      i++;
      continue;
    }
    if (m == 0xD8 || m == 0x01 || (m >= 0xD0 && m <= 0xD7)) {
      i += 2;
      continue;
    }
    final l = (d[i + 2] << 8) | d[i + 3];
    if (m == 0xEE && i + 9 < d.length && String.fromCharCodes(d.sublist(i + 4, i + 9)) == 'Adobe') adobe = true;
    if ((m >= 0xC0 && m <= 0xC3) || (m >= 0xC5 && m <= 0xC7) || (m >= 0xC9 && m <= 0xCB) || (m >= 0xCD && m <= 0xCF)) {
      final h = (d[i + 5] << 8) | d[i + 6];
      final w = (d[i + 7] << 8) | d[i + 8];
      final c = d[i + 9];
      return (w, h, c, adobe);
    }
    i += 2 + l;
  }
  return null;
}

extension Immagini on PdfDocumento {
  /// Aggiunge un JPEG senza ricomprimerlo (qualità invariata).
  ImmaginePdf? immagineJpeg(Uint8List dati) {
    final info = _infoJpeg(dati);
    if (info == null) return null;
    final (w, h, c, adobe) = info;
    final diz = PdfDizionario({
      'Type': const PdfNome('XObject'),
      'Subtype': const PdfNome('Image'),
      'Width': PdfNumero(w),
      'Height': PdfNumero(h),
      'ColorSpace': PdfNome(c == 1 ? 'DeviceGray' : (c == 4 ? 'DeviceCMYK' : 'DeviceRGB')),
      'BitsPerComponent': const PdfNumero(8),
      'Filter': const PdfNome('DCTDecode'),
      'Length': PdfNumero(dati.length),
    });
    // i JPEG CMYK di Photoshop hanno i valori invertiti
    if (c == 4 && adobe) diz['Decode'] = PdfArray.numeri([1, 0, 1, 0, 1, 0, 1, 0]);
    return ImmaginePdf(aggiungi(PdfStream(diz, dati)), w, h);
  }

  /// Aggiunge un PNG. Null se il formato richiede una decodifica completa (interlacciato, trasparenza a tavolozza):
  /// in quel caso l'app passa i pixel con [immagineRgba].
  ImmaginePdf? immaginePng(Uint8List d) {
    if (d.length < 33 || d[0] != 0x89 || d[1] != 0x50) return null;
    var i = 8;
    int w = 0, h = 0, bit = 8, tipo = 0, interlacciato = 0;
    Uint8List? tavolozza;
    var trasparenza = false;
    final idat = BytesBuilder(copy: false);
    while (i + 8 <= d.length) {
      final l = (d[i] << 24) | (d[i + 1] << 16) | (d[i + 2] << 8) | d[i + 3];
      final t = String.fromCharCodes(d.sublist(i + 4, i + 8));
      final dati = Uint8List.sublistView(d, i + 8, (i + 8 + l).clamp(0, d.length));
      switch (t) {
        case 'IHDR':
          w = (dati[0] << 24) | (dati[1] << 16) | (dati[2] << 8) | dati[3];
          h = (dati[4] << 24) | (dati[5] << 16) | (dati[6] << 8) | dati[7];
          bit = dati[8];
          tipo = dati[9];
          interlacciato = dati[12];
        case 'PLTE':
          tavolozza = Uint8List.fromList(dati);
        case 'tRNS':
          trasparenza = true;
        case 'IDAT':
          idat.add(dati);
        case 'IEND':
          i = d.length;
          continue;
      }
      i += 12 + l;
    }
    if (w <= 0 || h <= 0 || interlacciato != 0 || trasparenza || bit > 8 && (tipo == 3)) return null;
    final compresso = idat.toBytes();
    final colori = switch (tipo) { 0 => 1, 2 => 3, 3 => 1, 4 => 2, 6 => 4, _ => 0 };
    if (colori == 0) return null;
    if (tipo == 0 || tipo == 2 || tipo == 3) {
      final diz = PdfDizionario({
        'Type': const PdfNome('XObject'),
        'Subtype': const PdfNome('Image'),
        'Width': PdfNumero(w),
        'Height': PdfNumero(h),
        'BitsPerComponent': PdfNumero(bit),
        'Filter': const PdfNome('FlateDecode'),
        'DecodeParms': PdfDizionario({'Predictor': const PdfNumero(15), 'Colors': PdfNumero(colori), 'BitsPerComponent': PdfNumero(bit), 'Columns': PdfNumero(w)}),
        'Length': PdfNumero(compresso.length),
      });
      if (tipo == 3) {
        if (tavolozza == null) return null;
        diz['ColorSpace'] = PdfArray([const PdfNome('Indexed'), const PdfNome('DeviceRGB'), PdfNumero(tavolozza.length ~/ 3 - 1), PdfStringa(tavolozza, esadecimale: true)]);
      } else {
        diz['ColorSpace'] = PdfNome(tipo == 0 ? 'DeviceGray' : 'DeviceRGB');
      }
      return ImmaginePdf(aggiungi(PdfStream(diz, compresso)), w, h);
    }
    // con canale alfa: si separano colore e trasparenza
    if (bit != 8) return null;
    final grezzi = decodifica(compresso, const ['FlateDecode'], [
      PdfDizionario({'Predictor': const PdfNumero(15), 'Colors': PdfNumero(colori), 'BitsPerComponent': const PdfNumero(8), 'Columns': PdfNumero(w)})
    ]).dati;
    final n = w * h;
    if (grezzi.length < n * colori) return null;
    final colore = Uint8List(n * (colori - 1));
    final alfa = Uint8List(n);
    for (var p = 0; p < n; p++) {
      for (var k = 0; k < colori - 1; k++) {
        colore[p * (colori - 1) + k] = grezzi[p * colori + k];
      }
      alfa[p] = grezzi[p * colori + colori - 1];
    }
    return _conMaschera(w, h, colore, colori - 1 == 1 ? 'DeviceGray' : 'DeviceRGB', alfa);
  }

  /// Pixel RGBA (8 bit per canale, non premoltiplicati).
  ImmaginePdf immagineRgba(int w, int h, Uint8List rgba) {
    final n = w * h;
    final rgb = Uint8List(n * 3);
    final alfa = Uint8List(n);
    var opaca = true;
    for (var p = 0; p < n; p++) {
      rgb[p * 3] = rgba[p * 4];
      rgb[p * 3 + 1] = rgba[p * 4 + 1];
      rgb[p * 3 + 2] = rgba[p * 4 + 2];
      alfa[p] = rgba[p * 4 + 3];
      if (alfa[p] != 255) opaca = false;
    }
    return _conMaschera(w, h, rgb, 'DeviceRGB', opaca ? null : alfa);
  }

  ImmaginePdf _conMaschera(int w, int h, Uint8List colore, String spazio, Uint8List? alfa) {
    final diz = PdfDizionario({
      'Type': const PdfNome('XObject'),
      'Subtype': const PdfNome('Image'),
      'Width': PdfNumero(w),
      'Height': PdfNumero(h),
      'ColorSpace': PdfNome(spazio),
      'BitsPerComponent': const PdfNumero(8),
    });
    if (alfa != null) {
      final m = nuovoStream(alfa,
          diz: PdfDizionario({
            'Type': const PdfNome('XObject'),
            'Subtype': const PdfNome('Image'),
            'Width': PdfNumero(w),
            'Height': PdfNumero(h),
            'ColorSpace': const PdfNome('DeviceGray'),
            'BitsPerComponent': const PdfNumero(8),
          }));
      diz['SMask'] = aggiungi(m);
    }
    return ImmaginePdf(aggiungi(nuovoStream(colore, diz: diz)), w, h);
  }

  /// JPEG o PNG riconosciuti dai primi byte; null per gli altri formati.
  ImmaginePdf? immagineDaFile(Uint8List d) {
    if (d.length > 3 && d[0] == 0xFF && d[1] == 0xD8) return immagineJpeg(d);
    if (d.length > 8 && d[0] == 0x89 && d[1] == 0x50 && d[2] == 0x4E && d[3] == 0x47) return immaginePng(d);
    return null;
  }
}

/// Misure di un'immagine dai primi byte (JPEG e PNG), senza decodificarla.
(int, int)? misureImmagine(Uint8List d) {
  if (d.length > 3 && d[0] == 0xFF && d[1] == 0xD8) {
    final i = _infoJpeg(d);
    return i == null ? null : (i.$1, i.$2);
  }
  if (d.length > 24 && d[0] == 0x89 && d[1] == 0x50) {
    return ((d[16] << 24) | (d[17] << 16) | (d[18] << 8) | d[19], (d[20] << 24) | (d[21] << 16) | (d[22] << 8) | d[23]);
  }
  return null;
}
