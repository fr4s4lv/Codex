// Motore PDF di Codex: lettura, modifica e scrittura dei file PDF, senza librerie esterne.
library;

export 'motore/cifratura.dart' show GestoreSicurezza, Permessi;
export 'motore/contenuto.dart';
export 'motore/documento.dart';
export 'motore/filtri.dart' show inflate, deflate;
export 'motore/font/font.dart';
export 'motore/font/testo_standard.dart';
export 'motore/lessico.dart' show ErrorePdf;
export 'motore/oggetti.dart';
export 'motore/pagine.dart';
export 'motore/scrittore.dart' show serializza, formatoNumero;
export 'motore/struttura.dart';
export 'motore/testo.dart';
