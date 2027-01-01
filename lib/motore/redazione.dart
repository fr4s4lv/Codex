// Redazione vera (§12.5.6.23): il contenuto sotto le aree segnate viene tolto dal file, non solo coperto.
// Testo, immagini (pixel anneriti), disegni, commenti e moduli contenuti nelle aree; poi il riquadro pieno.
// Pulizia dei dati nascosti: metadati, JavaScript, allegati, commenti, campi, testo invisibile, livelli.

import 'dart:math' as math;
import 'dart:typed_data';

import 'annotazioni.dart';
import 'contenuto.dart';
import 'documento.dart';
import 'elementi.dart';
import 'filtri.dart';
import 'font/testo_standard.dart';
import 'modifica_testo.dart' show togliGlifi;
import 'oggetti.dart';
import 'pagine.dart';
import 'scrittore.dart';
import 'struttura.dart';
import 'testo.dart';

/// Decodifica di un'immagine che il motore non legge da solo (JPEG, JPEG 2000…): restituisce i pixel RGBA.
typedef DecodificaImmagine = (int, int, Uint8List)? Function(Uint8List dati, String filtro);

/// Modelli di dati personali per la redazione automatica.
const modelliRedazione = {
  'Codice fiscale': r'\b[A-Z]{6}\d{2}[A-EHLMPR-T]\d{2}[A-Z]\d{3}[A-Z]\b',
  'Partita IVA': r'\b(?:IT)?\d{11}\b',
  'IBAN': r'\b[A-Z]{2}\d{2}(?:\s?[A-Z0-9]{4}){3,7}(?:\s?[A-Z0-9]{1,4})?\b',
  'Carta di credito': r'\b(?:\d[ -]?){13,19}\b',
  'Email': r'\b[\w.+-]+@[\w-]+\.[\w.-]+\b',
  'Telefono': r'(?:\+39\s?)?\b(?:3\d{2}|0\d{1,3})[\s./-]?\d{3,4}[\s./-]?\d{3,4}\b',
  'Data': r'\b\d{1,2}[/.-]\d{1,2}[/.-](?:\d{4}|\d{2})\b',
  'Targa': r'\b[A-Z]{2}\s?\d{3}\s?[A-Z]{2}\b',
};

extension Redazione on PdfDocumento {
  /// Segna un'area da redigere (annotazione Redact), che si applica con [applicaRedazioni].
  PdfRif segnaRedazione(int pagina, List<List<double>> quad, {Colore riempimento = Colore.nero, String? testo, String? autore}) {
    final p = pagine()[pagina];
    var r = Rettangolo(quad[0][0], quad[0][1], quad[0][0], quad[0][1]);
    for (final q in quad) {
      for (var i = 0; i + 1 < 8; i += 2) {
        r = r.unione(Rettangolo(q[i], q[i + 1], q[i], q[i + 1]));
      }
    }
    // aspetto: contorno rosso (come in Acrobat, prima di applicare)
    final ap = StringBuffer('0.86 0.15 0.12 RG 1 w ');
    for (final q in quad) {
      ap.write('${formatoNumero(q[4])} ${formatoNumero(q[5])} m ${formatoNumero(q[6])} ${formatoNumero(q[7])} l ${formatoNumero(q[2])} ${formatoNumero(q[3])} l ${formatoNumero(q[0])} ${formatoNumero(q[1])} l h S ');
    }
    final apR = aggiungi(nuovoStream(Uint8List.fromList(ap.toString().codeUnits),
        diz: PdfDizionario({'Type': const PdfNome('XObject'), 'Subtype': const PdfNome('Form'), 'BBox': r.comeArray()})));
    final d = PdfDizionario({
      'Type': const PdfNome('Annot'),
      'Subtype': const PdfNome('Redact'),
      'Rect': r.comeArray(),
      'QuadPoints': PdfArray.numeri([for (final q in quad) ...q]),
      'IC': riempimento.array,
      'C': const Colore(0.86, 0.15, 0.12).array,
      'P': p.rif,
      'F': const PdfNumero(4),
      'AP': PdfDizionario({'N': apR}),
      'M': PdfStringa.ascii(dataPdf(DateTime.now())),
      if (testo != null && testo.isNotEmpty) 'OverlayText': PdfStringa.testo(testo),
      if (autore != null && autore.isNotEmpty) 'T': PdfStringa.testo(autore),
    });
    final rif = aggiungi(d);
    final annots = array(p.diz['Annots']);
    p.modifica((x) => x['Annots'] = PdfArray([...?annots?.elementi, rif]));
    return rif;
  }

  /// Segna per la redazione tutte le occorrenze del testo (o dell'espressione regolare).
  int segnaRicerca(List<TestoPagina> testi, String domanda, {bool espressione = false, bool maiuscole = false, String? autore}) {
    var n = 0;
    for (var p = 0; p < testi.length; p++) {
      final t = testi[p];
      for (final (a, b) in cercaNelTesto(t.testo, domanda, espressione: espressione, maiuscole: maiuscole)) {
        final q = [for (final x in t.quadrilateri(a, b)) _quad(x)];
        if (q.isEmpty) continue;
        segnaRedazione(p, q, autore: autore);
        n++;
      }
    }
    return n;
  }

  List<double> _quad(List<Punto> q) => [q[3].x, q[3].y, q[2].x, q[2].y, q[0].x, q[0].y, q[1].x, q[1].y];

  /// Applica tutte le redazioni segnate. Restituisce il numero di aree applicate.
  int applicaRedazioni(List<TestoPagina> Function() testiAttuali, {DecodificaImmagine? decodifica}) {
    var totale = 0;
    final pg = pagine();
    for (var i = 0; i < pg.length; i++) {
      final aree = <(List<List<double>>, Colore, String?)>[];
      for (final r in pg[i].annotazioniRif) {
        final a = dizionario(r);
        if (a?.nome('Subtype') != 'Redact') continue;
        final qp = array(a!['QuadPoints']);
        List<List<double>> quad;
        if (qp != null && qp.length >= 8) {
          final v = [for (final e in qp.elementi) risolvi(e).reale ?? 0.0];
          quad = [for (var k = 0; k + 8 <= v.length; k += 8) v.sublist(k, k + 8)];
        } else {
          final rr = Rettangolo.da(risolvi(a['Rect']))!;
          quad = [[rr.x0, rr.y1, rr.x1, rr.y1, rr.x0, rr.y0, rr.x1, rr.y0]];
        }
        final ov = risolvi(a['OverlayText']);
        aree.add((quad, Colore.da(risolvi(a['IC'])) ?? Colore.nero, ov is PdfStringa ? ov.testo : null));
      }
      if (aree.isEmpty) continue;
      final rett = [
        for (final (q, _, _) in aree)
          for (final x in q) _riquadro(x)
      ];
      _redigiPagina(i, rett, decodifica);
      // riquadri pieni e testo sovrapposto
      final b = StringBuffer();
      for (final (q, c, t) in aree) {
        for (final x in q) {
          final r = _riquadro(x);
          b.writeln('${c.riempimento} ${formatoNumero(r.x0)} ${formatoNumero(r.y0)} ${formatoNumero(r.larghezza)} ${formatoNumero(r.altezza)} re f');
          if (t != null && t.isNotEmpty) {
            final dim = math.min(r.altezza * 0.7, 12.0);
            final lum = c.r * 0.3 + c.g * 0.59 + c.b * 0.11;
            b.writeln('BT /CxR ${formatoNumero(dim)} Tf ${lum < 0.5 ? '1 g' : '0 g'} ${formatoNumero(r.x0 + 2)} ${formatoNumero(r.y0 + (r.altezza - dim * 0.7) / 2)} Td ${stringaPdf(t)} Tj ET');
          }
        }
        totale++;
      }
      final p = pagine()[i];
      p.aggiungiRisorsa('Font', PdfDizionario({'Type': const PdfNome('Font'), 'Subtype': const PdfNome('Type1'), 'BaseFont': const PdfNome('Helvetica'), 'Encoding': const PdfNome('WinAnsiEncoding')}), prefisso: 'CxR');
      // il nome della risorsa dev'essere proprio CxR
      final ris = p.risorse.copia();
      final f = dizionario(ris['Font'])?.copia() ?? PdfDizionario();
      f['CxR'] = PdfDizionario({'Type': const PdfNome('Font'), 'Subtype': const PdfNome('Type1'), 'BaseFont': const PdfNome('Helvetica'), 'Encoding': const PdfNome('WinAnsiEncoding')});
      ris['Font'] = f;
      p.modifica((d) => d['Resources'] = ris);
      p.aggiungiContenuto(Uint8List.fromList(b.toString().codeUnits));
      // si tolgono le annotazioni di redazione e quelle che cadono nelle aree
      final annots = array(p.diz['Annots']);
      if (annots != null) {
        final restano = <PdfOggetto>[];
        for (final e in annots.elementi) {
          final a = dizionario(e);
          final r = Rettangolo.da(risolvi(a?['Rect']));
          final tipo = a?.nome('Subtype');
          if (tipo == 'Redact' || (r != null && rett.any((x) => x.sovrapposto(r)) && tipo != 'Popup')) {
            if (e is PdfRif) elimina(e);
            continue;
          }
          restano.add(e);
        }
        p.modifica((d) => d['Annots'] = restano.isEmpty ? null : PdfArray(restano));
      }
    }
    return totale;
  }

  Rettangolo _riquadro(List<double> q) {
    final xs = [q[0], q[2], q[4], q[6]], ys = [q[1], q[3], q[5], q[7]];
    return Rettangolo(xs.reduce(math.min), ys.reduce(math.min), xs.reduce(math.max), ys.reduce(math.max));
  }

  void _redigiPagina(int i, List<Rettangolo> aree, DecodificaImmagine? decodifica) {
    // 1. i moduli (Form XObject) nelle aree si sciolgono nel contenuto della pagina, così anche il loro testo si può togliere
    for (var giro = 0; giro < 4; giro++) {
      final el = elementi(i).where((e) => e.tipo == TipoElemento.modulo && aree.any((a) => a.sovrapposto(e.riquadro))).toList();
      if (el.isEmpty) break;
      espandiModulo(i, el.last);
    }
    // 2. testo
    final p = pagine()[i];
    final t = EstrattoreTesto(this).estrai(p);
    final via = <int>{};
    for (var k = 0; k < t.glifi.length; k++) {
      final r = t.glifi[k].riquadro;
      final cx = (r.x0 + r.x1) / 2, cy = (r.y0 + r.y1) / 2;
      if (aree.any((a) => a.contiene(cx, cy) || (a.sovrapposto(r) && _sovrapposizione(a, r) > 0.3))) via.add(k);
    }
    if (via.isNotEmpty) p.impostaOperazioni(togliGlifi(p.operazioni(), t.glifi, via));
    // 3. disegni interamente dentro le aree
    var el = elementi(i);
    for (final e in el.reversed) {
      if (e.tipo == TipoElemento.tracciato && aree.any((a) => a.contiene(e.riquadro.x0, e.riquadro.y0) && a.contiene(e.riquadro.x1, e.riquadro.y1))) {
        eliminaElemento(i, e);
      }
    }
    // 4. immagini: i pixel sotto le aree diventano neri
    el = elementi(i);
    for (final e in el.reversed) {
      if (e.tipo != TipoElemento.immagine && e.tipo != TipoElemento.immagineInLinea) continue;
      final toccate = aree.where((a) => a.sovrapposto(e.riquadro)).toList();
      if (toccate.isEmpty) continue;
      if (toccate.any((a) => a.contiene(e.riquadro.x0, e.riquadro.y0) && a.contiene(e.riquadro.x1, e.riquadro.y1))) {
        eliminaElemento(i, e);
        continue;
      }
      _annerisciImmagine(i, e, toccate, decodifica);
    }
  }

  double _sovrapposizione(Rettangolo a, Rettangolo b) {
    final x = math.max(0.0, math.min(a.x1, b.x1) - math.max(a.x0, b.x0));
    final y = math.max(0.0, math.min(a.y1, b.y1) - math.max(a.y0, b.y0));
    final area = b.larghezza * b.altezza;
    return area <= 0 ? 0 : x * y / area;
  }

  void _annerisciImmagine(int pagina, ElementoPagina e, List<Rettangolo> aree, DecodificaImmagine? decodifica) {
    final p = pagine()[pagina];
    PdfStream? s;
    if (e.tipo == TipoElemento.immagine) {
      final xo = dizionario(p.risorse['XObject']);
      final x = risolvi(xo?[e.nomeRisorsa ?? '']);
      if (x is PdfStream) s = x;
    }
    if (s == null) {
      // immagine in linea: la si toglie (è piccola) e resta il riquadro nero
      eliminaElemento(pagina, e);
      return;
    }
    final d = s.dizionario;
    final w = risolvi(d['Width']).intero ?? 0, h = risolvi(d['Height']).intero ?? 0;
    if (w <= 0 || h <= 0) return;
    Uint8List? rgba;
    final dec = datiStreamImmagine(s);
    final bpc = risolvi(d['BitsPerComponent']).intero ?? 8;
    final cs = risolvi(d['ColorSpace']);
    final nomeCs = cs is PdfNome ? cs.nome : (cs is PdfArray && cs.length > 0 ? risolvi(cs[0]).nomeStr : null);
    if (dec.filtroRimasto == null && bpc == 8 && (nomeCs == 'DeviceRGB' || nomeCs == 'DeviceGray' || nomeCs == 'DeviceCMYK')) {
      final comp = nomeCs == 'DeviceRGB' ? 3 : (nomeCs == 'DeviceGray' ? 1 : 4);
      final px = dec.dati;
      if (px.length >= w * h * comp) {
        rgba = Uint8List(w * h * 4);
        for (var k = 0; k < w * h; k++) {
          int r, g, b;
          if (comp == 1) {
            r = g = b = px[k];
          } else if (comp == 3) {
            r = px[3 * k];
            g = px[3 * k + 1];
            b = px[3 * k + 2];
          } else {
            final kk = px[4 * k + 3];
            r = 255 - math.min(255, px[4 * k] + kk);
            g = 255 - math.min(255, px[4 * k + 1] + kk);
            b = 255 - math.min(255, px[4 * k + 2] + kk);
          }
          rgba[4 * k] = r;
          rgba[4 * k + 1] = g;
          rgba[4 * k + 2] = b;
          rgba[4 * k + 3] = 255;
        }
      }
    } else if (decodifica != null && dec.filtroRimasto != null) {
      final r = decodifica(dec.dati, dec.filtroRimasto!);
      if (r != null && r.$1 == w && r.$2 == h) rgba = r.$3;
    }
    if (rgba == null) {
      // formato non decodificabile: per sicurezza l'immagine si toglie del tutto
      eliminaElemento(pagina, e);
      return;
    }
    // aree nello spazio dell'immagine (quadrato unitario → pixel, y verso il basso)
    final inv = e.matrice.inversa();
    if (inv == null) return;
    for (final a in aree) {
      final punti = [inv.applica(a.x0, a.y0), inv.applica(a.x1, a.y0), inv.applica(a.x1, a.y1), inv.applica(a.x0, a.y1)];
      final u0 = punti.map((q) => q.$1).reduce(math.min), u1 = punti.map((q) => q.$1).reduce(math.max);
      final v0 = punti.map((q) => q.$2).reduce(math.min), v1 = punti.map((q) => q.$2).reduce(math.max);
      final x0 = (u0 * w).floor().clamp(0, w), x1 = (u1 * w).ceil().clamp(0, w);
      final y0 = ((1 - v1) * h).floor().clamp(0, h), y1 = ((1 - v0) * h).ceil().clamp(0, h);
      for (var y = y0; y < y1; y++) {
        for (var x = x0; x < x1; x++) {
          final k = 4 * (y * w + x);
          rgba[k] = 0;
          rgba[k + 1] = 0;
          rgba[k + 2] = 0;
        }
      }
    }
    final rgb = Uint8List(w * h * 3);
    for (var k = 0; k < w * h; k++) {
      rgb[3 * k] = rgba[4 * k];
      rgb[3 * k + 1] = rgba[4 * k + 1];
      rgb[3 * k + 2] = rgba[4 * k + 2];
    }
    final nd = PdfDizionario({
      'Type': const PdfNome('XObject'),
      'Subtype': const PdfNome('Image'),
      'Width': PdfNumero(w),
      'Height': PdfNumero(h),
      'ColorSpace': const PdfNome('DeviceRGB'),
      'BitsPerComponent': const PdfNumero(8),
    });
    if (d['SMask'] != null) nd['SMask'] = d['SMask']!;
    final c = deflate(rgb);
    nd['Filter'] = const PdfNome('FlateDecode');
    nd['Length'] = PdfNumero(c.length);
    sostituisciImmagine(pagina, e, aggiungi(PdfStream(nd, c)));
  }

  /// Scioglie un Form XObject nel contenuto della pagina (con le sue risorse, rinominate).
  void espandiModulo(int pagina, ElementoPagina e) {
    final p = pagine()[pagina];
    final xo = dizionario(p.risorse['XObject']);
    final f = risolvi(xo?[e.nomeRisorsa ?? '']);
    if (f is! PdfStream) return;
    final ris = dizionario(f.dizionario['Resources']) ?? PdfDizionario();
    final prefisso = 'Cx${math.Random().nextInt(1 << 20).toRadixString(36)}';
    // risorse del modulo nella pagina, con un prefisso
    final risPagina = p.risorse.copia();
    final rinomina = <String, Map<String, String>>{};
    for (final cat in const ['Font', 'XObject', 'ExtGState', 'ColorSpace', 'Pattern', 'Shading', 'Properties']) {
      final d = dizionario(ris[cat]);
      if (d == null) continue;
      final dest = dizionario(risPagina[cat])?.copia() ?? PdfDizionario();
      final m = <String, String>{};
      d.voci.forEach((k, v) {
        final n = '$prefisso$k';
        dest[n] = v;
        m[k] = n;
      });
      risPagina[cat] = dest;
      rinomina[cat] = m;
    }
    p.modifica((d) => d['Resources'] = risPagina);
    String? nuovo(String cat, String? n) => n == null ? null : rinomina[cat]?[n] ?? n;
    final sub = leggiContenuto(datiStream(f));
    final interne = <Operazione>[];
    for (final op in sub) {
      switch (op.operatore) {
        case 'Tf':
          interne.add(Operazione('Tf', [PdfNome(nuovo('Font', op.nome(0))!), ...op.operandi.skip(1)]));
        case 'Do':
          interne.add(Operazione('Do', [PdfNome(nuovo('XObject', op.nome(0))!)]));
        case 'gs':
          interne.add(Operazione('gs', [PdfNome(nuovo('ExtGState', op.nome(0))!)]));
        case 'cs':
        case 'CS':
          final n = op.nome(0)!;
          interne.add(Operazione(op.operatore, [PdfNome(n.startsWith('Device') || n == 'Pattern' ? n : nuovo('ColorSpace', n)!)]));
        case 'scn':
        case 'SCN':
          final ult = op.operandi.isNotEmpty && op.operandi.last is PdfNome ? op.operandi.last as PdfNome : null;
          interne.add(ult == null ? op : Operazione(op.operatore, [...op.operandi.take(op.operandi.length - 1), PdfNome(nuovo('Pattern', ult.nome)!)]));
        case 'sh':
          interne.add(Operazione('sh', [PdfNome(nuovo('Shading', op.nome(0))!)]));
        case 'BDC':
          final pr = op.operandi.length > 1 && op.operandi[1] is PdfNome ? op.operandi[1] as PdfNome : null;
          interne.add(pr == null ? op : Operazione('BDC', [op.operandi[0], PdfNome(nuovo('Properties', pr.nome)!)]));
        default:
          interne.add(op);
      }
    }
    final m = array(f.dizionario['Matrix']);
    final bb = Rettangolo.da(risolvi(f.dizionario['BBox']));
    final ops = p.operazioni();
    final out = <Operazione>[];
    for (var k = 0; k < ops.length; k++) {
      if (k == e.operazione) {
        out.add(Operazione('q'));
        if (m != null) out.add(Operazione('cm', [for (final x in m.elementi) risolvi(x)]));
        if (bb != null) {
          out.add(Operazione('re', PdfArray.numeri([bb.x0, bb.y0, bb.larghezza, bb.altezza]).elementi));
          out.add(Operazione('W'));
          out.add(Operazione('n'));
        }
        out.addAll(interne);
        out.add(Operazione('Q'));
        continue;
      }
      out.add(ops[k]);
    }
    p.impostaOperazioni(out);
  }
}

class OpzioniPulizia {
  final bool metadati, javascript, allegati, commenti, moduli, testoNascosto, segnalibri, collegamenti, livelli, miniatureIncorporate;
  const OpzioniPulizia({
    this.metadati = true,
    this.javascript = true,
    this.allegati = true,
    this.commenti = false,
    this.moduli = false,
    this.testoNascosto = true,
    this.segnalibri = false,
    this.collegamenti = false,
    this.livelli = true,
    this.miniatureIncorporate = true,
  });
}

extension Pulizia on PdfDocumento {
  /// Toglie i dati nascosti scelti. Restituisce l'elenco di ciò che è stato tolto.
  List<String> pulisci(OpzioniPulizia o) {
    final fatto = <String>[];
    final cat = radice!.copia();
    if (o.metadati) {
      if (trailer['Info'] != null || cat['Metadata'] != null) fatto.add('Metadati del documento');
      trailer.rimuovi('Info');
      cat.rimuovi('Metadata');
      cat.rimuovi('PieceInfo');
    }
    final nomi = dizionario(cat['Names'])?.copia();
    if (o.javascript) {
      var c = false;
      if (nomi?['JavaScript'] != null) {
        nomi!.rimuovi('JavaScript');
        c = true;
      }
      final oa = dizionario(cat['OpenAction']);
      if (oa != null && (oa.nome('S') == 'JavaScript' || oa.nome('S') == 'Launch')) {
        cat.rimuovi('OpenAction');
        c = true;
      }
      if (cat['AA'] != null) {
        cat.rimuovi('AA');
        c = true;
      }
      if (c) fatto.add('JavaScript e azioni automatiche');
    }
    if (o.allegati && nomi?['EmbeddedFiles'] != null) {
      nomi!.rimuovi('EmbeddedFiles');
      fatto.add('File allegati');
    }
    if (nomi != null) cat['Names'] = nomi.voci.isEmpty ? null : nomi;
    if (o.segnalibri && cat['Outlines'] != null) {
      cat.rimuovi('Outlines');
      fatto.add('Segnalibri');
    }
    if (o.livelli && cat['OCProperties'] != null) {
      cat.rimuovi('OCProperties');
      fatto.add('Livelli');
    }
    if (o.moduli && cat['AcroForm'] != null) {
      cat.rimuovi('AcroForm');
      fatto.add('Campi dei moduli');
    }
    imposta(trailer['Root'] as PdfRif, cat);
    var pagineTesto = 0;
    final pg = pagine();
    for (var i = 0; i < pg.length; i++) {
      final p = pg[i];
      if (o.javascript && p.diz['AA'] != null) p.modifica((d) => d.rimuovi('AA'));
      if (o.miniatureIncorporate && p.diz['Thumb'] != null) p.modifica((d) => d.rimuovi('Thumb'));
      if (o.metadati && p.diz['Metadata'] != null) p.modifica((d) => d.rimuovi('Metadata'));
      final annots = array(p.diz['Annots']);
      if (annots != null) {
        final restano = <PdfOggetto>[];
        for (final e in annots.elementi) {
          final a = dizionario(e);
          final t = a?.nome('Subtype');
          final via = (o.commenti && t != 'Link' && t != 'Widget') ||
              (o.allegati && t == 'FileAttachment') ||
              (o.moduli && t == 'Widget') ||
              (o.collegamenti && t == 'Link');
          if (via) continue;
          if (o.javascript && a != null && (a['AA'] != null || dizionario(a['A'])?.nome('S') == 'JavaScript')) {
            final n = a.copia()
              ..rimuovi('AA');
            if (dizionario(a['A'])?.nome('S') == 'JavaScript') n.rimuovi('A');
            if (e is PdfRif) imposta(e, n);
          }
          restano.add(e);
        }
        if (restano.length != annots.length) p.modifica((d) => d['Annots'] = restano.isEmpty ? null : PdfArray(restano));
      }
      if (o.testoNascosto) {
        final t = EstrattoreTesto(this).estrai(p);
        final via = {for (var k = 0; k < t.glifi.length; k++) if (t.glifi[k].invisibile && t.glifi[k].operazione >= 0) k};
        if (via.isNotEmpty) {
          p.impostaOperazioni(togliGlifi(p.operazioni(), t.glifi, via));
          pagineTesto++;
        }
      }
    }
    if (o.commenti) fatto.add('Commenti');
    if (o.collegamenti) fatto.add('Collegamenti');
    if (pagineTesto > 0) fatto.add('Testo nascosto ($pagineTesto pagine)');
    return fatto;
  }
}
