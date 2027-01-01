import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../motore/firma/pkcs12.dart';
import 'sincronizzazione.dart';

/// ID digitale conservato da Codex: certificato leggibile, chiave privata cifrata con la sua password.
class VoceId {
  final File file;
  final Map<String, dynamic> dati;
  final Certificato certificato;
  VoceId(this.file, this.dati) : certificato = Certificato(base64Decode(dati['certificato'] as String));

  String get nome => certificato.nomeSoggetto;
  String get descrizione {
    final em = certificato.email;
    final al = certificato.validoAl;
    final parti = [
      if (em != null) em,
      certificato.autofirmato ? 'creato con Codex' : 'emesso da ${certificato.nomeEmittente}',
      if (al != null) 'valido fino al ${al.day}/${al.month}/${al.year}',
    ];
    return parti.join(' · ');
  }

  /// Sblocca la chiave privata (lavoro pesante: fuori dal filo dell'interfaccia).
  Future<IdDigitale> sblocca(String password) => _sblocca(dati, password);
}

class IdDigitali {
  IdDigitali._();
  static final istanza = IdDigitali._();

  /// ID già sbloccati in questa sessione dell'app (per non richiedere la password a ogni firma).
  final Map<String, IdDigitale> sbloccati = {};

  Future<Directory> _cartella() async {
    final d = Directory(p.join((await getApplicationSupportDirectory()).path, 'id_digitali'));
    await d.create(recursive: true);
    return d;
  }

  Future<List<VoceId>> elenco() async {
    final d = await _cartella();
    final out = <VoceId>[];
    for (final f in d.listSync().whereType<File>().where((f) => f.path.endsWith('.json'))) {
      try {
        out.add(VoceId(f, jsonDecode(await f.readAsString()) as Map<String, dynamic>));
      } catch (_) {}
    }
    out.sort((a, b) => a.nome.toLowerCase().compareTo(b.nome.toLowerCase()));
    return out;
  }

  Future<VoceId> _salva(IdDigitale id, String password) async {
    final dati = await _esporta(id, password);
    final d = await _cartella();
    final f = File(p.join(d.path, '${id.certificato.impronta.substring(0, 16)}.json'));
    await f.writeAsString(jsonEncode(dati), flush: true);
    final v = VoceId(f, dati);
    sbloccati[f.path] = id;
    Sincronizzazione.istanza.cambiato();
    return v;
  }

  /// Crea un nuovo ID digitale autofirmato (RSA 2048, SHA-256).
  Future<VoceId> crea({required String nome, String? email, String? organizzazione, required String password, int anni = 5}) async {
    final id = await _crea(nome, email, organizzazione, anni);
    return _salva(id, password);
  }

  /// Importa un file .p12 / .pfx. La chiave si conserva cifrata con la stessa password.
  Future<VoceId> importa(Uint8List dati, String password) async {
    final id = await _leggi(dati, password);
    return _salva(id, password);
  }

  /// Esporta il certificato (solo la parte pubblica) per chi deve verificare le firme.
  Uint8List certificatoPubblico(VoceId v) => v.certificato.der;

  /// Aggiunge un ID già cifrato (dalla sincronizzazione), se non c'è già. true se è nuovo.
  Future<bool> aggiungiDati(Map<String, dynamic> dati) async {
    final c = Certificato(base64Decode(dati['certificato'] as String));
    final d = await _cartella();
    final f = File(p.join(d.path, '${c.impronta.substring(0, 16)}.json'));
    if (await f.exists()) return false;
    await f.writeAsString(jsonEncode(dati), flush: true);
    return true;
  }

  Future<void> elimina(VoceId v) async {
    sbloccati.remove(v.file.path);
    await v.file.delete();
  }
}

// Funzioni di primo livello: le chiusure passate agli isolate non devono portarsi dietro oggetti dell'app.
Future<IdDigitale> _sblocca(Map<String, dynamic> dati, String password) => Isolate.run(() => importaId(dati, password));
Future<Map<String, dynamic>> _esporta(IdDigitale id, String password) => Isolate.run(() => esportaId(id, password));
Future<IdDigitale> _crea(String nome, String? email, String? organizzazione, int anni) =>
    Isolate.run(() => creaIdDigitale(nome: nome, email: email, organizzazione: organizzazione, anni: anni));
Future<IdDigitale> _leggi(Uint8List dati, String password) => Isolate.run(() => leggiPkcs12(dati, password));
