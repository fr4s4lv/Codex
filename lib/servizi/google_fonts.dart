import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'caratteri.dart';

/// Una famiglia del catalogo di Google Fonts (tutti a licenza libera).
class FamigliaLibera {
  final String nome, categoria;
  final List<String> varianti; // «400», «700i»…
  final int popolarita;
  const FamigliaLibera(this.nome, this.categoria, this.varianti, this.popolarita);

  String get categoriaLeggibile => switch (categoria.toUpperCase().replaceAll(' ', '_')) {
        'SERIF' => 'con grazie',
        'SANS_SERIF' => 'senza grazie',
        'MONOSPACE' => 'a spaziatura fissa',
        'HANDWRITING' => 'calligrafico',
        'DISPLAY' => 'decorativo',
        _ => categoria.toLowerCase(),
      };
}

String _chiave(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

/// Ricerca e scaricamento dei caratteri liberi da Google Fonts (serve la connessione solo in quel momento).
class CaratteriLiberi {
  CaratteriLiberi._();
  static final istanza = CaratteriLiberi._();

  List<FamigliaLibera>? _catalogo;

  Future<File> get _cache async => File(p.join((await getApplicationSupportDirectory()).path, 'google_fonts.json'));

  Future<Uint8List> _scarica(String url) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final r = await (await c.getUrl(Uri.parse(url))).close();
      if (r.statusCode != 200) throw HttpException('errore ${r.statusCode}', uri: Uri.parse(url));
      final b = BytesBuilder(copy: false);
      await for (final x in r) {
        b.add(x);
      }
      return b.toBytes();
    } finally {
      c.close();
    }
  }

  /// Catalogo (conservato per una settimana).
  Future<List<FamigliaLibera>> catalogo() async {
    if (_catalogo != null) return _catalogo!;
    final f = await _cache;
    String? testo;
    if (await f.exists() && DateTime.now().difference(await f.lastModified()).inDays < 7) testo = await f.readAsString();
    if (testo == null) {
      try {
        testo = utf8.decode(await _scarica('https://fonts.google.com/metadata/fonts'));
        if (testo.startsWith(")]}'")) testo = testo.substring(4);
        await f.writeAsString(testo);
      } catch (_) {
        if (await f.exists()) testo = await f.readAsString();
        if (testo == null) rethrow;
      }
    }
    final j = jsonDecode(testo) as Map<String, dynamic>;
    _catalogo = [
      for (final x in (j['familyMetadataList'] as List))
        FamigliaLibera(
          x['family'] as String,
          (x['category'] as String?) ?? '',
          [for (final k in ((x['fonts'] as Map?) ?? const {}).keys) '$k'],
          (x['popularity'] as num?)?.toInt() ?? 99999,
        ),
    ];
    return _catalogo!;
  }

  /// Famiglia con questo nome (o la più vicina, se il nome è quello del PDF con varianti e sigle).
  Future<FamigliaLibera?> cerca(String nome) async {
    final l = await catalogo();
    final k = _chiave(nome);
    for (final f in l) {
      if (_chiave(f.nome) == k) return f;
    }
    // «Garamond Premier Pro» non c'è, ma «EB Garamond» sì: quella va fra le alternative, non qui
    FamigliaLibera? migliore;
    for (final f in l) {
      final kf = _chiave(f.nome);
      if (kf.length >= 4 && k.startsWith(kf) && (migliore == null || kf.length > _chiave(migliore.nome).length)) migliore = f;
    }
    return migliore;
  }

  /// Scarica le varianti normali, grassetto e corsivo della famiglia nella raccolta di Codex.
  Future<List<String>> scarica(FamigliaLibera f) async {
    final scelte = ['400', '400i', '700', '700i'].where(f.varianti.contains).toList();
    if (scelte.isEmpty && f.varianti.isNotEmpty) scelte.add(f.varianti.first);
    final css = utf8.decode(await _scarica('https://fonts.googleapis.com/css?family=${Uri.encodeComponent(f.nome).replaceAll('%20', '+')}:${scelte.join(',')}'));
    final blocchi = RegExp(r'font-style:\s*(\w+);\s*font-weight:\s*(\d+);.*?src:\s*url\(([^)]+)\)', dotAll: true).allMatches(css);
    final dir = RaccoltaCaratteri.istanza.cartellaScaricati;
    final out = <String>[];
    for (final m in blocchi) {
      final stile = m.group(1)!, peso = m.group(2)!, url = m.group(3)!;
      final nome = '${f.nome.replaceAll(RegExp(r'[^A-Za-z0-9]'), '')}-$peso${stile == 'italic' ? 'Italic' : ''}.ttf';
      final dest = File(p.join(dir.path, nome));
      await dest.writeAsBytes(await _scarica(url), flush: true);
      await RaccoltaCaratteri.istanza.aggiungi(dest.path);
      out.add(dest.path);
    }
    if (out.isEmpty) throw const FormatException('nessun file del carattere ricevuto');
    return out;
  }

  /// Su Mac e Windows: installa i file anche nel sistema, per averli in tutti i programmi.
  Future<void> installaNelSistema(List<String> file) async {
    if (Platform.isMacOS) {
      final d = Directory(p.join(Platform.environment['HOME']!, 'Library', 'Fonts'));
      await d.create(recursive: true);
      for (final f in file) {
        await File(f).copy(p.join(d.path, p.basename(f)));
      }
    } else if (Platform.isWindows) {
      final d = Directory(p.join(Platform.environment['LOCALAPPDATA']!, 'Microsoft', 'Windows', 'Fonts'));
      await d.create(recursive: true);
      for (final f in file) {
        final dest = p.join(d.path, p.basename(f));
        await File(f).copy(dest);
        // registrazione per l'utente (senza permessi di amministratore)
        await Process.run('reg', ['add', r'HKCU\Software\Microsoft\Windows NT\CurrentVersion\Fonts', '/v', '${p.basenameWithoutExtension(f)} (TrueType)', '/t', 'REG_SZ', '/d', dest, '/f']);
      }
    } else {
      throw UnsupportedError('Su questo dispositivo i caratteri si possono usare solo in Codex');
    }
  }
}
