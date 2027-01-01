// Strato di testo invisibile per le pagine scansionate (dopo il riconoscimento del testo fatto dal sistema).

import 'dart:convert';
import 'dart:typed_data';

import 'contenuto.dart';
import 'documento.dart';
import 'font/testo_standard.dart';
import 'font/truetype.dart';
import 'oggetti.dart';
import 'pagine.dart';
import 'scrittore.dart';
import 'testo.dart';

/// Parola riconosciuta, nello spazio visualizzato della pagina (punti, origine in alto a sinistra, y verso il basso).
class ParolaOcr {
  final String testo;
  final double x0, y0, x1, y1;
  const ParolaOcr(this.testo, this.x0, this.y0, this.x1, this.y1);
}

extension TestoRiconosciuto on PdfDocumento {
  /// true se la pagina non ha testo utilizzabile (probabilmente è una scansione).
  bool paginaSenzaTesto(TestoPagina t) => t.testo.replaceAll(RegExp(r'\s'), '').length < 8;

  /// Pagina che contiene già uno strato di testo aggiunto da Codex.
  bool haStratoOcr(int pagina) {
    final p = pagine()[pagina];
    return String.fromCharCodes(p.contenuto()).contains('/Codex:OCR');
  }

  /// Toglie lo strato di testo aggiunto in precedenza (per riconoscere di nuovo la pagina).
  void togliStratoOcr(int pagina) {
    final p = pagine()[pagina];
    final ops = leggiContenuto(p.contenuto());
    final out = <Operazione>[];
    var dentro = 0;
    for (final o in ops) {
      if (dentro > 0) {
        if (o.operatore == 'BDC' || o.operatore == 'BMC') dentro++;
        if (o.operatore == 'EMC') dentro--;
        continue;
      }
      if (o.operatore == 'BDC' && o.operandi.length == 2) {
        final d = risolvi(o.operandi[1]);
        if (d is PdfDizionario && d.nome('Subtype') == 'Codex:OCR') {
          dentro = 1;
          continue;
        }
      }
      out.add(o);
    }
    p.impostaOperazioni(out);
  }

  /// Aggiunge il testo riconosciuto come testo invisibile (modo di resa 3) sopra l'immagine della pagina:
  /// la pagina resta identica ma il testo si può cercare, selezionare e copiare.
  void aggiungiStratoOcr(int pagina, List<ParolaOcr> parole, {Uint8List? fontTrueType}) {
    if (parole.isEmpty) return;
    if (haStratoOcr(pagina)) togliStratoOcr(pagina);
    final p = pagine()[pagina];
    final inv = p.matriceVista.inversa();
    if (inv == null) return;
    final tutto = parole.map((w) => w.testo).join(' ');
    FontTrueType? tt;
    if (fontTrueType != null) {
      try {
        tt = FontTrueType(fontTrueType);
      } catch (_) {}
    }
    String nome;
    if (tt != null) {
      nome = p.aggiungiRisorsa('Font', incorporaFont(this, tt, tutto, nomeBase: 'CodexOCR'), prefisso: 'OCR');
    } else {
      nome = p.aggiungiRisorsa(
          'Font',
          aggiungi(PdfDizionario({
            'Type': const PdfNome('Font'),
            'Subtype': const PdfNome('Type1'),
            'BaseFont': const PdfNome('Helvetica'),
            'Encoding': const PdfNome('WinAnsiEncoding'),
          })),
          prefisso: 'OCR');
    }
    final b = StringBuffer('/Artifact <</Type /Layout /Subtype /Codex:OCR>> BDC\nBT 3 Tr /$nome 1 Tf\n');
    for (final w in parole) {
      final t = w.testo.trim();
      if (t.isEmpty) continue;
      final larg = w.x1 - w.x0, alt = w.y1 - w.y0;
      if (larg <= 0 || alt <= 0) continue;
      final dim = alt * 0.9;
      final l1 = tt != null ? tt.larghezzaTesto(t, 1) : larghezzaStandard('Helvetica', t, 1);
      if (l1 <= 0) continue;
      // nello spazio visualizzato: x verso destra, y del testo verso l'alto (cioè -y della vista)
      final base = w.y1 - alt * 0.18;
      final vista = Matrice(larg / l1, 0, 0, -dim, w.x0, base);
      final m = vista.per(inv);
      String n(double v) => formatoNumero(v);
      b.write('${n(m.a)} ${n(m.b)} ${n(m.c)} ${n(m.d)} ${n(m.e)} ${n(m.f)} Tm ');
      if (tt != null) {
        final cod = codificaIdentita(tt, t);
        b.write('<${cod.map((x) => x.toRadixString(16).padLeft(2, '0')).join()}> Tj\n');
      } else {
        b.write('${stringaPdf(t)} Tj\n');
      }
    }
    b.write('ET\nEMC\n');
    p.aggiungiContenuto(Uint8List.fromList(latin1.encode(b.toString())));
  }
}
