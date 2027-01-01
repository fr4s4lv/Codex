// Riduzione delle dimensioni dei PDF: immagini ricampionate e ricompresse, stream compressi al massimo,
// oggetti inutili tolti (il salvataggio completo tiene solo gli oggetti raggiungibili).

import 'dart:math' as math;
import 'dart:typed_data';

import 'documento.dart';
import 'elementi.dart';
import 'filtri.dart';
import 'jpeg.dart';
import 'oggetti.dart';
import 'pagine.dart';

typedef DecodificaJpeg = Future<(int, int, Uint8List)?> Function(Uint8List jpeg);

class OpzioniOttimizza {
  /// Risoluzione massima delle immagini (punti per pollice sulla pagina); 0 = non ricampionare.
  final int dpi;
  final int qualita;
  final bool immagini, comprimiStream, togliMetadati, togliMiniature;
  const OpzioniOttimizza({this.dpi = 150, this.qualita = 75, this.immagini = true, this.comprimiStream = true, this.togliMetadati = false, this.togliMiniature = true});

  static const schermo = OpzioniOttimizza(dpi: 110, qualita: 60);
  static const equilibrata = OpzioniOttimizza(dpi: 150, qualita: 75);
  static const stampa = OpzioniOttimizza(dpi: 300, qualita: 85);
}

class RapportoOttimizza {
  int immaginiRidotte = 0, streamCompressi = 0;
  int byteImmaginiPrima = 0, byteImmaginiDopo = 0;
}

extension Ottimizza on PdfDocumento {
  /// Per ogni immagine (numero dell'oggetto) la larghezza minima in punti con cui compare sulle pagine.
  Map<int, double> _larghezzeMostrate() {
    final out = <int, double>{};
    final pg = pagine();
    for (var p = 0; p < pg.length; p++) {
      final xo = dizionario(pg[p].risorse['XObject']);
      if (xo == null) continue;
      List<ElementoPagina> el;
      try {
        el = elementi(p);
      } catch (_) {
        continue;
      }
      for (final e in el) {
        if (e.tipo != TipoElemento.immagine) continue;
        final r = xo[e.nomeRisorsa ?? ''];
        if (r is! PdfRif) continue;
        final m = e.matrice;
        final larg = math.max(math.sqrt(m.a * m.a + m.b * m.b), math.sqrt(m.c * m.c + m.d * m.d));
        // si tiene la comparsa più grande: la risoluzione deve bastare per quella
        out[r.numero] = math.max(out[r.numero] ?? 0, larg);
      }
    }
    return out;
  }

  Future<RapportoOttimizza> ottimizza(OpzioniOttimizza o, {DecodificaJpeg? decodificaJpeg}) async {
    final rap = RapportoOttimizza();
    if (o.immagini) {
      final mostrate = _larghezzeMostrate();
      for (final e in mostrate.entries) {
        final rif = PdfRif(e.key);
        final s = risolvi(rif);
        if (s is! PdfStream) continue;
        try {
          if (await _ottimizzaImmagine(rif, s, e.value, o, decodificaJpeg, rap)) rap.immaginiRidotte++;
        } catch (_) {}
      }
    }
    if (o.togliMiniature) {
      for (final pg in pagine()) {
        if (pg.diz.contiene('Thumb')) pg.modifica((d) => d.rimuovi('Thumb'));
      }
    }
    if (o.togliMetadati) {
      final cat = radice!.copia();
      if (cat.contiene('Metadata')) {
        cat.rimuovi('Metadata');
        imposta(trailer['Root'] as PdfRif, cat);
      }
    }
    if (o.comprimiStream) {
      for (final n in raggiungibili().toList()) {
        final rif = PdfRif(n);
        final s = risolvi(rif);
        if (s is! PdfStream) continue;
        final d = s.dizionario;
        if (d.nome('Type') == 'XRef' || d.nome('Type') == 'ObjStm' || d.nome('Type') == 'Sig' || d.contiene('ByteRange')) continue;
        final filtri = nomiFiltri(d);
        if (filtri.isNotEmpty) continue; // già compresso
        if (s.grezzo.length < 64) continue;
        final c = deflate(s.grezzo, livello: 9);
        if (c.length >= s.grezzo.length * 0.95) continue;
        final nd = d.copia();
        nd['Filter'] = const PdfNome('FlateDecode');
        nd['Length'] = PdfNumero(c.length);
        imposta(rif, PdfStream(nd, c));
        rap.streamCompressi++;
      }
    }
    return rap;
  }

  Future<bool> _ottimizzaImmagine(PdfRif rif, PdfStream s, double larghezzaPunti, OpzioniOttimizza o, DecodificaJpeg? decJpeg, RapportoOttimizza rap) async {
    final d = s.dizionario;
    if (risolvi(d['ImageMask']).booleano == true) return false;
    if (d.contiene('Decode') || d.contiene('Mask')) return false;
    final w = risolvi(d['Width']).intero ?? 0, h = risolvi(d['Height']).intero ?? 0;
    if (w < 64 || h < 64) return false;
    final bpc = risolvi(d['BitsPerComponent']).intero ?? 8;
    final cs = risolvi(d['ColorSpace']);
    String? nomeCs = cs is PdfNome ? cs.nome : null;
    if (cs is PdfArray && cs.length > 1 && risolvi(cs[0]).nomeStr == 'ICCBased') {
      final icc = risolvi(cs[1]);
      final n = icc is PdfStream ? risolvi(icc.dizionario['N']).intero : null;
      nomeCs = switch (n) { 1 => 'DeviceGray', 3 => 'DeviceRGB', _ => null };
    }
    if (nomeCs != 'DeviceRGB' && nomeCs != 'DeviceGray') return false;
    final canali = nomeCs == 'DeviceGray' ? 1 : 3;
    // nuove misure
    var nw = w, nh = h;
    if (o.dpi > 0 && larghezzaPunti > 0) {
      final dpiAttuale = w / (larghezzaPunti / 72);
      if (dpiAttuale > o.dpi * 1.15) {
        final f = o.dpi / dpiAttuale;
        nw = math.max(1, (w * f).round());
        nh = math.max(1, (h * f).round());
      }
    }
    final dec = datiStreamImmagine(s);
    Uint8List? px;
    if (dec.filtroRimasto == 'DCTDecode') {
      if (nw == w && nh == h) return false; // JPEG già compresso e non da ridurre: si lascia com'è (nessuna perdita in più)
      if (decJpeg == null) return false;
      final r = await decJpeg(dec.dati);
      if (r == null || r.$1 != w || r.$2 != h) return false;
      final rgba = r.$3;
      px = Uint8List(w * h * canali);
      for (var i = 0; i < w * h; i++) {
        if (canali == 1) {
          px[i] = rgba[i * 4];
        } else {
          px[i * 3] = rgba[i * 4];
          px[i * 3 + 1] = rgba[i * 4 + 1];
          px[i * 3 + 2] = rgba[i * 4 + 2];
        }
      }
    } else if (dec.filtroRimasto == null && bpc == 8) {
      if (dec.dati.length < w * h * canali) return false;
      px = Uint8List.sublistView(dec.dati, 0, w * h * canali);
    } else {
      return false;
    }
    final ridotti = (nw == w && nh == h) ? px : riduci(px, w, h, canali, nw, nh);
    final jpeg = codificaJpeg(nw, nh, ridotti, canali, qualita: o.qualita);
    if (jpeg.length >= s.grezzo.length * 0.9) return false;
    final nd = d.copia();
    nd['Width'] = PdfNumero(nw);
    nd['Height'] = PdfNumero(nh);
    nd['BitsPerComponent'] = const PdfNumero(8);
    nd['ColorSpace'] = PdfNome(nomeCs!);
    nd['Filter'] = const PdfNome('DCTDecode');
    nd.rimuovi('DecodeParms');
    nd.rimuovi('DL');
    nd['Length'] = PdfNumero(jpeg.length);
    rap.byteImmaginiPrima += s.grezzo.length;
    rap.byteImmaginiDopo += jpeg.length;
    imposta(rif, PdfStream(nd, jpeg));
    return true;
  }
}
