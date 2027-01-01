#if os(iOS)
import Flutter
import UIKit
#else
import FlutterMacOS
import AppKit
#endif
import PDFKit
import Vision
import WebKit
#if os(iOS)
import VisionKit
#endif

/// Disegna le pagine dei PDF con PDFKit (contenuto e annotazioni).
/// Il motore di Codex legge e modifica i file; qui si fa solo il disegno, in un'area
/// qualsiasi della pagina (per le tessere ad alto ingrandimento) e fuori dal thread principale.
public class PdfNativoPlugin: NSObject, FlutterPlugin {
  private var documenti: [Int: PDFDocument] = [:]
  private var prossimo = 1
  private let blocco = NSLock()
  private let coda = DispatchQueue(label: "codex.pdf_nativo", qos: .userInitiated)
  private var pagineWeb: [CaricatorePagina] = []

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
    case "stampa":
      guard let dati = a["dati"] as? FlutterStandardTypedData else { result(false); return }
      stampa(dati.data, nome: a["nome"] as? String ?? "Documento", result: result)
    case "appunti":
      result(immagineAppunti())
    case "paginaWeb":
      guard let testo = a["url"] as? String, let url = URL(string: testo), url.scheme == "http" || url.scheme == "https" else {
        result(FlutterError(code: "web", message: "Indirizzo non valido", details: nil)); return
      }
      let larghezza = CGFloat((a["larghezza"] as? Int) ?? 820)
      var caricatore: CaricatorePagina?
      caricatore = CaricatorePagina(url: url, larghezza: larghezza) { [weak self] r in
        result(r)
        if let c = caricatore { self?.pagineWeb.removeAll { $0 === c } }
        caricatore = nil
      }
      pagineWeb.append(caricatore!)
    case "ocr":
      guard let dati = a["immagine"] as? FlutterStandardTypedData else {
        result(FlutterError(code: "argomenti", message: "immagine mancante", details: nil)); return
      }
      let lingue = a["lingue"] as? [String] ?? ["it-IT", "en-US"]
      coda.async {
        let r = self.riconosci(dati.data, lingue)
        DispatchQueue.main.async { result(r) }
      }
    case "scansione":
      #if os(iOS)
      scansione(result: result)
      #else
      result(FlutterMethodNotImplemented)
      #endif
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: riconoscimento del testo (Vision, sul dispositivo)

  private func riconosci(_ dati: Data, _ lingue: [String]) -> Any {
    guard #available(iOS 13.0, macOS 10.15, *) else {
      return FlutterError(code: "ocr", message: "Il riconoscimento del testo richiede iOS 13 o macOS 10.15", details: nil)
    }
    #if os(iOS)
    guard let immagine = UIImage(data: dati)?.cgImage else {
      return FlutterError(code: "ocr", message: "immagine non leggibile", details: nil)
    }
    #else
    guard let rep = NSBitmapImageRep(data: dati), let immagine = rep.cgImage else {
      return FlutterError(code: "ocr", message: "immagine non leggibile", details: nil)
    }
    #endif
    let richiesta = VNRecognizeTextRequest()
    richiesta.recognitionLevel = .accurate
    richiesta.usesLanguageCorrection = true
    var supportate: [String] = []
    if #available(iOS 15.0, macOS 12.0, *) {
      supportate = (try? richiesta.supportedRecognitionLanguages()) ?? []
    } else if #available(iOS 14.0, macOS 11.0, *) {
      richiesta.revision = VNRecognizeTextRequestRevision2
      supportate = (try? VNRecognizeTextRequest.supportedRecognitionLanguages(for: .accurate, revision: VNRecognizeTextRequestRevision2)) ?? []
    }
    let scelte = lingue.filter { supportate.contains($0) }
    if !scelte.isEmpty { richiesta.recognitionLanguages = scelte }
    let gestore = VNImageRequestHandler(cgImage: immagine, options: [:])
    do {
      try gestore.perform([richiesta])
    } catch {
      return FlutterError(code: "ocr", message: error.localizedDescription, details: nil)
    }
    var parole: [[Any]] = []
    for osservazione in (richiesta.results as? [VNRecognizedTextObservation]) ?? [] {
      guard let candidato = osservazione.topCandidates(1).first else { continue }
      let s = candidato.string
      var i = s.startIndex
      while i < s.endIndex {
        while i < s.endIndex && s[i].isWhitespace { i = s.index(after: i) }
        if i >= s.endIndex { break }
        var j = i
        while j < s.endIndex && !s[j].isWhitespace { j = s.index(after: j) }
        if let box = try? candidato.boundingBox(for: i..<j) {
          let b = box.boundingBox  // normalizzato, origine in basso a sinistra
          parole.append([String(s[i..<j]), Double(b.minX), Double(1 - b.maxY), Double(b.maxX), Double(1 - b.minY)])
        }
        i = j
      }
    }
    return parole
  }

  // MARK: stampa

  private func stampa(_ dati: Data, nome: String, result: @escaping FlutterResult) {
    #if os(iOS)
    let c = UIPrintInteractionController.shared
    let info = UIPrintInfo(dictionary: nil)
    info.jobName = nome
    info.outputType = .general
    c.printInfo = info
    c.printingItem = dati
    let vista = PdfNativoPlugin.finestra()?.rootViewController?.view
    if UIDevice.current.userInterfaceIdiom == .pad, let v = vista {
      c.present(from: CGRect(x: v.bounds.midX, y: 60, width: 1, height: 1), in: v, animated: true) { _, fatto, _ in result(fatto) }
    } else {
      c.present(animated: true) { _, fatto, _ in result(fatto) }
    }
    #else
    guard let doc = PDFDocument(data: dati) else { result(false); return }
    let info = NSPrintInfo.shared.copy() as! NSPrintInfo
    info.jobDisposition = .spool
    guard let op = doc.printOperation(for: info, scalingMode: .pageScaleDownToFit, autoRotate: true) else { result(false); return }
    op.jobTitle = nome
    op.showsPrintPanel = true
    op.showsProgressPanel = true
    if let w = NSApplication.shared.mainWindow ?? NSApplication.shared.windows.first {
      op.runModal(for: w, delegate: nil, didRun: nil, contextInfo: nil)
      result(true)
    } else {
      result(op.run())
    }
    #endif
  }

  // MARK: appunti

  private func immagineAppunti() -> Any? {
    #if os(iOS)
    if let img = UIPasteboard.general.image, let png = img.pngData() {
      return ["png": FlutterStandardTypedData(bytes: png)]
    }
    #else
    let pb = NSPasteboard.general
    if let png = pb.data(forType: .png) {
      return ["png": FlutterStandardTypedData(bytes: png)]
    }
    if let tiff = pb.data(forType: .tiff), let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
      return ["png": FlutterStandardTypedData(bytes: png)]
    }
    if let pdf = pb.data(forType: .pdf) {
      return ["pdf": FlutterStandardTypedData(bytes: pdf)]
    }
    #endif
    return nil
  }

  // MARK: scansione (iPhone e iPad)

  #if os(iOS)
  static func finestra() -> UIWindow? {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    return scene.flatMap { $0.windows }.first { $0.isKeyWindow } ?? scene.first?.windows.first
  }

  private var risultatoScansione: FlutterResult?

  private func scansione(result: @escaping FlutterResult) {
    guard VNDocumentCameraViewController.isSupported else {
      result(FlutterError(code: "scansione", message: "La scansione non è disponibile su questo dispositivo", details: nil)); return
    }
    guard let radice = PdfNativoPlugin.finestra()?.rootViewController else {
      result(FlutterError(code: "scansione", message: "finestra non trovata", details: nil)); return
    }
    var sopra = radice
    while let p = sopra.presentedViewController { sopra = p }
    risultatoScansione = result
    let vc = VNDocumentCameraViewController()
    vc.delegate = self
    sopra.present(vc, animated: true)
  }
  #endif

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

#if os(iOS)
extension PdfNativoPlugin: VNDocumentCameraViewControllerDelegate {
  public func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
    var pagine: [FlutterStandardTypedData] = []
    for i in 0..<scan.pageCount {
      if let j = scan.imageOfPage(at: i).jpegData(compressionQuality: 0.85) {
        pagine.append(FlutterStandardTypedData(bytes: j))
      }
    }
    controller.dismiss(animated: true)
    risultatoScansione?(pagine)
    risultatoScansione = nil
  }

  public func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
    controller.dismiss(animated: true)
    risultatoScansione?([FlutterStandardTypedData]())
    risultatoScansione = nil
  }

  public func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
    controller.dismiss(animated: true)
    risultatoScansione?(FlutterError(code: "scansione", message: error.localizedDescription, details: nil))
    risultatoScansione = nil
  }
}
#endif


/// Carica una pagina web con WebKit (il motore di Safari) fuori dallo schermo e la salva in PDF,
/// tutta intera in una pagina continua.
final class CaricatorePagina: NSObject, WKNavigationDelegate {
  let web: WKWebView
  private let fine: (Any?) -> Void
  private var finito = false
  private var caricata = false

  init(url: URL, larghezza: CGFloat, fine: @escaping (Any?) -> Void) {
    let conf = WKWebViewConfiguration()
    web = WKWebView(frame: CGRect(x: -20000, y: 0, width: larghezza, height: 1400), configuration: conf)
    self.fine = fine
    super.init()
    web.navigationDelegate = self
    #if os(iOS)
    web.alpha = 0.01
    web.isUserInteractionEnabled = false
    PdfNativoPlugin.finestra()?.addSubview(web)
    #endif
    web.load(URLRequest(url: url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 40))
    DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
      self?.chiudi(FlutterError(code: "web", message: "La pagina non ha risposto in tempo", details: nil))
    }
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    if caricata { return }
    caricata = true
    // si scorre fino in fondo perché si carichino anche le immagini "pigre", poi si torna su
    web.evaluateJavaScript("window.scrollTo(0, document.body.scrollHeight); 1") { _, _ in }
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
      guard let self = self else { return }
      self.web.evaluateJavaScript("window.scrollTo(0, 0); document.title") { titolo, _ in
        let t = titolo as? String ?? ""
        if #available(iOS 14.0, macOS 11.0, *) {
          self.web.createPDF(configuration: WKPDFConfiguration()) { esito in
            switch esito {
            case .success(let dati):
              self.chiudi(["pdf": FlutterStandardTypedData(bytes: dati), "titolo": t])
            case .failure(let e):
              self.chiudi(FlutterError(code: "web", message: e.localizedDescription, details: nil))
            }
          }
        } else {
          self.chiudi(FlutterError(code: "web", message: "Serve iOS 14 o macOS 11", details: nil))
        }
      }
    }
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    chiudi(FlutterError(code: "web", message: error.localizedDescription, details: nil))
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    chiudi(FlutterError(code: "web", message: error.localizedDescription, details: nil))
  }

  private func chiudi(_ r: Any?) {
    if finito { return }
    finito = true
    web.stopLoading()
    #if os(iOS)
    web.removeFromSuperview()
    #endif
    fine(r)
  }
}
