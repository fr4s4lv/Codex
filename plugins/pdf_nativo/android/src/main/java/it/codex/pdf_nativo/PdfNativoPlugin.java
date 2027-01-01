package it.codex.pdf_nativo;

import android.app.Activity;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Rect;
import android.graphics.Color;
import android.graphics.Matrix;
import android.graphics.pdf.PdfRenderer;
import android.print.StampaInPdf;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.os.Bundle;
import android.os.CancellationSignal;
import android.os.Handler;
import android.os.Looper;
import android.os.ParcelFileDescriptor;
import android.print.PageRange;
import android.print.PrintAttributes;
import android.print.PrintDocumentAdapter;
import android.print.PrintDocumentInfo;
import android.print.PrintManager;

import androidx.annotation.NonNull;

import java.io.File;
import java.io.ByteArrayOutputStream;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import com.google.mlkit.vision.common.InputImage;
import com.google.mlkit.vision.text.Text;
import com.google.mlkit.vision.text.TextRecognition;
import com.google.mlkit.vision.text.TextRecognizer;
import com.google.mlkit.vision.text.latin.TextRecognizerOptions;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/** Disegno delle pagine con PdfRenderer (i PDF cifrati arrivano già decifrati dal motore di Codex). */
public class PdfNativoPlugin implements FlutterPlugin, MethodChannel.MethodCallHandler, ActivityAware {
  private Activity attivita;
  private Context contesto;

  @Override public void onAttachedToActivity(@NonNull ActivityPluginBinding b) { attivita = b.getActivity(); }
  @Override public void onDetachedFromActivityForConfigChanges() { attivita = null; }
  @Override public void onReattachedToActivityForConfigChanges(@NonNull ActivityPluginBinding b) { attivita = b.getActivity(); }
  @Override public void onDetachedFromActivity() { attivita = null; }

  private MethodChannel canale;
  private File cartella;
  private final Map<Integer, PdfRenderer> documenti = new HashMap<>();
  private final Map<Integer, File> file = new HashMap<>();
  private int prossimo = 1;
  private final ExecutorService lavoro = Executors.newSingleThreadExecutor();
  private final Handler principale = new Handler(Looper.getMainLooper());

  @Override
  public void onAttachedToEngine(@NonNull FlutterPluginBinding b) {
    contesto = b.getApplicationContext();
    cartella = new File(b.getApplicationContext().getCacheDir(), "pdf_nativo");
    cartella.mkdirs();
    canale = new MethodChannel(b.getBinaryMessenger(), "codex/pdf_nativo");
    canale.setMethodCallHandler(this);
  }

  @Override
  public void onDetachedFromEngine(@NonNull FlutterPluginBinding b) {
    canale.setMethodCallHandler(null);
    lavoro.execute(() -> {
      for (PdfRenderer r : documenti.values()) r.close();
      documenti.clear();
    });
  }

  @Override
  public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
    switch (call.method) {
      case "paginaWeb": {
        final String indirizzo = call.argument("url");
        if (indirizzo == null || !(indirizzo.startsWith("http://") || indirizzo.startsWith("https://"))) {
          result.error("web", "Indirizzo non valido", null);
          return;
        }
        final Context ctx = attivita != null ? attivita : contesto;
        final WebView web = new WebView(ctx);
        web.getSettings().setJavaScriptEnabled(true);
        web.getSettings().setDomStorageEnabled(true);
        web.getSettings().setLoadWithOverviewMode(true);
        web.getSettings().setUseWideViewPort(true);
        final boolean[] finito = {false, false};
        final Runnable scadenza = () -> {
          if (finito[0]) return;
          finito[0] = true;
          web.destroy();
          result.error("web", "La pagina non ha risposto in tempo", null);
        };
        principale.postDelayed(scadenza, 60000);
        web.setWebViewClient(new WebViewClient() {
          @Override public void onPageFinished(WebView v, String u) {
            if (finito[1]) return;
            finito[1] = true;
            principale.postDelayed(() -> {
              if (finito[0]) return;
              PrintAttributes attributi = new PrintAttributes.Builder()
                  .setMediaSize(PrintAttributes.MediaSize.ISO_A4)
                  .setResolution(new PrintAttributes.Resolution("pdf", "pdf", 600, 600))
                  .setMinMargins(PrintAttributes.Margins.NO_MARGINS)
                  .build();
              final File f = new File(cartella, "web-" + System.currentTimeMillis() + ".pdf");
              final String titolo = v.getTitle() == null ? "" : v.getTitle();
              StampaInPdf.scrivi(v.createPrintDocumentAdapter("Codex"), attributi, f, new StampaInPdf.Esito() {
                @Override public void fatto(File file) {
                  principale.post(() -> {
                    if (finito[0]) return;
                    finito[0] = true;
                    principale.removeCallbacks(scadenza);
                    try {
                      byte[] dati = leggi(file);
                      file.delete();
                      Map<String, Object> r = new HashMap<>();
                      r.put("pdf", dati);
                      r.put("titolo", titolo);
                      result.success(r);
                    } catch (Exception e) {
                      result.error("web", e.getMessage(), null);
                    }
                    web.destroy();
                  });
                }
                @Override public void errore(String m) {
                  principale.post(() -> {
                    if (finito[0]) return;
                    finito[0] = true;
                    principale.removeCallbacks(scadenza);
                    web.destroy();
                    result.error("web", m, null);
                  });
                }
              });
            }, 2000);
          }
        });
        web.layout(0, 0, 1080, 1920);
        web.loadUrl(indirizzo);
        return;
      }
      case "ocr": {
        byte[] immagine = call.argument("immagine");
        if (immagine == null) { result.error("argomenti", "immagine mancante", null); return; }
        final Bitmap bmp = BitmapFactory.decodeByteArray(immagine, 0, immagine.length);
        if (bmp == null) { result.error("ocr", "immagine non leggibile", null); return; }
        final double w = bmp.getWidth(), h = bmp.getHeight();
        final TextRecognizer riconosci = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS);
        riconosci.process(InputImage.fromBitmap(bmp, 0))
            .addOnSuccessListener(testo -> {
              List<Object> parole = new ArrayList<>();
              for (Text.TextBlock b : testo.getTextBlocks()) {
                for (Text.Line l : b.getLines()) {
                  for (Text.Element e : l.getElements()) {
                    Rect q = e.getBoundingBox();
                    if (q == null) continue;
                    parole.add(Arrays.asList(e.getText(), q.left / w, q.top / h, q.right / w, q.bottom / h));
                  }
                }
              }
              riconosci.close();
              result.success(parole);
            })
            .addOnFailureListener(ex -> {
              riconosci.close();
              result.error("ocr", ex.getMessage(), null);
            });
        return;
      }
      case "apri": {
        final byte[] dati = call.argument("dati");
        lavoro.execute(() -> {
          try {
            final int id = prossimo++;
            File f = new File(cartella, "doc" + id + ".pdf");
            try (FileOutputStream o = new FileOutputStream(f)) { o.write(dati); }
            PdfRenderer r = new PdfRenderer(ParcelFileDescriptor.open(f, ParcelFileDescriptor.MODE_READ_ONLY));
            documenti.put(id, r);
            file.put(id, f);
            final Map<String, Object> m = new HashMap<>();
            m.put("id", id);
            m.put("pagine", r.getPageCount());
            principale.post(() -> result.success(m));
          } catch (Exception e) {
            principale.post(() -> result.error("apertura", String.valueOf(e.getMessage()), null));
          }
        });
        break;
      }
      case "chiudi": {
        final Integer id = call.argument("id");
        lavoro.execute(() -> {
          PdfRenderer r = documenti.remove(id);
          if (r != null) r.close();
          File f = file.remove(id);
          if (f != null) f.delete();
        });
        result.success(null);
        break;
      }
      case "disegna": {
        final Integer id = call.argument("id");
        final Integer indice = call.argument("pagina");
        final Integer lp = call.argument("larghezza");
        final Integer ap = call.argument("altezza");
        final List<Double> area = call.argument("area");
        lavoro.execute(() -> {
          PdfRenderer r = documenti.get(id);
          if (r == null || lp == null || ap == null || indice == null || lp <= 0 || ap <= 0) {
            principale.post(() -> result.error("documento", "documento chiuso", null));
            return;
          }
          try (PdfRenderer.Page p = r.openPage(indice)) {
            double ax = area != null ? area.get(0) : 0, ay = area != null ? area.get(1) : 0;
            double aw = area != null ? area.get(2) : 1;
            double w = p.getWidth(), h = p.getHeight();
            double s = lp / Math.max(aw * w, 0.0001);
            Bitmap bmp = Bitmap.createBitmap(lp, ap, Bitmap.Config.ARGB_8888);
            bmp.eraseColor(Color.WHITE);
            Matrix m = new Matrix();
            m.setScale((float) s, (float) s);
            m.postTranslate((float) (-ax * w * s), (float) (-ay * h * s));
            p.render(bmp, null, m, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY);
            ByteBuffer buf = ByteBuffer.allocate(bmp.getByteCount());
            bmp.copyPixelsToBuffer(buf);
            bmp.recycle();
            final Map<String, Object> out = new HashMap<>();
            out.put("rgba", buf.array());
            out.put("larghezza", lp);
            out.put("altezza", ap);
            principale.post(() -> result.success(out));
          } catch (Exception e) {
            principale.post(() -> result.error("disegno", String.valueOf(e.getMessage()), null));
          }
        });
        break;
      }
      case "stampa": {
        final byte[] dati = call.argument("dati");
        final String nome = call.argument("nome");
        if (attivita == null || dati == null) { result.success(false); break; }
        try {
          final File f = new File(cartella, "stampa.pdf");
          try (FileOutputStream o = new FileOutputStream(f)) { o.write(dati); }
          PrintManager pm = (PrintManager) attivita.getSystemService(Context.PRINT_SERVICE);
          pm.print(nome == null ? "Documento" : nome, new PrintDocumentAdapter() {
            @Override
            public void onLayout(PrintAttributes vecchi, PrintAttributes nuovi, CancellationSignal annulla, LayoutResultCallback cb, Bundle extra) {
              if (annulla.isCanceled()) { cb.onLayoutCancelled(); return; }
              cb.onLayoutFinished(new PrintDocumentInfo.Builder(nome == null ? "documento.pdf" : nome + ".pdf")
                  .setContentType(PrintDocumentInfo.CONTENT_TYPE_DOCUMENT).build(), true);
            }
            @Override
            public void onWrite(PageRange[] pagine, ParcelFileDescriptor dest, CancellationSignal annulla, WriteResultCallback cb) {
              try (InputStream in = new FileInputStream(f); OutputStream out = new FileOutputStream(dest.getFileDescriptor())) {
                byte[] buf = new byte[65536];
                int n;
                while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
                cb.onWriteFinished(new PageRange[]{PageRange.ALL_PAGES});
              } catch (Exception e) {
                cb.onWriteFailed(e.getMessage());
              }
            }
          }, null);
          result.success(true);
        } catch (Exception e) {
          result.error("stampa", String.valueOf(e.getMessage()), null);
        }
        break;
      }
      case "appunti": {
        try {
          ClipboardManager cm = (ClipboardManager) contesto.getSystemService(Context.CLIPBOARD_SERVICE);
          ClipData clip = cm.getPrimaryClip();
          if (clip != null && clip.getItemCount() > 0 && clip.getItemAt(0).getUri() != null) {
            try (InputStream in = contesto.getContentResolver().openInputStream(clip.getItemAt(0).getUri())) {
              ByteArrayOutputStream out = new ByteArrayOutputStream();
              byte[] buf = new byte[65536];
              int n;
              while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
              final Map<String, Object> m = new HashMap<>();
              m.put("immagine", out.toByteArray());
              result.success(m);
              break;
            }
          }
        } catch (Exception ignored) {}
        result.success(null);
        break;
      }
      default:
        result.notImplemented();
    }
  }

  private static byte[] leggi(File f) throws java.io.IOException {
    try (InputStream in = new FileInputStream(f); ByteArrayOutputStream out = new ByteArrayOutputStream()) {
      byte[] b = new byte[65536];
      int n;
      while ((n = in.read(b)) > 0) out.write(b, 0, n);
      return out.toByteArray();
    }
  }
}
