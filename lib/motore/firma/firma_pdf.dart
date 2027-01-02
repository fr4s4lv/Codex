// Firma digitale dei PDF con un ID digitale (PAdES / CAdES detached, SHA-256 con RSA) e verifica delle firme presenti.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as h;

import '../documento.dart';
import '../font/testo_standard.dart';
import '../immagini.dart';
import '../lessico.dart' show cerca;
import '../moduli.dart';
import '../oggetti.dart';
import '../pagine.dart';
import '../scrittore.dart';
import '../struttura.dart';
import 'asn1.dart';
import 'pkcs12.dart';

const _segnaposto = '[0 9999999999 9999999999 9999999999]';
const _spazioFirma = 16384; // byte per la firma CMS

class AspettoFirma {
  final int pagina;
  final Rettangolo? riquadro; // null = firma invisibile
  final String? motivo, luogo, contatto;
  final List<List<(double, double)>>? tratti; // firma disegnata (0..1, y verso il basso)
  final Uint8List? png; // firma scritta o da foto (con trasparenza)
  final double proporzione;
  const AspettoFirma({this.pagina = 0, this.riquadro, this.motivo, this.luogo, this.contatto, this.tratti, this.png, this.proporzione = 3});
}

Uint8List _cms(IdDigitale id, List<int> impronta, DateTime quando) {
  final cert = asn1(id.certificato.der);
  final tbs = cert[0];
  final o = tbs[0].eContesto(0) ? 1 : 0;
  final emittente = Uint8List.fromList(tbs[o + 2].intero);
  final seriale = Uint8List.fromList(tbs[o].intero);
  final sha256 = seq([oid('2.16.840.1.101.3.4.2.1'), nullo()]);
  final essCert = seq([seq([seq([ottetti(h.sha256.convert(id.certificato.der).bytes)])])]);
  final attributi = [
    seq([oid('1.2.840.113549.1.9.3'), insieme([oid('1.2.840.113549.1.7.1')])]),
    seq([oid('1.2.840.113549.1.9.5'), insieme([tempo(quando)])]),
    seq([oid('1.2.840.113549.1.9.4'), insieme([ottetti(impronta)])]),
    seq([oid('1.2.840.113549.1.9.16.2.47'), insieme([essCert])]),
  ];
  final firmati = insieme(attributi);
  final firma = id.chiave.firmaSha256(h.sha256.convert(firmati).bytes);
  final signerInfo = seq([
    interoPiccolo(1),
    seq([emittente, seriale]),
    sha256,
    implicito(0, firmati.sublist(_inizioValore(firmati))),
    seq([oid('1.2.840.113549.1.1.1'), nullo()]),
    ottetti(firma),
  ]);
  final certificati = [id.certificato.der, for (final c in id.catena) c.der];
  final signedData = seq([
    interoPiccolo(1),
    insieme([sha256]),
    seq([oid('1.2.840.113549.1.7.1')]),
    implicito(0, [for (final c in certificati) ...c]),
    insieme([signerInfo]),
  ]);
  return seq([oid('1.2.840.113549.1.7.2'), contesto(0, signedData)]);
}

int _inizioValore(Uint8List d) => (d[1] & 0x80) == 0 ? 2 : 2 + (d[1] & 0x7F);

extension FirmaPdf on PdfDocumento {
  /// Firma il documento e restituisce i byte del file firmato (salvataggio incrementale obbligatorio).
  /// [campo]: campo firma esistente da usare; altrimenti se ne crea uno (visibile se [aspetto.riquadro] c'è).
  Uint8List firma(IdDigitale id, AspettoFirma aspetto, {Campo? campo}) {
    final quando = DateTime.now();
    final cat = radice!.copia();
    var af = dizionario(cat['AcroForm'])?.copia() ?? PdfDizionario({'Fields': PdfArray()});
    af['SigFlags'] = const PdfNumero(3);
    final v = PdfDizionario({
      'Type': const PdfNome('Sig'),
      'Filter': const PdfNome('Adobe.PPKLite'),
      'SubFilter': const PdfNome('ETSI.CAdES.detached'),
      'ByteRange': PdfArray.numeri([0, 9999999999, 9999999999, 9999999999]),
      'Contents': PdfStringa(Uint8List(_spazioFirma), esadecimale: true),
      'M': PdfStringa.ascii(dataPdf(quando)),
      'Name': PdfStringa.testo(id.certificato.nomeSoggetto),
      if (aspetto.motivo != null && aspetto.motivo!.isNotEmpty) 'Reason': PdfStringa.testo(aspetto.motivo!),
      if (aspetto.luogo != null && aspetto.luogo!.isNotEmpty) 'Location': PdfStringa.testo(aspetto.luogo!),
      if (aspetto.contatto != null && aspetto.contatto!.isNotEmpty) 'ContactInfo': PdfStringa.testo(aspetto.contatto!),
      'Prop_Build': PdfDizionario({'App': PdfDizionario({'Name': const PdfNome('Codex')})}),
    });
    final vRif = aggiungi(v);
    final pg = pagine();
    PdfRif widget;
    Rettangolo r;
    int pagina;
    if (campo != null && campo.widget.isNotEmpty) {
      final w = campo.widget.first;
      widget = w.rif;
      r = w.rettangolo;
      pagina = w.pagina;
      final d = campo.d.copia();
      d['V'] = vRif;
      imposta(campo.rif, d);
    } else {
      pagina = aspetto.pagina.clamp(0, pg.length - 1);
      r = aspetto.riquadro ?? const Rettangolo(0, 0, 0, 0);
      final esistenti = campi().map((c) => c.nome).toSet();
      var nome = 'Firma1';
      var k = 1;
      while (esistenti.contains(nome)) {
        nome = 'Firma${++k}';
      }
      widget = aggiungi(PdfDizionario({
        'Type': const PdfNome('Annot'),
        'Subtype': const PdfNome('Widget'),
        'FT': const PdfNome('Sig'),
        'T': PdfStringa.testo(nome),
        'V': vRif,
        'Rect': r.comeArray(),
        'F': const PdfNumero(4 | 128),
        'P': pg[pagina].rif,
      }));
      af['Fields'] = PdfArray([...?array(af['Fields'])?.elementi, widget]);
      final p = pg[pagina];
      final annots = array(p.diz['Annots']);
      p.modifica((x) => x['Annots'] = PdfArray([...?annots?.elementi, widget]));
    }
    if (r.larghezza > 0 && r.altezza > 0) {
      final wd = dizionario(widget)!.copia();
      wd['AP'] = PdfDizionario({'N': _aspetto(id, aspetto, r, quando)});
      wd['F'] = const PdfNumero(4 | 128);
      imposta(widget, wd);
    }
    final afRif = cat['AcroForm'];
    if (afRif is PdfRif) {
      imposta(afRif, af);
    } else {
      cat['AcroForm'] = aggiungi(af);
      imposta(trailer['Root'] as PdfRif, cat);
    }
    // salvataggio con i segnaposto, poi si calcola la firma sui byte veri
    final b = salvaIncrementale();
    final pos = cercaUltimo(b, _segnaposto);
    if (pos < 0) throw StateError('segnaposto della firma non trovato');
    final c0 = cerca(b, '<', pos) + 1;
    final c1 = c0 + _spazioFirma * 2;
    if (b[c1] != 0x3E) throw StateError('spazio della firma non valido');
    final br = '[0 ${c0 - 1} ${c1 + 1} ${b.length - c1 - 1}]';
    final brPad = br.padRight(_segnaposto.length);
    for (var i = 0; i < brPad.length; i++) {
      b[pos + i] = brPad.codeUnitAt(i);
    }
    final hash = h.sha256.convert([...Uint8List.sublistView(b, 0, c0 - 1), ...Uint8List.sublistView(b, c1 + 1)]).bytes;
    final cms = _cms(id, hash, quando);
    if (cms.length > _spazioFirma) throw StateError('firma troppo grande');
    final esa = cms.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    for (var i = 0; i < esa.length; i++) {
      b[c0 + i] = esa.codeUnitAt(i);
    }
    return b;
  }

  PdfRif _aspetto(IdDigitale id, AspettoFirma a, Rettangolo r, DateTime quando) {
    final rot = pagine()[a.pagina.clamp(0, pagine().length - 1)].rotazione;
    final w = rot % 180 == 0 ? r.larghezza : r.altezza, hh = rot % 180 == 0 ? r.altezza : r.larghezza;
    final b = StringBuffer();
    var x0 = 4.0;
    PdfRif? imgRif;
    if (a.png != null) {
      final im = immaginePng(a.png!);
      if (im != null) {
        imgRif = im.rif;
        final lw = w * 0.45;
        var iw = lw - 8, ih = iw / a.proporzione;
        if (ih > hh - 8) {
          ih = hh - 8;
          iw = ih * a.proporzione;
        }
        b.write('q ${formatoNumero(iw)} 0 0 ${formatoNumero(ih)} ${formatoNumero(4 + (lw - 8 - iw) / 2)} ${formatoNumero((hh - ih) / 2)} cm /Im Do Q ');
        x0 = lw + 4;
      }
    } else if (a.tratti != null && a.tratti!.isNotEmpty) {
      final lw = w * 0.45;
      b.write('0.06 0.12 0.29 RG 1.4 w 1 J 1 j ');
      for (final t in a.tratti!) {
        for (var i = 0; i < t.length; i++) {
          b.write('${formatoNumero(4 + t[i].$1 * (lw - 8))} ${formatoNumero(4 + (1 - t[i].$2) * (hh - 8))} ${i == 0 ? 'm' : 'l'} ');
        }
        b.write('S ');
      }
      x0 = lw + 4;
    }
    String d2(int v) => v.toString().padLeft(2, '0');
    final righe = [
      'Firmato digitalmente da',
      id.certificato.nomeSoggetto,
      'Data: ${d2(quando.day)}/${d2(quando.month)}/${quando.year} ${d2(quando.hour)}:${d2(quando.minute)}',
      if (a.motivo != null && a.motivo!.isNotEmpty) 'Motivo: ${a.motivo}',
      if (a.luogo != null && a.luogo!.isNotEmpty) 'Luogo: ${a.luogo}',
    ];
    final disponibile = w - x0 - 4;
    var dim = math.min(11.0, (hh - 6) / (righe.length * 1.2));
    for (final t in righe) {
      final l = larghezzaStandard('Helvetica', t, dim);
      if (l > disponibile) dim = math.max(4, dim * disponibile / l);
    }
    var y = hh - 3 - dim;
    b.write('BT 0 g ');
    for (var i = 0; i < righe.length; i++) {
      b.write('/${i == 1 ? 'FB' : 'F'} ${formatoNumero(dim)} Tf 1 0 0 1 ${formatoNumero(x0)} ${formatoNumero(y)} Tm ${stringaPdf(righe[i])} Tj ');
      y -= dim * 1.2;
    }
    b.write('ET');
    final diz = PdfDizionario({
      'Type': const PdfNome('XObject'),
      'Subtype': const PdfNome('Form'),
      'BBox': PdfArray.numeri([0, 0, w, hh]),
      'Resources': PdfDizionario({
        'Font': PdfDizionario({
          'F': PdfDizionario({'Type': const PdfNome('Font'), 'Subtype': const PdfNome('Type1'), 'BaseFont': const PdfNome('Helvetica'), 'Encoding': const PdfNome('WinAnsiEncoding')}),
          'FB': PdfDizionario({'Type': const PdfNome('Font'), 'Subtype': const PdfNome('Type1'), 'BaseFont': const PdfNome('Helvetica-Bold'), 'Encoding': const PdfNome('WinAnsiEncoding')}),
        }),
        if (imgRif != null) 'XObject': PdfDizionario({'Im': imgRif}),
      }),
    });
    if (rot != 0) diz['Matrix'] = PdfArray.numeri(switch (rot) { 90 => [0, 1, -1, 0, hh, 0], 180 => [-1, 0, 0, -1, w, hh], _ => [0, -1, 1, 0, 0, w] });
    return aggiungi(nuovoStream(Uint8List.fromList(latin1.encode(b.toString())), diz: diz));
  }

  /// Firme presenti nel documento, verificate sui byte del file.
  List<EsitoFirma> verificaFirme() {
    final out = <EsitoFirma>[];
    for (final c in campi()) {
      if (c.tipo != TipoCampo.firma) continue;
      final v = c.ereditato('V');
      if (v is! PdfDizionario) continue;
      out.add(_verifica(c, v));
    }
    return out;
  }

  EsitoFirma _verifica(Campo c, PdfDizionario v) {
    String? t(String k) {
      final x = risolvi(v[k]);
      return x is PdfStringa ? x.testo : null;
    }

    final br = array(v['ByteRange']);
    final contenuto = risolvi(v['Contents']);
    final quando = t('M') == null ? null : leggiDataPdf(risolvi(v['M']) is PdfStringa ? (risolvi(v['M']) as PdfStringa).latino : '');
    final base = EsitoFirma(
      campo: c.nome,
      pagina: c.widget.isEmpty ? -1 : c.widget.first.pagina,
      nome: t('Name'),
      motivo: t('Reason'),
      luogo: t('Location'),
      data: quando,
    );
    if (br == null || br.length < 4 || contenuto is! PdfStringa) return base..problema = 'Firma incompleta';
    final n = [for (final e in br.elementi) risolvi(e).intero ?? 0];
    final d = dati;
    if (n[0] + n[1] > d.length || n[2] + n[3] > d.length) return base..problema = 'Intervallo firmato non valido';
    final impronta = h.sha256.convert([...Uint8List.sublistView(d, n[0], n[0] + n[1]), ...Uint8List.sublistView(d, n[2], n[2] + n[3])]).bytes;
    base.copreTutto = n[2] + n[3] >= d.length - 2 || _soloSpazi(d, n[2] + n[3]);
    try {
      final cms = asn1(contenuto.byte);
      final sd = cms[1][0];
      final figli = sd.figli;
      // certificati
      final certs = <Certificato>[];
      Asn1? signerInfos;
      for (final f in figli) {
        if (f.eContesto(0)) {
          for (final x in f.figli) {
            certs.add(Certificato(Uint8List.fromList(x.intero)));
          }
        }
        if (f.tag == 0x31 && f.figli.isNotEmpty && f[0].tag == 0x30 && f[0].figli.length >= 5) signerInfos = f;
      }
      final si = signerInfos![0];
      final sf = si.figli;
      final algDigest = sf[2][0].oid;
      Asn1? attr;
      var i = 3;
      if (sf[i].eContesto(0)) attr = sf[i++];
      i++; // algoritmo della firma
      final firma = sf[i].valore;
      // certificato del firmatario: emittente e seriale
      final sid = sf[1];
      Certificato? cert;
      for (final x in certs) {
        if (sid.tag == 0x30 && x.seriale == sid[1].intero_) cert = x;
      }
      cert ??= certs.isEmpty ? null : certs.first;
      base.certificato = cert;
      if (cert == null) return base..problema = 'Certificato del firmatario assente';
      h.Hash hash = switch (algDigest) { '2.16.840.1.101.3.4.2.2' => h.sha384, '2.16.840.1.101.3.4.2.3' => h.sha512, '1.3.14.3.2.26' => h.sha1, _ => h.sha256 };
      final improntaFile = hash.convert([...Uint8List.sublistView(d, n[0], n[0] + n[1]), ...Uint8List.sublistView(d, n[2], n[2] + n[3])]).bytes;
      List<int> firmato;
      if (attr != null) {
        List<int>? md;
        for (final a in attr.figli) {
          if (a[0].oid == '1.2.840.113549.1.9.4') md = a[1][0].valore;
          if (a[0].oid == '1.2.840.113549.1.9.5') base.data ??= leggiTempo(a[1][0])?.toLocal();
        }
        if (md == null || !_uguali(md, improntaFile)) return base..problema = 'Il documento è stato modificato dopo la firma';
        firmato = [0x31, ...attr.intero.sublist(1)];
      } else {
        firmato = d.sublist(0, 0);
        if (!_uguali(impronta, improntaFile)) return base..problema = 'Il documento è stato modificato dopo la firma';
      }
      final pub = cert.chiavePubblica;
      if (pub == null) return base..problema = 'Algoritmo di firma non supportato';
      final s = bytesABig(firma).modPow(pub.$2, pub.$1);
      final em = bigABytes(s, (pub.$1.bitLength + 7) ~/ 8);
      final atteso = hash.convert(attr != null ? firmato : improntaFile).bytes;
      final info = asn1(Uint8List.fromList(em.sublist(em.indexOf(0, 2) + 1)));
      if (!_uguali(info[1].valore, atteso)) return base..problema = 'Firma non valida';
      base.valida = true;
      base.nome ??= cert.nomeSoggetto;
    } catch (e) {
      base.problema = 'Firma non leggibile';
    }
    return base;
  }

  bool _soloSpazi(Uint8List d, int da) {
    for (var i = da; i < d.length; i++) {
      if (!(d[i] == 0x20 || d[i] == 0x0A || d[i] == 0x0D || d[i] == 0x25 || d[i] == 0x45 || d[i] == 0x4F || d[i] == 0x46)) return false;
    }
    return true;
  }

  bool _uguali(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

class EsitoFirma {
  final String campo;
  final int pagina;
  String? nome, motivo, luogo;
  DateTime? data;
  Certificato? certificato;
  bool valida = false;

  /// true se dopo la firma il file non è stato cambiato (nessun salvataggio successivo).
  bool copreTutto = false;
  String? problema;
  EsitoFirma({required this.campo, required this.pagina, this.nome, this.motivo, this.luogo, this.data});

  bool get autofirmata => certificato?.autofirmato ?? false;
}

int cercaUltimo(Uint8List d, String s) {
  for (var i = d.length - s.length; i >= 0; i--) {
    var ok = true;
    for (var j = 0; j < s.length; j++) {
      if (d[i + j] != s.codeUnitAt(j)) {
        ok = false;
        break;
      }
    }
    if (ok) return i;
  }
  return -1;
}
