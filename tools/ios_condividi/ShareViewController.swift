import UIKit
import UniformTypeIdentifiers

/// Estensione «Codex» nel menu Condividi di Safari e degli altri browser: prende l'indirizzo della pagina
/// e lo passa a Codex, che crea il PDF.
class ShareViewController: UIViewController {
  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.001)
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    cercaIndirizzo { [weak self] url in
      DispatchQueue.main.async {
        guard let self = self else { return }
        if let u = url, var c = URLComponents(string: "codex://web") {
          c.queryItems = [URLQueryItem(name: "url", value: u.absoluteString)]
          if let destinazione = c.url { self.apri(destinazione) }
        }
        self.extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
      }
    }
  }

  private func cercaIndirizzo(_ fine: @escaping (URL?) -> Void) {
    let elementi = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
    let allegati = elementi.flatMap { $0.attachments ?? [] }
    if let a = allegati.first(where: { $0.hasItemConformingToTypeIdentifier("public.url") }) {
      a.loadItem(forTypeIdentifier: "public.url", options: nil) { dato, _ in
        if let u = dato as? URL, u.scheme == "http" || u.scheme == "https" { fine(u); return }
        if let s = dato as? String, let u = URL(string: s) { fine(u); return }
        fine(nil)
      }
      return
    }
    if let a = allegati.first(where: { $0.hasItemConformingToTypeIdentifier("public.plain-text") }) {
      a.loadItem(forTypeIdentifier: "public.plain-text", options: nil) { dato, _ in
        let testo = (dato as? String) ?? ""
        let rilevatore = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let trovato = rilevatore?.firstMatch(in: testo, options: [], range: NSRange(testo.startIndex..., in: testo))?.url
        fine(trovato)
      }
      return
    }
    fine(nil)
  }

  /// Apre Codex: l'estensione risale la catena dei responder fino all'applicazione.
  private func apri(_ url: URL) {
    var r: UIResponder? = self
    while let x = r {
      if let app = x as? UIApplication {
        app.open(url, options: [:], completionHandler: nil)
        return
      }
      r = x.next
    }
  }
}
