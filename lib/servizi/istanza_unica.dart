import 'dart:convert';
import 'dart:io';

import 'package:apri_file/apri_file.dart';

/// Su Windows, un secondo avvio di Codex (doppio clic su un PDF con l'app già aperta)
/// passa i file alla finestra già aperta e si chiude.
class IstanzaUnica {
  static HttpServer? _server;

  static Future<void> avvia() async {
    if (!Platform.isWindows) return;
    try {
      _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 47318);
    } catch (_) {
      return;
    }
    _server!.listen((req) async {
      try {
        if (req.method == 'POST' && req.uri.path == '/apri' && req.headers.value('X-Codex') == '1') {
          final l = (jsonDecode(await utf8.decoder.bind(req).join()) as List).cast<String>();
          ApriFile.istanza.consegna(l);
          req.response.statusCode = 200;
        } else {
          req.response.statusCode = 404;
        }
      } catch (_) {
        req.response.statusCode = 400;
      }
      await req.response.close();
    });
  }
}
