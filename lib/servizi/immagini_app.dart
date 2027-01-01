import 'dart:typed_data';
import 'dart:ui' as ui;

import '../motore.dart';
import '../motore/immagini.dart';

/// Decodifica qualunque immagine che il sistema sa leggere (HEIC, WebP, GIF, BMP, PNG interlacciati…) in pixel RGBA,
/// riducendola se più grande di [latoMassimo].
Future<(int, int, Uint8List)?> rgbaDa(Uint8List dati, {int latoMassimo = 4000}) async {
  try {
    final buf = await ui.ImmutableBuffer.fromUint8List(dati);
    final desc = await ui.ImageDescriptor.encoded(buf);
    var w = desc.width, h = desc.height;
    if (w > latoMassimo || h > latoMassimo) {
      final s = latoMassimo / (w > h ? w : h);
      w = (w * s).round();
      h = (h * s).round();
    }
    final codec = await desc.instantiateCodec(targetWidth: w, targetHeight: h);
    final f = await codec.getNextFrame();
    final bd = await f.image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
    final iw = f.image.width, ih = f.image.height;
    f.image.dispose();
    if (bd == null) return null;
    return (iw, ih, bd.buffer.asUint8List());
  } catch (_) {
    return null;
  }
}

/// Immagine pronta per il motore: i byte originali (JPEG e PNG semplici) o i pixel decodificati.
class ImmaginePronta {
  final Uint8List? dati;
  final (int, int, Uint8List)? rgba;
  const ImmaginePronta({this.dati, this.rgba});
  int get larghezza => rgba?.$1 ?? misureImmagine(dati!)!.$1;
  int get altezza => rgba?.$2 ?? misureImmagine(dati!)!.$2;

  /// Inserisce l'immagine nel documento (operazione sincrona, da usare dentro una modifica annullabile).
  ImmaginePdf? nel(PdfDocumento doc) => dati != null ? doc.immagineDaFile(dati!) : doc.immagineRgba(rgba!.$1, rgba!.$2, rgba!.$3);
}

Future<ImmaginePronta?> preparaImmagine(Uint8List dati) async {
  if (dati.length > 3 && dati[0] == 0xFF && dati[1] == 0xD8 && misureImmagine(dati) != null) return ImmaginePronta(dati: dati);
  if (dati.length > 8 && dati[0] == 0x89 && dati[1] == 0x50 && PdfDocumento.nuovo().immaginePng(dati) != null) return ImmaginePronta(dati: dati);
  final r = await rgbaDa(dati);
  return r == null ? null : ImmaginePronta(rgba: r);
}

const estensioniImmagini = ['jpg', 'jpeg', 'png', 'heic', 'heif', 'webp', 'gif', 'bmp', 'tif', 'tiff'];
