import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'biblioteca.dart';
import 'flussi.dart';
import 'id_digitali.dart';

/// Firme, iniziali, stili degli strumenti, ID digitali (con la chiave cifrata) e azioni guidate tenuti
/// allineati tra i dispositivi attraverso un file in una cartella condivisa (iCloud Drive, OneDrive…)
/// oppure con un pacchetto da esportare e importare.
class Sincronizzazione {
  Sincronizzazione._();
  static final istanza = Sincronizzazione._();

  static const nomeFile = 'Codex - firme e impostazioni.json';
  Timer? _ritardo;
  bool _avviata = false;
  DateTime? ultima;

  Future<Map<String, dynamic>> pacchetto() async {
    final imp = Impostazioni.istanza;
    final id = await IdDigitali.istanza.elenco();
    final azioni = await Flussi.istanza.tutti();
    return {
      'codex': 1,
      'data': DateTime.now().toUtc().toIso8601String(),
      'autore': imp.autore.value,
      'firme': imp.firme.value,
      'stili': imp.stiliStrumenti.value,
      'id': [for (final v in id) v.dati],
      'azioni': [for (final f in azioni.where((f) => !f.predefinito)) f.json],
    };
  }

  /// Unisce un pacchetto a ciò che c'è già (non toglie nulla). Restituisce quante voci sono arrivate.
  Future<int> unisci(Map<String, dynamic> j) async {
    if (j['codex'] == null) throw const FormatException('Non è un pacchetto di Codex');
    final imp = Impostazioni.istanza;
    var nuove = 0;
    final firme = [...imp.firme.value];
    final note = {for (final f in firme) jsonEncode(f)};
    for (final f in (j['firme'] as List? ?? const [])) {
      final m = Map<String, dynamic>.from(f as Map);
      if (note.add(jsonEncode(m))) {
        firme.add(m);
        nuove++;
      }
    }
    if (firme.length != imp.firme.value.length) imp.firme.value = firme;
    final stili = Map<String, dynamic>.from((j['stili'] as Map?) ?? const {});
    if (stili.isNotEmpty) {
      final unione = {...stili, ...imp.stiliStrumenti.value};
      if (unione.length != imp.stiliStrumenti.value.length) imp.stiliStrumenti.value = unione;
    }
    if (imp.autore.value.isEmpty && (j['autore'] as String? ?? '').isNotEmpty) imp.autore.value = j['autore'] as String;
    for (final d in (j['id'] as List? ?? const [])) {
      try {
        if (await IdDigitali.istanza.aggiungiDati(Map<String, dynamic>.from(d as Map))) nuove++;
      } catch (_) {}
    }
    final esistenti = (await Flussi.istanza.tutti()).map((f) => f.nome).toSet();
    var azioniNuove = false;
    for (final a in (j['azioni'] as List? ?? const [])) {
      final f = Flusso.da(Map<String, dynamic>.from(a as Map));
      if (esistenti.add(f.nome)) {
        Flussi.istanza.personali.add(f);
        azioniNuove = true;
        nuove++;
      }
    }
    if (azioniNuove) await Flussi.istanza.salva();
    return nuove;
  }

  File? get _fileCondiviso {
    final c = Impostazioni.istanza.cartellaSincronizzazione.value;
    return c.isEmpty ? null : File(p.join(c, nomeFile));
  }

  /// Legge il file condiviso, lo unisce e lo riscrive con tutto. Restituisce le voci arrivate.
  Future<int> sincronizza() async {
    final f = _fileCondiviso;
    if (f == null) return 0;
    var nuove = 0;
    if (await f.exists()) {
      try {
        nuove = await unisci(jsonDecode(await f.readAsString()) as Map<String, dynamic>);
      } catch (_) {}
    }
    await f.parent.create(recursive: true);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(const JsonEncoder.withIndent(' ').convert(await pacchetto()), flush: true);
    await tmp.rename(f.path);
    ultima = DateTime.now();
    return nuove;
  }

  /// Da chiamare quando cambiano ID digitali o azioni guidate: il file condiviso si riscrive poco dopo.
  void cambiato() {
    if (Impostazioni.istanza.cartellaSincronizzazione.value.isEmpty) return;
    _ritardo?.cancel();
    _ritardo = Timer(const Duration(seconds: 3), () => sincronizza().catchError((_) => 0));
  }

  /// All'avvio dell'app: sincronizza e poi riscrive il file condiviso dopo ogni cambiamento.
  Future<void> avvia() async {
    if (_avviata) return;
    _avviata = true;
    final imp = Impostazioni.istanza;
    void pianifica() {
      if (imp.cartellaSincronizzazione.value.isEmpty) return;
      _ritardo?.cancel();
      _ritardo = Timer(const Duration(seconds: 3), () => sincronizza().catchError((_) => 0));
    }

    imp.firme.addListener(pianifica);
    imp.stiliStrumenti.addListener(pianifica);
    imp.autore.addListener(pianifica);
    imp.cartellaSincronizzazione.addListener(pianifica);
    try {
      await sincronizza();
    } catch (_) {}
  }
}
