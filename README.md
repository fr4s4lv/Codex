# Codex

Lettore, editor e creatore di PDF per iPhone, iPad, Mac, Windows e Android, ad uso personale.

- **Motore PDF proprio** (`lib/motore/`), scritto in Dart senza librerie esterne: lettura della struttura
  (anche dei file danneggiati), stream di oggetti, filtri, cifratura RC4/AES 128/AES 256, testo con le
  posizioni, font e codifiche, modifica e salvataggio (incrementale o completo e compatto).
- **Disegno delle pagine** con il visualizzatore del sistema (`plugins/pdf_nativo/`): PDFKit su Apple,
  Windows.Data.Pdf su Windows, PdfRenderer su Android.
- **Interfaccia** Flutter: biblioteca dei documenti, lettura a tessere nitide a ogni ingrandimento,
  miniature, segnalibri, ricerca, selezione e copia del testo, modalità notte.

Le versioni da installare le prepara GitHub Actions (scheda *Actions* → ultima esecuzione → *Artifacts*):
`Codex-Windows` (installatore e versione portatile), `Codex-Apple` (app per Mac e IPA per iPhone/iPad),
`Codex-Android` (APK).
