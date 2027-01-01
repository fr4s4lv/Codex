// Opuscoli da stampare: le pagine si riordinano due per facciata, da stampare fronte/retro,
// piegare a metà e pinzare al centro (imposizione a quaderno, anche in più fascicoli).

import 'dart:math' as math;
import 'dart:typed_data';

import 'contenuto.dart';
import 'documento.dart';
import 'moduli_creazione.dart';
import 'oggetti.dart';
import 'pagine.dart';
import 'scrittore.dart';

class OpzioniOpuscolo {
  /// Misure del foglio (punti) in orizzontale: ogni metà ospita una pagina.
  final double larghezzaFoglio, altezzaFoglio;

  /// Rilegatura a destra (per i testi che si leggono da destra a sinistra).
  final bool rilegaturaDestra;

  /// Fogli per fascicolo (0 = un solo fascicolo con tutte le pagine).
  final int fogliPerFascicolo;

  /// Margine di ogni pagina dal bordo esterno e, in più, dalla piegatura (punti).
  final double margine, margineInterno;

  /// Pagine da adattare ingrandendole se più piccole della metà del foglio.
  final bool ingrandisci;
  final bool segniPiega;
  final bool conCommenti;
  const OpzioniOpuscolo({
    this.larghezzaFoglio = 841.89,
    this.altezzaFoglio = 595.28,
    this.rilegaturaDestra = false,
    this.fogliPerFascicolo = 0,
    this.margine = 10,
    this.margineInterno = 8,
    this.ingrandisci = true,
    this.segniPiega = false,
    this.conCommenti = true,
  });
}

/// Ordine delle pagine di un fascicolo di [fogli] fogli che inizia dalla pagina [primo]:
/// per ogni foglio (fronte sinistra, fronte destra, retro sinistra, retro destra); -1 = bianca.
List<(int, int, int, int)> ordineFascicolo(int primo, int fogli, int totale) {
  int o(int i) => i < totale ? i : -1;
  final ultimo = primo + 4 * fogli - 1;
  return [
    for (var s = 0; s < fogli; s++) (o(ultimo - 2 * s), o(primo + 2 * s), o(primo + 2 * s + 1), o(ultimo - 2 * s - 1)),
  ];
}

/// Crea il documento dell'opuscolo a partire da [sorgente] (che non viene cambiato).
PdfDocumento creaOpuscolo(PdfDocumento sorgente, OpzioniOpuscolo o) {
  final d = PdfDocumento.apri(sorgente.salvaCompleto(senzaCifratura: true));
  // commenti e campi compilati diventano parte della pagina, così si stampano
  try {
    d.appiattisciModulo(moduli: true, commenti: o.conCommenti);
  } catch (_) {}
  final pg = d.pagine();
  final n = pg.length;
  if (n == 0) return d;
  // ogni pagina come XObject, con la sua rotazione già applicata
  final forme = <PdfRif>[];
  final misure = <(double, double)>[];
  for (final p in pg) {
    final c = p.cropBox;
    final risorse = p.ereditato('Resources');
    forme.add(d.aggiungi(d.nuovoStream(p.contenuto(),
        diz: PdfDizionario({
          'Type': const PdfNome('XObject'),
          'Subtype': const PdfNome('Form'),
          'BBox': c.comeArray(),
          if (risorse != null) 'Resources': risorse,
        }))));
    misure.add((p.larghezza, p.altezza));
  }
  final totaleArrotondato = ((n + 3) ~/ 4) * 4;
  final fogliTotali = totaleArrotondato ~/ 4;
  final perFascicolo = o.fogliPerFascicolo <= 0 ? fogliTotali : o.fogliPerFascicolo;
  final facciate = <(int, int)>[]; // (sinistra, destra)
  for (var primo = 0; primo < totaleArrotondato; primo += perFascicolo * 4) {
    final fogli = math.min(perFascicolo, (totaleArrotondato - primo) ~/ 4);
    for (final (fs, fd, rs, rd) in ordineFascicolo(primo, fogli, n)) {
      if (o.rilegaturaDestra) {
        facciate.add((fd, fs));
        facciate.add((rd, rs));
      } else {
        facciate.add((fs, fd));
        facciate.add((rs, rd));
      }
    }
  }
  final W = o.larghezzaFoglio, H = o.altezzaFoglio, meta = W / 2;
  var indice = n;
  for (final (sx, dx) in facciate) {
    final np = d.inserisciPaginaVuota(indice, larghezza: W, altezza: H);
    final b = StringBuffer();
    for (final (pagina, sinistra) in [(sx, true), (dx, false)]) {
      if (pagina < 0) continue;
      final nome = np.aggiungiRisorsa('XObject', forme[pagina], prefisso: 'Pg');
      final (pl, pa) = misure[pagina];
      final disponibileL = meta - o.margine - o.margineInterno, disponibileA = H - 2 * o.margine;
      var s = math.min(disponibileL / pl, disponibileA / pa);
      if (!o.ingrandisci) s = math.min(s, 1);
      final l = pl * s, a = pa * s;
      // allineata verso la piegatura, centrata in verticale
      final x0 = sinistra ? meta - o.margineInterno - l : meta + o.margineInterno;
      final y0 = (H - a) / 2;
      // dalla pagina (con rotazione) allo spazio visualizzato, poi al foglio
      final vista = pg[pagina].matriceVista; // pagina → vista (y verso il basso)
      final m = vista.per(Matrice(s, 0, 0, -s, x0, y0 + a));
      String f(double v) => formatoNumero(v);
      b.write('q ${f(x0)} ${f(y0)} ${f(l)} ${f(a)} re W n ${f(m.a)} ${f(m.b)} ${f(m.c)} ${f(m.d)} ${f(m.e)} ${f(m.f)} cm /$nome Do Q\n');
    }
    if (o.segniPiega) {
      b.write('q 0.6 G 0.4 w ${formatoNumero(meta)} 0 m ${formatoNumero(meta)} 14 l S ${formatoNumero(meta)} ${formatoNumero(H)} m ${formatoNumero(meta)} ${formatoNumero(H - 14)} l S Q\n');
    }
    np.aggiungiContenuto(Uint8List.fromList(b.toString().codeUnits));
    indice++;
  }
  d.eliminaPagine([for (var i = 0; i < n; i++) i]);
  return PdfDocumento.apri(d.salvaCompleto());
}
