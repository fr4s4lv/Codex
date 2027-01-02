import 'dart:convert';

import 'biblioteca.dart';
import 'flussi.dart';
import 'id_digitali.dart';
import 'sincronia.dart';

/// Firme, iniziali, stili degli strumenti, ID digitali (con la chiave cifrata) e azioni guidate tenuti
/// allineati tra i dispositivi attraverso un file in una cartella condivisa (iCloud Drive, OneDrive…)
/// oppure con un pacchetto da esportare e importare.
class Sincronizzazione {
  Sincronizzazione._();
  static final istanza = Sincronizzazione._();

  static const nomeFile = 'Codex - firme e impostazioni.json';

  Future<Map<String, dynamic>> pacchetto() async {
    final imp = Impostazioni.istanza;
    final id = await IdDigitali.istanza.elenco();
    final azioni = await Flussi.istanza.tutti();
    return {
      'codex': 1,
      'data': DateTime.now().toUtc().toIso8601String(),
      'autore': imp.autore.value,
      'firme': imp.firme.value,
      'firmeEliminate': imp.firmeEliminate.value,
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
    // firme: unione per identificativo; vince la versione modificata per ultima; le eliminate restano eliminate
    final eliminate = {...imp.firmeEliminate.value, for (final x in (j['firmeEliminate'] as List? ?? const [])) '$x'};
    if (eliminate.length != imp.firmeEliminate.value.length) imp.firmeEliminate.value = eliminate.toList();
    final firme = [for (final f in imp.firme.value) if (!eliminate.contains(f['id'])) f];
    var firmeCambiate = firme.length != imp.firme.value.length;
    final note = {for (final f in firme) jsonEncode(f)};
    for (final f in (j['firme'] as List? ?? const [])) {
      final m = Map<String, dynamic>.from(f as Map);
      final id = m['id'];
      if (id != null && eliminate.contains(id)) continue;
      final i = id == null ? -1 : firme.indexWhere((x) => x['id'] == id);
      if (i >= 0) {
        final loro = DateTime.tryParse(m['modificato'] as String? ?? '') ?? DateTime(2000);
        final nostra = DateTime.tryParse(firme[i]['modificato'] as String? ?? '') ?? DateTime(2000);
        if (loro.isAfter(nostra)) {
          firme[i] = m;
          firmeCambiate = true;
          nuove++;
        }
      } else if (note.add(jsonEncode(m))) {
        firme.add(m);
        firmeCambiate = true;
        nuove++;
      }
    }
    if (firmeCambiate) imp.firme.value = firme;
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

  /// La sincronizzazione vera e propria passa dalla cartella condivisa dei documenti ([Sincronia]).
  Future<int> sincronizza() async {
    await Sincronia.istanza.sincronizza();
    return 0;
  }

  void cambiato() => Sincronia.istanza.cambiato();
}
