#if os(iOS)
import Flutter
import UIKit
#else
import FlutterMacOS
import AppKit
#endif
import PDFKit

/// Disegna le pagine dei PDF con PDFKit (contenuto e annotazioni).
/// Il motore di Codex legge e modifica i file; qui si fa solo il disegno, in un'area
/// qualsiasi della pagina (per le tessere ad alto ingrandimento) e fuori dal thread principale.
public class PdfNativoPlugin: NSObject, FlutterPlugin {
  private var documenti: [Int: PDFDocument] = [:]
  private var prossimo = 1
  private let blocco = NSLock()
  private let coda = DispatchQueue(label: "codex.pdf_nativo", qos: .userInitiated)

  public static func register(with registrar: FlutterPluginRegistrar) {
    #if os(iOS)
    let messaggero = registrar.messenger()
    #else
    let messaggero = registrar.messenger
    #endif
    let canale = FlutterMethodChannel(name: "codex/pdf_nativo", binaryMessenger: messaggero)
    let istanza = PdfNativoPlugin()
    registrar.addMethodCallDelegate(istanza, channel: canale)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let a = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "apri":
      guard let dati = a["dati"] as? FlutterStandardTypedData else {
        result(FlutterError(code: "argomenti", message: "dati mancanti", details: nil)); return
      }
      let password = a["password"] as? String ?? ""
      coda.async {
        guard let doc = PDFDocument(data: dati.data) else {
          DispatchQueue.main.async { result(FlutterError(code: "apertura", message: "PDF non leggibile", details: nil)) }
          return
        }
        if doc.isLocked && !doc.unlock(withPassword: password) {
          DispatchQueue.main.async { result(FlutterError(code: "password", message: "password errata", details: nil)) }
          return
        }
        self.blocco.lock()
        let id = self.prossimo
        self.prossimo += 1
        self.documenti[id] = doc
        self.blocco.unlock()
        DispatchQueue.main.async { result(["id": id, "pagine": doc.pageCount]) }
      }
    case "chiudi":
      if let id = a["id"] as? Int {
        blocco.lock(); documenti.removeValue(forKey: id); blocco.unlock()
      }
      result(nil)
    case "disegna":
      guard let id = a["id"] as? Int, let indice = a["pagina"] as? Int,
            let lp = a["larghezza"] as? Int, let ap = a["altezza"] as? Int else {
        result(FlutterError(code: "argomenti", message: "argomenti mancanti", details: nil)); return
      }
      let area = (a["area"] as? [Double]) ?? [0, 0, 1, 1]
      let annotazioni = a["annotazioni"] as? Bool ?? true
      blocco.lock(); let doc = documenti[id]; blocco.unlock()
      guard let d = doc else { result(FlutterError(code: "documento", message: "documento chiuso", details: nil)); return }
      coda.async {
        let byte = self.disegna(d, indice, lp, ap, area, annotazioni)
        DispatchQueue.main.async {
          if let b = byte {
            result(["rgba": FlutterStandardTypedData(bytes: b), "larghezza": lp, "altezza": ap])
          } else {
            result(FlutterError(code: "disegno", message: "pagina non disegnabile", details: nil))
          }
        }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// area = [x, y, l, a] in frazioni della pagina visualizzata (origine in alto a sinistra).
  private func disegna(_ doc: PDFDocument, _ indice: Int, _ lp: Int, _ ap: Int, _ area: [Double], _ annotazioni: Bool) -> Data? {
    guard lp > 0, ap > 0, lp * ap <= 80_000_000, let pagina = doc.page(at: indice) else { return nil }
    let riquadro = pagina.bounds(for: .cropBox)
    let rot = ((pagina.rotation % 360) + 360) % 360
    let lv = Double(rot % 180 == 0 ? riquadro.width : riquadro.height)
    let av = Double(rot % 180 == 0 ? riquadro.height : riquadro.width)
    let ax = area[0] * lv, ay = area[1] * av, aw = max(area[2] * lv, 0.0001)
    let s = Double(lp) / aw
    let spazio = CGColorSpaceCreateDeviceRGB()
    var buffer = Data(count: lp * ap * 4)
    let ok: Bool = buffer.withUnsafeMutableBytes { (p: UnsafeMutableRawBufferPointer) -> Bool in
      guard let ctx = CGContext(data: p.baseAddress, width: lp, height: ap, bitsPerComponent: 8, bytesPerRow: lp * 4,
                                space: spazio, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
      ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
      ctx.fill(CGRect(x: 0, y: 0, width: lp, height: ap))
      ctx.interpolationQuality = .high
      ctx.setShouldAntialias(true)
      ctx.setShouldSmoothFonts(true)
      // spazio "pagina ruotata" (origine in basso a sinistra, y in su) → pixel
      let t = CGAffineTransform(a: CGFloat(s), b: 0, c: 0, d: CGFloat(s),
                                tx: CGFloat(-ax * s), ty: CGFloat(Double(ap) - (av - ay) * s))
      ctx.concatenate(t)
      #if os(iOS)
      UIGraphicsPushContext(ctx)
      #else
      let precedente = NSGraphicsContext.current
      NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
      #endif
      pagina.displaysAnnotations = annotazioni
      pagina.transform(ctx, for: .cropBox)
      pagina.draw(with: .cropBox, to: ctx)
      #if os(iOS)
      UIGraphicsPopContext()
      #else
      NSGraphicsContext.current = precedente
      #endif
      return true
    }
    return ok ? buffer : nil
  }
}
