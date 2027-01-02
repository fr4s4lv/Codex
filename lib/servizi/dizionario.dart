import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Controllo ortografico in italiano, sul dispositivo: dizionario di frequenza delle parole più le parole aggiunte.
class Dizionario {
  Dizionario._();
  static final istanza = Dizionario._();

  final Map<String, int> _frequenze = {};
  final Set<String> _personali = {};
  bool _caricato = false, _inCorso = false;

  bool get pronto => _caricato && _frequenze.isNotEmpty;

  Future<void> carica() async {
    if (_caricato || _inCorso) return;
    _inCorso = true;
    try {
      final b = (await rootBundle.load('assets/dizionario/it.txt.gz')).buffer.asUint8List();
      final testo = utf8.decode(gzip.decode(b));
      for (final riga in const LineSplitter().convert(testo)) {
        final t = riga.indexOf('\t');
        if (t <= 0) continue;
        _frequenze[riga.substring(0, t)] = int.tryParse(riga.substring(t + 1)) ?? 1;
      }
    } catch (_) {}
    try {
      final f = await _filePersonali;
      if (await f.exists()) _personali.addAll(const LineSplitter().convert(await f.readAsString()));
    } catch (_) {}
    _caricato = true;
    _inCorso = false;
  }

  Future<File> get _filePersonali async => File(p.join((await getApplicationSupportDirectory()).path, 'parole_aggiunte.txt'));

  Future<void> aggiungi(String parola) async {
    _personali.add(parola.toLowerCase());
    try {
      await (await _filePersonali).writeAsString(_personali.join('\n'));
    } catch (_) {}
  }

  static final _lettere = RegExp(r"^[\p{L}']+$", unicode: true);

  /// true se la parola va segnalata (non è nel dizionario).
  bool errata(String parola) {
    if (!pronto) return false;
    var w = parola.replaceAll('’', "'");
    if (w.length < 2 || !_lettere.hasMatch(w)) return false;
    if (w.toUpperCase() == w) return false; // sigle
    w = w.toLowerCase();
    if (_frequenze.containsKey(w) || _personali.contains(w)) return false;
    // elisioni e apostrofi: «dell'anno», «l'altro»
    final a = w.indexOf("'");
    if (a > 0) {
      final prima = w.substring(0, a + 1), dopo = w.substring(a + 1);
      if ((_frequenze.containsKey(prima) || prima.length <= 5) && (dopo.isEmpty || !errata(dopo))) return false;
    }
    return true;
  }

  static const _alfabeto = 'abcdefghijklmnopqrstuvwxyzàèéìòù';

  Iterable<String> _modifiche(String w) sync* {
    for (var i = 0; i <= w.length; i++) {
      final a = w.substring(0, i), b = w.substring(i);
      if (b.isNotEmpty) yield a + b.substring(1); // tolta una lettera
      if (b.length > 1) yield a + b[1] + b[0] + b.substring(2); // lettere scambiate
      for (final c in _alfabeto.split('')) {
        if (b.isNotEmpty) yield a + c + b.substring(1); // lettera cambiata
        yield a + c + b; // lettera aggiunta
      }
    }
  }

  /// Parole simili, le più comuni prima.
  List<String> suggerimenti(String parola, {int quanti = 5}) {
    if (!pronto) return const [];
    final w = parola.toLowerCase();
    final trovate = <String, int>{};
    for (final m in _modifiche(w)) {
      final f = _frequenze[m];
      if (f != null) trovate[m] = f;
    }
    if (trovate.length < quanti && w.length > 3) {
      for (final m in _modifiche(w).toSet()) {
        for (final m2 in _modifiche(m)) {
          final f = _frequenze[m2];
          if (f != null) trovate[m2] = (trovate[m2] ?? 0) + f ~/ 50;
        }
        if (trovate.length > 40) break;
      }
    }
    final l = trovate.keys.toList()..sort((a, b) => trovate[b]!.compareTo(trovate[a]!));
    // stesse maiuscole della parola scritta
    String adatta(String s) => parola.isNotEmpty && parola[0] == parola[0].toUpperCase() && parola[0] != parola[0].toLowerCase() ? s[0].toUpperCase() + s.substring(1) : s;
    return [for (final s in l.take(quanti)) adatta(s)];
  }
}
