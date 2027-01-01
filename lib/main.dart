import 'dart:async';
import 'dart:io';

import 'package:apri_file/apri_file.dart';
import 'package:flutter/material.dart';

import 'schermate/biblioteca_schermata.dart';
import 'servizi/biblioteca.dart';
import 'servizi/sincronizzazione.dart';
import 'widget/pagina_web.dart';
import 'servizi/istanza_unica.dart';
import 'tema.dart';

final chiaveNavigatore = GlobalKey<NavigatorState>();

Future<void> main(List<String> argomenti) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isWindows && await ApriFile.passaAllaPrima(argomenti)) exit(0);
  await Future.wait([Impostazioni.istanza.carica(), Biblioteca.istanza.carica(), IstanzaUnica.avvia()]);
  unawaited(Sincronizzazione.istanza.avvia());
  unawaited(installaServizioPdfMac());
  runApp(const Codex());
  WidgetsBinding.instance.addPostFrameCallback((_) => _fileDalSistema(argomenti));
}

/// File aperti con Codex: all'avvio (anche come argomenti su Windows) e mentre l'app è aperta.
Future<void> _fileDalSistema(List<String> argomenti) async {
  Future<void> apri(List<String> percorsi) async {
    final ctx = chiaveNavigatore.currentState?.overlay?.context;
    if (ctx == null || percorsi.isEmpty) return;
    await apriPercorsi(ctx, percorsi);
  }

  ApriFile.istanza.file.listen(apri);
  final iniziali = await ApriFile.istanza.avvia(argomenti: argomenti);
  await apri(iniziali);
}

class Codex extends StatelessWidget {
  const Codex({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: Impostazioni.istanza.tema,
      builder: (context, modo, _) => MaterialApp(
        title: 'Codex',
        debugShowCheckedModeBanner: false,
        theme: temaCodex(Brightness.light),
        darkTheme: temaCodex(Brightness.dark),
        themeMode: modo,
        navigatorKey: chiaveNavigatore,
        home: const BibliotecaSchermata(),
      ),
    );
  }
}
