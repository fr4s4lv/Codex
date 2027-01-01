package android.print;

import android.os.CancellationSignal;
import android.os.ParcelFileDescriptor;

import java.io.File;

/**
 * Scrive in un file PDF ciò che un PrintDocumentAdapter (per esempio quello di una WebView) manderebbe
 * alla stampante. Sta nel pacchetto android.print perché i costruttori delle richiamate non sono pubblici.
 */
public class StampaInPdf {
  public interface Esito {
    void fatto(File f);
    void errore(String messaggio);
  }

  public static void scrivi(final PrintDocumentAdapter adattatore, PrintAttributes attributi, final File file, final Esito esito) {
    adattatore.onStart();
    adattatore.onLayout(null, attributi, null, new PrintDocumentAdapter.LayoutResultCallback() {
      @Override
      public void onLayoutFinished(PrintDocumentInfo info, boolean cambiato) {
        try {
          final ParcelFileDescriptor pfd = ParcelFileDescriptor.open(file,
              ParcelFileDescriptor.MODE_READ_WRITE | ParcelFileDescriptor.MODE_CREATE | ParcelFileDescriptor.MODE_TRUNCATE);
          adattatore.onWrite(new PageRange[] {PageRange.ALL_PAGES}, pfd, new CancellationSignal(), new PrintDocumentAdapter.WriteResultCallback() {
            @Override
            public void onWriteFinished(PageRange[] pagine) {
              try { pfd.close(); } catch (Exception ignorata) { }
              adattatore.onFinish();
              esito.fatto(file);
            }

            @Override
            public void onWriteFailed(CharSequence errore) {
              try { pfd.close(); } catch (Exception ignorata) { }
              adattatore.onFinish();
              esito.errore(errore == null ? "scrittura non riuscita" : errore.toString());
            }
          });
        } catch (Exception e) {
          esito.errore(e.getMessage());
        }
      }

      @Override
      public void onLayoutFailed(CharSequence errore) {
        esito.errore(errore == null ? "impaginazione non riuscita" : errore.toString());
      }
    }, null);
  }
}
