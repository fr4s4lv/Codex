package it.codex.pdf_nativo;

import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.Matrix;
import android.graphics.pdf.PdfRenderer;
import android.os.Handler;
import android.os.Looper;
import android.os.ParcelFileDescriptor;

import androidx.annotation.NonNull;

import java.io.File;
import java.io.FileOutputStream;
import java.nio.ByteBuffer;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/** Disegno delle pagine con PdfRenderer (i PDF cifrati arrivano già decifrati dal motore di Codex). */
public class PdfNativoPlugin implements FlutterPlugin, MethodChannel.MethodCallHandler {
  private MethodChannel canale;
  private File cartella;
  private final Map<Integer, PdfRenderer> documenti = new HashMap<>();
  private final Map<Integer, File> file = new HashMap<>();
  private int prossimo = 1;
  private final ExecutorService lavoro = Executors.newSingleThreadExecutor();
  private final Handler principale = new Handler(Looper.getMainLooper());

  @Override
  public void onAttachedToEngine(@NonNull FlutterPluginBinding b) {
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
      default:
        result.notImplemented();
    }
  }
}
