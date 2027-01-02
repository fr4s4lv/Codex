import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../motore/font/truetype.dart';
import '../motore/modifica_testo.dart';

/// Un carattere disponibile per la modifica: installato nel sistema, scaricato con Codex o incluso nell'app.
class VoceCarattere {
  final String percorso; // file, oppure «asset:…» per quelli inclusi
  final int indice; // nella raccolta .ttc
  final String famiglia, stile, nomeCompleto, genere, origine;
  final int peso;
  final bool corsivo, incorporabile;
  const VoceCarattere({
    required this.percorso,
    this.indice = 0,
    required this.famiglia,
    required this.stile,
    required this.nomeCompleto,
    required this.genere,
    required this.origine,
    required this.peso,
    required this.corsivo,
    required this.incorporabile,
  });

  Map<String, dynamic> get json => {
        'p': percorso,
        'i': indice,
        'f': famiglia,
        's': stile,
        'n': nomeCompleto,
        'g': genere,
        'o': origine,
        'w': peso,
        'c': corsivo,
        'e': incorporabile,
      };

  static VoceCarattere da(Map<String, dynamic> j) => VoceCarattere(
        percorso: j['p'] as String,
        indice: (j['i'] as num).toInt(),
        famiglia: j['f'] as String,
        stile: j['s'] as String,
        nomeCompleto: j['n'] as String,
        genere: j['g'] as String,
        origine: j['o'] as String,
        peso: (j['w'] as num).toInt(),
        corsivo: j['c'] == true,
        incorporabile: j['e'] == true,
      );
}

/// Nome leggibile del font di un PDF: senza il prefisso del sottoinsieme (ABCDEF+) e con le abbreviazioni sciolte.
(String famiglia, String stile) nomePulito(String nomeBase) {
  var n = nomeBase.replaceFirst(RegExp(r'^[A-Z]{6}\+'), '');
  n = n.replaceAll(RegExp(r'(PSMT|MT|PS)$'), '').replaceAll(RegExp(r'(PSMT|MT|PS)(?=[-,])'), '');
  final parti = n.split(RegExp(r'[-,]'));
  var famiglia = parti.first;
  var stile = parti.length > 1 ? parti.sublist(1).join(' ') : '';
  // stile attaccato al nome (TimesNewRomanBold)
  final m = RegExp(r'(Bold|Italic|Oblique|Regular|Light|Medium|Semibold|SemiBold|Black|Heavy|Thin|Condensed|Book)+$').firstMatch(famiglia);
  if (m != null && m.start > 0 && stile.isEmpty) {
    stile = famiglia.substring(m.start);
    famiglia = famiglia.substring(0, m.start);
  }
  String spazia(String s) => s
      .replaceAllMapped(RegExp(r'(?<=[a-z])(?=[A-Z])'), (_) => ' ')
      .replaceAllMapped(RegExp(r'(?<=[A-Z])(?=[A-Z][a-z])'), (_) => ' ')
      .replaceAll('_', ' ')
      .trim();
  const abbreviazioni = {
    'Bd': 'Bold', 'Bol': 'Bold', 'It': 'Italic', 'Ital': 'Italic', 'Smbd': 'Semibold', 'Sb': 'Semibold', 'Rg': 'Regular', 'Reg': 'Regular', 'Roman': 'Regular',
    'Lt': 'Light', 'Md': 'Medium', 'Med': 'Medium', 'Blk': 'Black', 'Hv': 'Heavy', 'Cn': 'Condensed', 'Cond': 'Condensed', 'Ext': 'Extended', 'Obl': 'Oblique',
    'Premr': 'Premier', 'Std': 'Std', 'Bk': 'Book',
  };
  const nelNome = {'Premr': 'Premier', 'Std': 'Std'};
  String sciogli(String s, Map<String, String> m) => spazia(s).split(' ').map((w) => m[w] ?? w).join(' ');
  final f = sciogli(famiglia, nelNome), st = sciogli(stile, abbreviazioni);
  return (f.isEmpty ? nomeBase : f, st);
}

String _chiave(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

/// Caratteri commerciali diffusi e alternative libere (Google Fonts) di forma simile.
const alternativeLibere = <String, List<String>>{
  'helvetica': ['Arimo', 'Inter', 'Roboto'],
  'helveticaneue': ['Inter', 'Arimo', 'Roboto'],
  'arial': ['Arimo', 'Liberation Sans', 'Roboto'],
  'timesnewroman': ['Tinos', 'Liberation Serif'],
  'times': ['Tinos', 'Liberation Serif'],
  'courier': ['Cousine', 'Courier Prime'],
  'couriernew': ['Cousine', 'Courier Prime'],
  'garamond': ['EB Garamond', 'Cormorant Garamond'],
  'adobegaramond': ['EB Garamond', 'Cormorant Garamond'],
  'garamondpremier': ['EB Garamond', 'Cormorant Garamond'],
  'itcgaramond': ['EB Garamond'],
  'minion': ['Crimson Pro', 'Crimson Text'],
  'myriad': ['PT Sans', 'Source Sans 3'],
  'futura': ['Jost', 'Nunito Sans'],
  'gillsans': ['Lato', 'Cabin'],
  'frutiger': ['Noto Sans', 'Hind'],
  'palatino': ['Crimson Pro', 'EB Garamond'],
  'palatinolinotype': ['Crimson Pro', 'EB Garamond'],
  'bookantiqua': ['Crimson Pro'],
  'baskerville': ['Libre Baskerville'],
  'bodoni': ['Libre Bodoni', 'Bodoni Moda'],
  'caslon': ['Libre Caslon Text'],
  'calibri': ['Carlito'],
  'cambria': ['Caladea'],
  'georgia': ['Gelasio'],
  'verdana': ['Noto Sans', 'Open Sans'],
  'tahoma': ['Noto Sans'],
  'segoeui': ['Open Sans', 'Noto Sans'],
  'sfpro': ['Inter'],
  'sanfrancisco': ['Inter'],
  'didot': ['GFS Didot', 'Playfair Display'],
  'centurygothic': ['Questrial', 'Didact Gothic'],
  'optima': ['Marcellus'],
  'rockwell': ['Arvo', 'Roboto Slab'],
  'avenir': ['Nunito Sans'],
  'univers': ['Roboto'],
  'comicsansms': ['Comic Neue'],
  'impact': ['Anton'],
  'consolas': ['Inconsolata'],
  'menlo': ['JetBrains Mono'],
  'monaco': ['JetBrains Mono'],
  'bookman': ['Libre Baskerville'],
  'century': ['Crimson Pro'],
  'franklingothic': ['Libre Franklin'],
  'trajan': ['Cinzel'],
};

/// Alternative libere per un nome di carattere (anche parziale: «Garamond Premier Pro» → Garamond).
List<String> alternativePer(String famiglia) {
  final k = _chiave(famiglia);
  for (final e in alternativeLibere.entries) {
    if (k == e.key || k.startsWith(e.key) || (e.key.length > 5 && k.contains(e.key))) return e.value;
  }
  return const [];
}

int pesoDaStile(String stile) {
  final s = stile.toLowerCase();
  if (s.contains('thin') || s.contains('hairline')) return 100;
  if (s.contains('extralight') || s.contains('ultralight')) return 200;
  if (s.contains('semibold') || s.contains('demibold')) return 600;
  if (s.contains('extrabold') || s.contains('ultrabold')) return 800;
  if (s.contains('black') || s.contains('heavy')) return 900;
  if (s.contains('bold')) return 700;
  if (s.contains('medium')) return 500;
  if (s.contains('light')) return 300;
  return 400;
}

List<VoceCarattere> _leggiFile(String percorso, String origine) {
  final out = <VoceCarattere>[];
  try {
    final d = File(percorso).readAsBytesSync();
    for (var i = 0; i < FontTrueType.quantiIn(d); i++) {
      try {
        final f = FontTrueType(d, indice: i);
        out.add(VoceCarattere(
          percorso: percorso,
          indice: i,
          famiglia: f.famiglia,
          stile: f.stile,
          nomeCompleto: f.nomeCompleto,
          genere: f.genere,
          origine: origine,
          peso: f.peso,
          corsivo: f.corsivo || f.angoloCorsivo != 0 || f.stile.toLowerCase().contains('italic'),
          incorporabile: f.incorporabile,
        ));
      } catch (_) {}
    }
  } catch (_) {}
  return out;
}

/// Tutti i caratteri che Codex può usare nella modifica, con la scelta del più simile a quello originale.
class RaccoltaCaratteri {
  RaccoltaCaratteri._();
  static final istanza = RaccoltaCaratteri._();

  final List<VoceCarattere> voci = [];
  final Map<String, Uint8List> _asset = {};
  final Map<String, FontTrueType> _caricati = {};
  bool _avviata = false;
  late Directory cartellaScaricati;

  static List<String> get cartelleSistema {
    final casa = Platform.environment['HOME'] ?? '';
    if (Platform.isMacOS) return ['/System/Library/Fonts', '/System/Library/Fonts/Supplemental', '/Library/Fonts', '$casa/Library/Fonts'];
    if (Platform.isWindows) {
      final win = Platform.environment['WINDIR'] ?? r'C:\Windows';
      final locale = Platform.environment['LOCALAPPDATA'] ?? '';
      return ['$win\\Fonts', if (locale.isNotEmpty) '$locale\\Microsoft\\Windows\\Fonts'];
    }
    if (Platform.isAndroid) return ['/system/fonts', '/product/fonts'];
    if (Platform.isLinux) return ['/usr/share/fonts', '$casa/.local/share/fonts'];
    return const [];
  }

  Future<void> avvia() async {
    if (_avviata) return;
    _avviata = true;
    final supporto = await getApplicationSupportDirectory();
    cartellaScaricati = Directory(p.join(supporto.path, 'caratteri'));
    await cartellaScaricati.create(recursive: true);
    // caratteri inclusi nell'app
    for (final (a, fam, gen, peso) in const [
      ('assets/fonts/Inter.ttf', 'Inter', 'senzaGrazie', 400),
      ('assets/fonts/CormorantGaramond.ttf', 'Cormorant Garamond', 'grazie', 400),
    ]) {
      try {
        _asset[a] = (await rootBundle.load(a)).buffer.asUint8List();
        voci.add(VoceCarattere(percorso: 'asset:$a', famiglia: fam, stile: 'Regular', nomeCompleto: fam, genere: gen, origine: 'app', peso: peso, corsivo: false, incorporabile: true));
      } catch (_) {}
    }
    await aggiorna();
  }

  File get _indice => File(p.join(cartellaScaricati.parent.path, 'caratteri_indice.json'));

  /// Rilegge le cartelle (solo i file nuovi o cambiati vengono analizzati, fuori dal filo dell'interfaccia).
  Future<void> aggiorna() async {
    Map<String, dynamic> cache = {};
    try {
      cache = jsonDecode(await _indice.readAsString()) as Map<String, dynamic>;
    } catch (_) {}
    final cartelle = <(String, String)>[(cartellaScaricati.path, 'scaricato'), for (final c in cartelleSistema) (c, 'sistema')];
    final daLeggere = <(String, String)>[];
    final nuovaCache = <String, dynamic>{};
    final trovate = <VoceCarattere>[];
    for (final (c, origine) in cartelle) {
      final d = Directory(c);
      if (!await d.exists()) continue;
      try {
        await for (final f in d.list(recursive: true, followLinks: false)) {
          if (f is! File) continue;
          final est = p.extension(f.path).toLowerCase();
          if (est != '.ttf' && est != '.ttc' && est != '.otf') continue;
          final mt = (await f.lastModified()).millisecondsSinceEpoch;
          final c0 = cache[f.path];
          if (c0 is Map && c0['m'] == mt) {
            nuovaCache[f.path] = c0;
            for (final v in (c0['v'] as List)) {
              trovate.add(VoceCarattere.da(Map<String, dynamic>.from(v as Map)));
            }
          } else {
            daLeggere.add((f.path, origine));
          }
        }
      } catch (_) {}
    }
    if (daLeggere.isNotEmpty) {
      final letti = await Isolate.run(() => [for (final (f, o) in daLeggere) (f, _leggiFile(f, o))]);
      for (final (f, vv) in letti) {
        nuovaCache[f] = {'m': File(f).lastModifiedSync().millisecondsSinceEpoch, 'v': [for (final v in vv) v.json]};
        trovate.addAll(vv);
      }
    }
    voci.removeWhere((v) => v.origine != 'app');
    voci.addAll(trovate);
    try {
      await _indice.writeAsString(jsonEncode(nuovaCache));
    } catch (_) {}
  }

  /// Aggiunge un file appena scaricato.
  Future<List<VoceCarattere>> aggiungi(String percorso) async {
    final vv = await Isolate.run(() => _leggiFile(percorso, 'scaricato'));
    voci.removeWhere((v) => v.percorso == percorso);
    voci.addAll(vv);
    return vv;
  }

  List<String> get famiglie => {for (final v in voci) v.famiglia}.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

  bool haFamiglia(String famiglia) => voci.any((v) => _chiave(v.famiglia) == _chiave(famiglia));

  FontTrueType? carica(VoceCarattere v) {
    final k = '${v.percorso}#${v.indice}';
    final gia = _caricati[k];
    if (gia != null) return gia;
    try {
      final d = v.percorso.startsWith('asset:') ? _asset[v.percorso.substring(6)] : File(v.percorso).readAsBytesSync();
      if (d == null) return null;
      final f = FontTrueType(d, indice: v.indice);
      if (_caricati.length > 24) _caricati.remove(_caricati.keys.first);
      _caricati[k] = f;
      return f;
    } catch (_) {
      return null;
    }
  }

  /// Variante di una famiglia più vicina per peso e corsivo.
  VoceCarattere? variante(String famiglia, {int peso = 400, bool corsivo = false}) {
    final l = voci.where((v) => _chiave(v.famiglia) == _chiave(famiglia) && v.incorporabile).toList();
    if (l.isEmpty) return null;
    l.sort((a, b) => ((a.peso - peso).abs() + (a.corsivo == corsivo ? 0 : 300)).compareTo((b.peso - peso).abs() + (b.corsivo == corsivo ? 0 : 300)));
    return l.first;
  }

  /// Il carattere più simile a quello dello stile, fra quelli che hanno tutte le lettere del testo.
  FontTrueType? piuSimile(StileCarattere s, String testo) {
    if (voci.isEmpty) return null;
    final (fam, stile) = s.nomeDesiderato != null ? (s.nomeDesiderato!, '') : (s.font == null ? ('', '') : nomePulito(s.font!.nomeBase));
    final k = _chiave(fam);
    final peso = s.grassetto ? math.max(700, pesoDaStile(stile)) : pesoDaStile(stile);
    final corsivo = s.corsivo || stile.toLowerCase().contains('italic') || stile.toLowerCase().contains('oblique');
    final genere = s.font != null ? (s.font!.monospaziato ? 'mono' : (s.font!.conGrazie ? 'grazie' : 'senzaGrazie')) : switch (s.famiglia) { 'Times' => 'grazie', 'Courier' => 'mono', _ => 'senzaGrazie' };
    final alternative = {for (final a in alternativePer(fam)) _chiave(a)};
    double punteggio(VoceCarattere v) {
      final kv = _chiave(v.famiglia);
      var t = 0.0;
      if (k.isNotEmpty) {
        if (kv == k) {
          t += 220;
        } else if (k.length > 3 && (kv.startsWith(k) || k.startsWith(kv))) {
          t += 140;
        } else if (alternative.contains(kv)) {
          t += 110;
        }
      }
      if (v.genere == genere) t += 40;
      t -= (v.peso - peso).abs() / 12;
      if (v.corsivo == corsivo) t += 25;
      if (v.origine == 'scaricato') t += 4;
      return t;
    }

    final candidati = voci.where((v) => v.incorporabile).toList()..sort((a, b) => punteggio(b).compareTo(punteggio(a)));
    final lettere = testo.replaceAll(RegExp(r'\s'), '');
    for (final v in candidati.take(40)) {
      final f = carica(v);
      if (f != null && f.haTutti(lettere)) return f;
    }
    return null;
  }
}

