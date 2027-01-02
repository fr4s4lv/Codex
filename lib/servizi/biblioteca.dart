import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Impostazioni dell'app (tema, preferenze di lettura).
class Impostazioni {
  Impostazioni._();
  static final Impostazioni istanza = Impostazioni._();

  final tema = ValueNotifier<ThemeMode>(ThemeMode.system);
  final modalitaNotte = ValueNotifier<bool>(false);
  final disposizione = ValueNotifier<String>('continua'); // continua, singola, doppia, doppiaCopertina
  final mostraAnnotazioni = ValueNotifier<bool>(true);

  /// Nome dell'autore dei commenti (come in Acrobat, Preferenze → Commenti).
  final autore = ValueNotifier<String>('');

  /// Firme e iniziali salvate: tratti in coordinate 0..1 (y verso il basso) con le proporzioni del riquadro.
  final firme = ValueNotifier<List<Map<String, dynamic>>>(const []);

  /// Colori e spessori scelti per ogni strumento di commento.
  final stiliStrumenti = ValueNotifier<Map<String, dynamic>>(const {});

  /// Sull'iPad con Apple Pencil (o con una penna): si disegna solo con la penna, il dito scorre e ingrandisce.
  final soloPenna = ValueNotifier<bool>(false);

  /// Identificativi delle firme eliminate (perché la sincronizzazione non le riporti indietro).
  final firmeEliminate = ValueNotifier<List<String>>(const []);

  /// true dopo che Codex ha visto una penna la prima volta (per attivare [soloPenna] da solo una volta sola).
  final pennaVista = ValueNotifier<bool>(false);

  /// Cartella condivisa (iCloud Drive, OneDrive, Dropbox…) in cui tenere allineate firme, ID digitali e azioni.
  final cartellaSincronizzazione = ValueNotifier<String>('');
  late File _file;

  Future<void> carica() async {
    final dir = await getApplicationSupportDirectory();
    _file = File(p.join(dir.path, 'impostazioni.json'));
    try {
      final j = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      tema.value = ThemeMode.values.firstWhere((m) => m.name == j['tema'], orElse: () => ThemeMode.system);
      modalitaNotte.value = j['notte'] == true;
      disposizione.value = (j['disposizione'] as String?) ?? 'continua';
      mostraAnnotazioni.value = j['annotazioni'] != false;
      autore.value = (j['autore'] as String?) ?? '';
      firme.value = [for (final f in (j['firme'] as List? ?? const [])) Map<String, dynamic>.from(f as Map)];
      stiliStrumenti.value = Map<String, dynamic>.from((j['stili'] as Map?) ?? const {});
      soloPenna.value = j['soloPenna'] == true;
      firmeEliminate.value = [for (final x in (j['firmeEliminate'] as List? ?? const [])) '$x'];
      pennaVista.value = j['pennaVista'] == true;
      cartellaSincronizzazione.value = (j['sincronizzazione'] as String?) ?? '';
    } catch (_) {}
    if (autore.value.isEmpty) {
      autore.value = Platform.environment['USERNAME'] ?? Platform.environment['USER'] ?? '';
    }
    for (final n in <Listenable>[tema, modalitaNotte, disposizione, mostraAnnotazioni, autore, firme, stiliStrumenti, soloPenna, pennaVista, cartellaSincronizzazione, firmeEliminate]) {
      n.addListener(salva);
    }
  }

  Future<void> salva() async {
    try {
      await _file.writeAsString(jsonEncode({
        'tema': tema.value.name,
        'notte': modalitaNotte.value,
        'disposizione': disposizione.value,
        'annotazioni': mostraAnnotazioni.value,
        'autore': autore.value,
        'firme': firme.value,
        'stili': stiliStrumenti.value,
        'soloPenna': soloPenna.value,
        'firmeEliminate': firmeEliminate.value,
        'pennaVista': pennaVista.value,
        'sincronizzazione': cartellaSincronizzazione.value,
      }));
    } catch (_) {}
  }
}

/// Documento conosciuto dall'app (aperto di recente o nella cartella di Codex).
class VoceBiblioteca {
  final String percorso;
  String titolo;
  DateTime aperto;
  int pagina;
  double zoom;
  int pagine;
  bool preferito;

  /// Modo di lettura scelto per questo documento (vuoto = quello generale).
  String disposizione;
  VoceBiblioteca({
    this.disposizione = '',
    required this.percorso,
    required this.titolo,
    required this.aperto,
    this.pagina = 0,
    this.zoom = 0,
    this.pagine = 0,
    this.preferito = false,
  });

  String get nomeFile => p.basename(percorso);
  bool get esiste => File(percorso).existsSync();

  Map<String, dynamic> toJson() => {
        'percorso': percorso,
        'titolo': titolo,
        'aperto': aperto.toIso8601String(),
        'pagina': pagina,
        'zoom': zoom,
        'pagine': pagine,
        'preferito': preferito,
        if (disposizione.isNotEmpty) 'disposizione': disposizione,
      };

  static VoceBiblioteca daJson(Map<String, dynamic> j) => VoceBiblioteca(
        percorso: j['percorso'] as String,
        titolo: (j['titolo'] as String?) ?? p.basenameWithoutExtension(j['percorso'] as String),
        aperto: DateTime.tryParse(j['aperto'] as String? ?? '') ?? DateTime.now(),
        pagina: (j['pagina'] as num?)?.toInt() ?? 0,
        zoom: (j['zoom'] as num?)?.toDouble() ?? 0,
        pagine: (j['pagine'] as num?)?.toInt() ?? 0,
        preferito: j['preferito'] == true,
        disposizione: (j['disposizione'] as String?) ?? '',
      );
}

/// Elenco dei documenti recenti e cartella dei documenti di Codex.
class Biblioteca extends ChangeNotifier {
  Biblioteca._();
  static final Biblioteca istanza = Biblioteca._();

  final List<VoceBiblioteca> voci = [];
  late File _file;
  late Directory cartellaDocumenti;
  late Directory cartellaMiniature;

  /// Su iPhone, iPad e Android i file aperti si copiano nella cartella di Codex
  /// (visibile nell'app File come «Codex»); su Mac e Windows si lavora sul file originale.
  bool get copiaIFile => Platform.isIOS || Platform.isAndroid;

  Future<void> carica() async {
    final supporto = await getApplicationSupportDirectory();
    _file = File(p.join(supporto.path, 'biblioteca.json'));
    cartellaMiniature = Directory(p.join(supporto.path, 'miniature'));
    await cartellaMiniature.create(recursive: true);
    if (Platform.isIOS || Platform.isAndroid) {
      cartellaDocumenti = await getApplicationDocumentsDirectory();
    } else {
      final doc = await getApplicationDocumentsDirectory();
      cartellaDocumenti = Directory(p.join(doc.path, 'Codex'));
    }
    await cartellaDocumenti.create(recursive: true);
    try {
      final l = jsonDecode(await _file.readAsString()) as List;
      voci.addAll(l.map((e) => VoceBiblioteca.daJson(e as Map<String, dynamic>)));
    } catch (_) {}
    await aggiornaCartella();
  }

  /// I PDF nella cartella di Codex compaiono anche se non sono mai stati aperti.
  Future<void> aggiornaCartella() async {
    try {
      await for (final f in cartellaDocumenti.list()) {
        if (f is File && f.path.toLowerCase().endsWith('.pdf') && !voci.any((v) => v.percorso == f.path)) {
          final st = await f.stat();
          voci.add(VoceBiblioteca(percorso: f.path, titolo: p.basenameWithoutExtension(f.path), aperto: st.modified));
        }
      }
    } catch (_) {}
    voci.removeWhere((v) => !v.esiste);
    _ordina();
    notifyListeners();
  }

  void _ordina() => voci.sort((a, b) => b.aperto.compareTo(a.aperto));

  Timer? _rinvio;
  void salva() {
    _rinvio?.cancel();
    _rinvio = Timer(const Duration(milliseconds: 400), () async {
      try {
        await _file.writeAsString(jsonEncode(voci.map((v) => v.toJson()).toList()));
      } catch (_) {}
    });
  }

  VoceBiblioteca? voce(String percorso) {
    for (final v in voci) {
      if (v.percorso == percorso) return v;
    }
    return null;
  }

  /// Registra l'apertura e restituisce il percorso su cui lavorare (una copia nella cartella di Codex, se serve).
  Future<String> importa(String percorso) async {
    var dest = percorso;
    if (copiaIFile && !p.isWithin(cartellaDocumenti.path, percorso)) {
      dest = await percorsoLibero(p.basename(percorso));
      await File(percorso).copy(dest);
    }
    return dest;
  }

  /// Nome di file non ancora usato nella cartella di Codex.
  Future<String> percorsoLibero(String nome) async {
    final base = p.basenameWithoutExtension(nome);
    final est = p.extension(nome).isEmpty ? '.pdf' : p.extension(nome);
    var dest = p.join(cartellaDocumenti.path, '$base$est');
    var i = 2;
    while (await File(dest).exists()) {
      dest = p.join(cartellaDocumenti.path, '$base ($i)$est');
      i++;
    }
    return dest;
  }

  VoceBiblioteca registra(String percorso, {String? titolo, int pagine = 0}) {
    var v = voce(percorso);
    if (v == null) {
      v = VoceBiblioteca(percorso: percorso, titolo: titolo ?? p.basenameWithoutExtension(percorso), aperto: DateTime.now(), pagine: pagine);
      voci.add(v);
    } else {
      v.aperto = DateTime.now();
      if (titolo != null && titolo.isNotEmpty) v.titolo = titolo;
      if (pagine > 0) v.pagine = pagine;
    }
    _ordina();
    salva();
    notifyListeners();
    return v;
  }

  void aggiornaPosizione(String percorso, int pagina, double zoom, {String? disposizione}) {
    final v = voce(percorso);
    if (v == null) return;
    v.pagina = pagina;
    v.zoom = zoom;
    if (disposizione != null) v.disposizione = disposizione;
    salva();
    notifyListeners();
  }

  /// Dati di un documento arrivati dalla cartella condivisa (pagina di lettura, preferito…).
  void daSincronia(String percorso, Map<String, dynamic> j) {
    var v = voce(percorso);
    if (v == null) {
      if (!File(percorso).existsSync()) return;
      v = VoceBiblioteca(percorso: percorso, titolo: p.basenameWithoutExtension(percorso), aperto: DateTime.now());
      voci.add(v);
    }
    if ((j['titolo'] as String?)?.isNotEmpty == true) v.titolo = j['titolo'] as String;
    v.pagina = (j['pagina'] as num?)?.toInt() ?? v.pagina;
    v.pagine = (j['pagine'] as num?)?.toInt() ?? v.pagine;
    v.preferito = j['preferito'] == true;
    v.disposizione = (j['disposizione'] as String?) ?? v.disposizione;
    _ordina();
    salva();
    notifyListeners();
  }

  /// Su Mac e Windows: copia nella cartella di Codex un documento aperto da un'altra cartella,
  /// così si sincronizza con gli altri dispositivi. Restituisce il nuovo percorso.
  Future<String> tieniSincronizzato(VoceBiblioteca v) async {
    final dest = await percorsoLibero(p.basename(v.percorso));
    await File(v.percorso).copy(dest);
    final n = registra(dest, titolo: v.titolo, pagine: v.pagine);
    n.pagina = v.pagina;
    n.preferito = v.preferito;
    n.disposizione = v.disposizione;
    salva();
    notifyListeners();
    return dest;
  }

  bool nellaCartella(VoceBiblioteca v) => p.isWithin(cartellaDocumenti.path, v.percorso);

  void preferito(VoceBiblioteca v, bool si) {
    v.preferito = si;
    salva();
    notifyListeners();
  }

  /// Toglie il documento dall'elenco (e, se [elimina], cancella il file).
  Future<void> rimuovi(VoceBiblioteca v, {bool elimina = false}) async {
    voci.remove(v);
    if (elimina) {
      try {
        await File(v.percorso).delete();
      } catch (_) {}
    }
    try {
      await File(miniatura(v.percorso)).delete();
    } catch (_) {}
    salva();
    notifyListeners();
  }

  Future<String> rinomina(VoceBiblioteca v, String nuovoNome) async {
    final nome = nuovoNome.toLowerCase().endsWith('.pdf') ? nuovoNome : '$nuovoNome.pdf';
    final dest = p.join(p.dirname(v.percorso), nome);
    if (dest == v.percorso) return dest;
    await File(v.percorso).rename(dest);
    final i = voci.indexOf(v);
    voci[i] = VoceBiblioteca(
        percorso: dest, titolo: p.basenameWithoutExtension(nome), aperto: v.aperto, pagina: v.pagina, zoom: v.zoom, pagine: v.pagine, preferito: v.preferito);
    try {
      await File(miniatura(v.percorso)).rename(miniatura(dest));
    } catch (_) {}
    salva();
    notifyListeners();
    return dest;
  }

  String miniatura(String percorso) {
    final h = percorso.codeUnits.fold<int>(17, (a, c) => (a * 31 + c) & 0x7FFFFFFF);
    return p.join(cartellaMiniature.path, '$h.png');
  }

  final miniatureAggiornate = ValueNotifier<int>(0);
  void miniaturaCambiata() => miniatureAggiornate.value++;
}
