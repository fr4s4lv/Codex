import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cartella_condivisa/cartella_condivisa.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'biblioteca.dart';
import 'sessione.dart';
import 'sincronizzazione.dart';
import 'versioni.dart';

/// Una voce della cartella condivisa.
class VoceRemota {
  VoceRemota(this.nome, this.dimensione, this.modificato);
  final String nome;
  final int dimensione;
  final int modificato; // millisecondi
  String get firma => '$dimensione:$modificato';
}

/// Accesso alla cartella condivisa: su iPhone, iPad e Android con il selettore del sistema (accesso permanente),
/// su Mac e Windows con un normale percorso (iCloud Drive, OneDrive, Google Drive per desktop, Dropbox…).
abstract class Cartella {
  Future<List<VoceRemota>> elenca(String dir);
  Future<bool> scarica(String rel, String dest);
  Future<void> carica(String src, String rel);
  Future<void> rimuovi(String rel);
}

class _CartellaNativa implements Cartella {
  @override
  Future<List<VoceRemota>> elenca(String dir) async => [
        for (final v in await CartellaCondivisaNativa.elenca(dir))
          if (v['cartella'] != true) VoceRemota(v['nome'] as String, (v['dimensione'] as num).toInt(), (v['modificato'] as num).toInt()),
      ];
  @override
  Future<bool> scarica(String rel, String dest) => CartellaCondivisaNativa.scarica(rel, dest);
  @override
  Future<void> carica(String src, String rel) => CartellaCondivisaNativa.carica(src, rel);
  @override
  Future<void> rimuovi(String rel) => CartellaCondivisaNativa.rimuovi(rel);
}

class _CartellaLocale implements Cartella {
  _CartellaLocale(this.radice);
  final String radice;
  String _p(String rel) => p.joinAll([radice, ...rel.split('/').where((x) => x.isNotEmpty && x != '..' && x != '.')]);

  @override
  Future<List<VoceRemota>> elenca(String dir) async {
    final d = Directory(_p(dir));
    if (!await d.exists()) return [];
    final out = <VoceRemota>[];
    await for (final f in d.list()) {
      if (f is! File) continue;
      var nome = p.basename(f.path);
      if (nome.startsWith('.') && nome.endsWith('.icloud')) {
        nome = nome.substring(1, nome.length - 7); // in iCloud ma non ancora scaricato sul Mac
      } else if (nome.startsWith('.') || nome.endsWith('.tmp')) {
        continue;
      }
      final st = await f.stat();
      out.add(VoceRemota(nome, st.size, st.modified.millisecondsSinceEpoch));
    }
    return out;
  }

  @override
  Future<bool> scarica(String rel, String dest) async {
    final f = File(_p(rel));
    if (!await f.exists()) return false;
    await Directory(p.dirname(dest)).create(recursive: true);
    await f.copy(dest);
    return true;
  }

  @override
  Future<void> carica(String src, String rel) async {
    final dest = File(_p(rel));
    await dest.parent.create(recursive: true);
    final tmp = File('${dest.path}.tmp');
    await File(src).copy(tmp.path);
    await tmp.rename(dest.path);
  }

  @override
  Future<void> rimuovi(String rel) async {
    final f = File(_p(rel));
    if (await f.exists()) await f.delete();
  }
}

/// Sincronizzazione dei documenti di Codex attraverso una cartella condivisa, senza account.
/// Ogni dispositivo ricorda com'erano le cose all'ultima sincronizzazione: così sa chi ha cambiato,
/// aggiunto o eliminato cosa. Se un documento cambia da entrambe le parti vince il più recente e
/// l'altra versione resta nella cronologia delle versioni.
///
/// Nella cartella: documenti/<nome>.pdf, documenti/<nome>.pdf.info.json (titolo, pagina di lettura,
/// preferito, modo di lettura), impostazioni/Codex - firme e impostazioni.json.
class Sincronia {
  Sincronia._();
  static final Sincronia istanza = Sincronia._();

  final nomeCartella = ValueNotifier<String?>(null);
  final inCorso = ValueNotifier<bool>(false);
  final ultima = ValueNotifier<DateTime?>(null);
  final errore = ValueNotifier<String?>(null);

  String? _percorso; // Mac e Windows
  Map<String, dynamic> _stato = {};
  Timer? _attesa;
  bool _ancora = false;
  bool _applicando = false;

  bool get nativa => Platform.isIOS || Platform.isAndroid;
  bool get collegata => nomeCartella.value != null;

  Future<File> get _fileStato async {
    final d = await getApplicationSupportDirectory();
    return File(p.join(d.path, 'sincronia.json'));
  }

  Future<void> _salvaStato() async {
    try {
      await (await _fileStato).writeAsString(jsonEncode({'percorso': _percorso, 'stato': _stato, 'ultima': ultima.value?.toIso8601String()}));
    } catch (_) {}
  }

  Cartella? get cartella {
    if (!collegata) return null;
    if (nativa) return _CartellaNativa();
    return _percorso == null ? null : _CartellaLocale(_percorso!);
  }

  /// All'avvio: ricorda la cartella e sincronizza; poi dopo ogni cambiamento.
  Future<void> avvio() async {
    try {
      final f = await _fileStato;
      if (await f.exists()) {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        _percorso = j['percorso'] as String?;
        _stato = Map<String, dynamic>.from(j['stato'] as Map? ?? {});
        ultima.value = DateTime.tryParse(j['ultima'] as String? ?? '');
      }
      if (nativa) {
        nomeCartella.value = await CartellaCondivisaNativa.nome();
      } else {
        // la cartella scelta prima per le sole firme diventa la cartella di sincronizzazione
        final vecchia = Impostazioni.istanza.cartellaSincronizzazione.value;
        if (_percorso == null && vecchia.isNotEmpty) _percorso = vecchia;
        if (_percorso != null && await Directory(_percorso!).exists()) nomeCartella.value = p.basename(_percorso!);
      }
    } catch (_) {}
    Biblioteca.istanza.addListener(cambiato);
    final imp = Impostazioni.istanza;
    for (final n in <Listenable>[imp.firme, imp.stiliStrumenti, imp.autore]) {
      n.addListener(cambiato);
    }
    if (collegata) unawaited(sincronizza());
  }

  void cambiato() {
    if (_applicando || !collegata) return;
    _attesa?.cancel();
    _attesa = Timer(const Duration(seconds: 4), sincronizza);
  }

  Future<bool> scegli() async {
    String? nome;
    if (nativa) {
      nome = await CartellaCondivisaNativa.scegli();
    } else {
      final d = await FilePicker.platform.getDirectoryPath(dialogTitle: 'Cartella condivisa di Codex');
      if (d != null) {
        _percorso = d;
        nome = p.basename(d);
      }
    }
    if (nome == null) return false;
    _stato = {}; // nuova cartella: si confronta tutto da capo
    nomeCartella.value = nome;
    await _salvaStato();
    unawaited(sincronizza());
    return true;
  }

  Future<void> scollega() async {
    if (nativa) await CartellaCondivisaNativa.scollega();
    _percorso = null;
    _stato = {};
    nomeCartella.value = null;
    ultima.value = null;
    errore.value = null;
    Impostazioni.istanza.cartellaSincronizzazione.value = '';
    await _salvaStato();
  }

  /// Impronta FNV-1a (64 bit): confronta i dati senza dipendere dall'ora del file.
  static String _impronta(String s) {
    var h = 0xcbf29ce484222325;
    for (final c in utf8.encode(s)) {
      h ^= c;
      h = (h * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    return h.toRadixString(16);
  }

  static Map<String, dynamic> _info(VoceBiblioteca v) => {
        'titolo': v.titolo,
        'pagina': v.pagina,
        'pagine': v.pagine,
        'preferito': v.preferito,
        'disposizione': v.disposizione,
      };

  Future<void> sincronizza() async {
    final c = cartella;
    if (c == null) return;
    if (inCorso.value) {
      _ancora = true;
      return;
    }
    inCorso.value = true;
    errore.value = null;
    try {
      do {
        _ancora = false;
        await _passata(c);
      } while (_ancora);
      ultima.value = DateTime.now();
    } catch (e) {
      errore.value = '$e'.replaceFirst('PlatformException', '').replaceAll(RegExp(r'^\(|\)$'), '');
    } finally {
      inCorso.value = false;
      await _salvaStato();
    }
  }

  Future<Directory> _tmp() async {
    final d = Directory(p.join((await getTemporaryDirectory()).path, 'codex-sincronia'));
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  Future<String> _firmaLocale(File f) async => '${await f.length()}:${(await f.lastModified()).millisecondsSinceEpoch}';

  Future<void> _passata(Cartella c) async {
    final bib = Biblioteca.istanza;
    final dir = bib.cartellaDocumenti.path;
    final tmp = await _tmp();

    final remoti = {for (final v in await c.elenca('documenti')) v.nome: v};
    // cartella vuota ma prima piena: quasi certamente non raggiungibile (rete, servizio cloud non pronto).
    // Meglio fermarsi che scambiarlo per «eliminato tutto altrove».
    if (remoti.isEmpty && _stato.entries.any((e) => e.key.startsWith('d:') && e.value is Map && (e.value as Map)['f'] != null)) {
      throw 'cartella condivisa vuota o non raggiungibile: nessuna modifica fatta';
    }
    final locali = <String, File>{};
    await for (final f in bib.cartellaDocumenti.list()) {
      if (f is File && f.path.toLowerCase().endsWith('.pdf')) locali[p.basename(f.path)] = f;
    }
    final nomi = <String>{
      ...locali.keys,
      for (final n in remoti.keys)
        if (n.toLowerCase().endsWith('.pdf')) n,
      for (final k in _stato.keys)
        if (k.startsWith('d:')) k.substring(2),
    };
    var arrivati = false;
    for (final nome in nomi) {
      final k = 'd:$nome';
      final locale = locali[nome];
      final remoto = remoti[nome];
      final infoRemota = remoti['$nome.info.json'];
      final st = _stato[k] as Map?;
      // un documento aperto in Codex si lascia stare: lo si sincronizza dopo averlo chiuso
      if (locale != null && DocumentoAperto.aperti.contains(locale.path)) {
        _ancoraDopo();
        continue;
      }
      final percorso = p.join(dir, nome);
      final voce = bib.voce(percorso);
      final firmaL = locale == null ? null : await _firmaLocale(locale);
      final infoL = voce == null ? null : _impronta(jsonEncode(_info(voce)));
      final cambioL = firmaL != null && (st == null || st['fl'] != firmaL);
      final cambioR = remoto != null && (st == null || st['f'] != remoto.firma);

      Future<void> inviaInfo() async {
        final v = bib.voce(percorso);
        if (v == null) return;
        final f = File(p.join(tmp.path, 'info.json'));
        await f.writeAsString(jsonEncode({..._info(v), 'modificato': DateTime.now().toUtc().toIso8601String()}));
        await c.carica(f.path, 'documenti/$nome.info.json');
      }

      Future<void> invia() async {
        // prima il PDF, poi la scheda che lo annuncia
        await c.carica(locale!.path, 'documenti/$nome');
        await inviaInfo();
      }

      Future<void> riceviInfo() async {
        if (infoRemota == null) return;
        final f = File(p.join(tmp.path, 'info-ricevuta.json'));
        if (!await c.scarica('documenti/$nome.info.json', f.path)) return;
        try {
          final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
          _applicando = true;
          bib.daSincronia(percorso, j);
        } catch (_) {
        } finally {
          _applicando = false;
        }
      }

      /// Scarica il PDF solo se è arrivato per intero; la versione di qui resta nella cronologia.
      Future<bool> ricevi() async {
        if (remoto == null || remoto.dimensione <= 0) return false;
        final arrivo = File(p.join(tmp.path, 'ricevuto.pdf'));
        if (!await c.scarica('documenti/$nome', arrivo.path)) return false;
        if (await arrivo.length() < remoto.dimensione) {
          await arrivo.delete();
          return false;
        }
        if (await File(percorso).exists()) await Versioni.istanza.conserva(percorso, descrizione: 'Prima della sincronizzazione');
        await arrivo.copy(percorso);
        await arrivo.delete();
        try {
          await File(bib.miniatura(percorso)).delete();
          bib.miniaturaCambiata();
        } catch (_) {}
        arrivati = true;
        return true;
      }

      if (locale != null && remoto == null) {
        if (st == null || cambioL) {
          await invia();
        } else {
          // eliminato su un altro dispositivo: qui si toglie, ma resta nella cronologia delle versioni
          await Versioni.istanza.conserva(percorso, descrizione: 'Eliminato su un altro dispositivo');
          _applicando = true;
          try {
            final v = bib.voce(percorso);
            if (v != null) {
              await bib.rimuovi(v, elimina: true);
            } else {
              await locale.delete();
            }
          } finally {
            _applicando = false;
          }
          _stato.remove(k);
          continue;
        }
      } else if (locale == null && remoto != null) {
        if (st == null || cambioR) {
          if (!await ricevi()) continue; // non ancora arrivato per intero: alla prossima
          await riceviInfo();
        } else {
          // eliminato qui: lo si toglie anche dalla cartella
          await c.rimuovi('documenti/$nome.info.json');
          await c.rimuovi('documenti/$nome');
          _stato.remove(k);
          continue;
        }
      } else if (locale != null && remoto != null) {
        if (st == null) {
          // prima volta con il documento da entrambe le parti: se sono diversi vince il più recente
          if (remoto.dimensione != await locale.length()) {
            if (remoto.modificato > (await locale.lastModified()).millisecondsSinceEpoch) {
              await ricevi();
            } else {
              await c.carica(locale.path, 'documenti/$nome');
            }
          }
        } else if (cambioR && (!cambioL || remoto.modificato > (await locale.lastModified()).millisecondsSinceEpoch)) {
          if (cambioL) {
            // cambiato anche qui: la versione di qui va nella cronologia prima di essere sostituita
            await Versioni.istanza.conserva(percorso, descrizione: 'Modificato anche su un altro dispositivo');
          }
          await ricevi();
        } else if (cambioL) {
          await c.carica(locale.path, 'documenti/$nome');
        }
        // scheda (pagina di lettura, preferito…)
        final cambioInfoR = infoRemota != null && (st == null || st['i'] != infoRemota.firma);
        final cambioInfoL = infoL != null && (st == null || st['il'] != infoL);
        if (cambioInfoR && !(cambioInfoL && st != null)) {
          await riceviInfo();
        } else if (cambioInfoL || infoRemota == null) {
          await inviaInfo();
        }
      } else {
        _stato.remove(k);
        continue;
      }
      _stato[k] = {}; // completato sotto, con le firme aggiornate
    }
    if (arrivati) {
      _applicando = true;
      try {
        await bib.aggiornaCartella();
      } finally {
        _applicando = false;
      }
    }

    // ---- firme, ID digitali, azioni guidate
    await _impostazioni(c, tmp);

    // ---- firme aggiornate
    final rem2 = {for (final v in await c.elenca('documenti')) v.nome: v};
    for (final k in _stato.keys.toList()) {
      if (!k.startsWith('d:')) continue;
      final nome = k.substring(2);
      final f = File(p.join(dir, nome));
      final v = bib.voce(f.path);
      _stato[k] = {
        'f': rem2[nome]?.firma,
        'fl': await f.exists() ? await _firmaLocale(f) : null,
        'i': rem2['$nome.info.json']?.firma,
        'il': v == null ? null : _impronta(jsonEncode(_info(v))),
      };
    }
    _stato.removeWhere((k, v) => k.startsWith('d:') && v is Map && v['f'] == null && v['fl'] == null);
  }

  void _ancoraDopo() {
    // si riprova più tardi, quando il documento sarà chiuso
    _attesa?.cancel();
    _attesa = Timer(const Duration(seconds: 30), sincronizza);
  }

  Future<void> _impostazioni(Cartella c, Directory tmp) async {
    const rel = 'impostazioni/${Sincronizzazione.nomeFile}';
    final remoti = {for (final v in await c.elenca('impostazioni')) v.nome: v};
    final r = remoti[Sincronizzazione.nomeFile];
    final st = _stato['impostazioni'] as Map?;
    if (r != null && (st == null || st['r'] != r.firma)) {
      final f = File(p.join(tmp.path, 'impostazioni.json'));
      if (await c.scarica(rel, f.path)) {
        try {
          _applicando = true;
          await Sincronizzazione.istanza.unisci(jsonDecode(await f.readAsString()) as Map<String, dynamic>);
        } catch (_) {
        } finally {
          _applicando = false;
        }
      }
    }
    final pacchetto = await Sincronizzazione.istanza.pacchetto();
    final impronta = _impronta(jsonEncode({...pacchetto}..remove('data')));
    if (r == null || st == null || st['l'] != impronta || st['r'] != r.firma) {
      final f = File(p.join(tmp.path, 'impostazioni-invio.json'));
      await f.writeAsString(const JsonEncoder.withIndent(' ').convert(pacchetto));
      await c.carica(f.path, rel);
    }
    final dopo = {for (final v in await c.elenca('impostazioni')) v.nome: v};
    _stato['impostazioni'] = {'r': dopo[Sincronizzazione.nomeFile]?.firma, 'l': impronta};
  }
}
