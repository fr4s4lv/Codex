import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Una versione precedente di un documento, conservata da Codex prima di ogni salvataggio.
class Versione {
  final File file;
  final DateTime data;
  final int dimensione;
  final String descrizione;
  Versione(this.file, this.data, this.dimensione, this.descrizione);
}

/// Cronologia delle versioni: prima di sovrascrivere un file se ne tiene una copia (fino a [massimo] per
/// documento e [byteMassimi] in tutto per documento). Le copie restano sul dispositivo, nella cartella dell'app.
class Versioni {
  Versioni._();
  static final istanza = Versioni._();

  static const massimo = 40;
  static const byteMassimi = 400 * 1024 * 1024;

  Future<Directory> _cartella(String percorso) async {
    final chiave = sha1.convert(utf8.encode(p.normalize(percorso))).toString().substring(0, 20);
    final d = Directory(p.join((await getApplicationSupportDirectory()).path, 'versioni', chiave));
    await d.create(recursive: true);
    return d;
  }

  /// Conserva il contenuto attuale di [percorso] (se esiste) prima che venga sovrascritto.
  Future<void> conserva(String percorso, {String descrizione = ''}) async {
    try {
      final f = File(percorso);
      if (!await f.exists()) return;
      final dati = await f.readAsBytes();
      await conservaDati(percorso, dati, descrizione: descrizione);
    } catch (_) {}
  }

  Future<void> conservaDati(String percorso, Uint8List dati, {String descrizione = ''}) async {
    final d = await _cartella(percorso);
    final ora = DateTime.now();
    String d2(int v) => v.toString().padLeft(2, '0');
    final nome = '${ora.year}${d2(ora.month)}${d2(ora.day)}-${d2(ora.hour)}${d2(ora.minute)}${d2(ora.second)}-${ora.millisecond}';
    // la stessa identica versione non si conserva due volte
    final elenco = await this.elenco(percorso);
    if (elenco.isNotEmpty && elenco.first.dimensione == dati.length) {
      final ultimo = await elenco.first.file.readAsBytes();
      if (sha1.convert(ultimo) == sha1.convert(dati)) return;
    }
    await File(p.join(d.path, '$nome.pdf')).writeAsBytes(dati, flush: true);
    await File(p.join(d.path, '$nome.json')).writeAsString(jsonEncode({'percorso': percorso, 'descrizione': descrizione, 'data': ora.toIso8601String()}));
    await _pota(percorso);
  }

  Future<List<Versione>> elenco(String percorso) async {
    final d = await _cartella(percorso);
    final out = <Versione>[];
    for (final f in d.listSync().whereType<File>().where((f) => f.path.endsWith('.pdf'))) {
      var data = f.statSync().modified;
      var descr = '';
      try {
        final j = jsonDecode(await File('${f.path.substring(0, f.path.length - 4)}.json').readAsString()) as Map<String, dynamic>;
        data = DateTime.tryParse(j['data'] as String? ?? '') ?? data;
        descr = j['descrizione'] as String? ?? '';
      } catch (_) {}
      out.add(Versione(f, data, f.lengthSync(), descr));
    }
    out.sort((a, b) => b.data.compareTo(a.data));
    return out;
  }

  Future<void> _pota(String percorso) async {
    final l = await elenco(percorso);
    var totale = 0;
    for (var i = 0; i < l.length; i++) {
      totale += l[i].dimensione;
      if (i >= massimo || totale > byteMassimi) await elimina(l[i]);
    }
  }

  Future<void> elimina(Versione v) async {
    try {
      await v.file.delete();
      await File('${v.file.path.substring(0, v.file.path.length - 4)}.json').delete();
    } catch (_) {}
  }

  /// Quando un file cambia nome o posto (Salva con nome) la cronologia resta con il nuovo percorso.
  Future<void> sposta(String da, String a) async {
    if (p.normalize(da) == p.normalize(a)) return;
    try {
      final sorgente = await _cartella(da);
      final dest = await _cartella(a);
      for (final f in sorgente.listSync().whereType<File>()) {
        await f.copy(p.join(dest.path, p.basename(f.path)));
      }
    } catch (_) {}
  }
}
