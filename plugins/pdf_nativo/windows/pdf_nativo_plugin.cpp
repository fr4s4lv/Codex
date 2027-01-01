// Codex su Windows: disegno delle pagine PDF con Windows.Data.Pdf (componente del sistema).
// Il lavoro si fa in thread separati; i risultati tornano al thread dell'interfaccia
// con un messaggio alla finestra principale, perché Flutter accetta le risposte solo lì.

#include "include/pdf_nativo/pdf_nativo_plugin_c_api.h"

#include <windows.h>
#include <objbase.h>
#include <commdlg.h>

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>

#include <winrt/Windows.Data.Pdf.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Globalization.h>
#include <winrt/Windows.Media.Ocr.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Storage.Streams.h>
#include <winrt/Windows.UI.h>

#include <algorithm>
#include <atomic>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <vector>

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using Risultato = std::unique_ptr<flutter::MethodResult<EncodableValue>>;

namespace wdp = winrt::Windows::Data::Pdf;
namespace wss = winrt::Windows::Storage::Streams;
namespace wgi = winrt::Windows::Graphics::Imaging;
namespace wmo = winrt::Windows::Media::Ocr;

constexpr UINT kMessaggio = WM_APP + 0x3A1;

const EncodableValue* Valore(const EncodableMap& m, const char* chiave) {
  auto it = m.find(EncodableValue(chiave));
  return it == m.end() ? nullptr : &it->second;
}

int64_t Intero(const EncodableMap& m, const char* chiave, int64_t predefinito) {
  auto v = Valore(m, chiave);
  if (!v) return predefinito;
  if (auto i = std::get_if<int32_t>(v)) return *i;
  if (auto l = std::get_if<int64_t>(v)) return *l;
  if (auto d = std::get_if<double>(v)) return static_cast<int64_t>(*d);
  return predefinito;
}

class PdfNativoPlugin : public flutter::Plugin {
 public:
  explicit PdfNativoPlugin(flutter::PluginRegistrarWindows* registrar) : registrar_(registrar) {
    canale_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
        registrar->messenger(), "codex/pdf_nativo", &flutter::StandardMethodCodec::GetInstance());
    canale_->SetMethodCallHandler([this](const auto& call, auto result) { Gestisci(call, std::move(result)); });
    delegato_ = registrar->RegisterTopLevelWindowProcDelegate(
        [this](HWND, UINT messaggio, WPARAM, LPARAM) -> std::optional<LRESULT> {
          if (messaggio == kMessaggio) {
            Consegna();
            return 0;
          }
          return std::nullopt;
        });
  }

  ~PdfNativoPlugin() override {
    chiuso_->store(true);
    registrar_->UnregisterTopLevelWindowProcDelegate(delegato_);
  }

 private:
  struct Documento {
    wdp::PdfDocument pdf{nullptr};
    std::mutex blocco;
  };

  flutter::PluginRegistrarWindows* registrar_;
  std::unique_ptr<flutter::MethodChannel<EncodableValue>> canale_;
  int delegato_ = 0;
  std::mutex blocco_;
  std::map<int64_t, std::shared_ptr<Documento>> documenti_;
  int64_t prossimo_ = 1;
  std::mutex codaBlocco_;
  std::deque<std::function<void()>> coda_;
  std::shared_ptr<std::atomic<bool>> chiuso_ = std::make_shared<std::atomic<bool>>(false);

  HWND Finestra() {
    auto vista = registrar_->GetView();
    HWND h = vista ? vista->GetNativeWindow() : nullptr;
    HWND radice = h ? ::GetAncestor(h, GA_ROOT) : nullptr;
    return radice ? radice : h;
  }

  // Esegue f nel thread dell'interfaccia.
  void Rimanda(std::function<void()> f) {
    {
      std::lock_guard<std::mutex> g(codaBlocco_);
      coda_.push_back(std::move(f));
    }
    ::PostMessage(Finestra(), kMessaggio, 0, 0);
  }

  void Consegna() {
    std::deque<std::function<void()>> da;
    {
      std::lock_guard<std::mutex> g(codaBlocco_);
      da.swap(coda_);
    }
    for (auto& f : da) f();
  }

  void Lavora(std::function<void()> f) {
    std::thread([f = std::move(f)]() {
      winrt::init_apartment(winrt::apartment_type::multi_threaded);
      f();
      winrt::uninit_apartment();
    }).detach();
  }

  static std::string Messaggio(const winrt::hresult_error& e) { return winrt::to_string(e.message()); }

  void Gestisci(const flutter::MethodCall<EncodableValue>& call, Risultato result) {
    const auto* argomenti = std::get_if<EncodableMap>(call.arguments());
    EncodableMap a = argomenti ? *argomenti : EncodableMap();
    const std::string& metodo = call.method_name();
    if (metodo == "apri") {
      auto v = Valore(a, "dati");
      const auto* dati = v ? std::get_if<std::vector<uint8_t>>(v) : nullptr;
      if (!dati) {
        result->Error("argomenti", "dati mancanti");
        return;
      }
      std::string password;
      if (auto p = Valore(a, "password")) {
        if (auto s = std::get_if<std::string>(p)) password = *s;
      }
      auto copia = std::make_shared<std::vector<uint8_t>>(*dati);
      auto r = std::shared_ptr<flutter::MethodResult<EncodableValue>>(std::move(result));
      Lavora([this, copia, password, r, chiuso = chiuso_]() {
        try {
          wss::InMemoryRandomAccessStream flusso;
          wss::DataWriter scrivi(flusso);
          scrivi.WriteBytes(winrt::array_view<const uint8_t>(copia->data(), copia->data() + copia->size()));
          scrivi.StoreAsync().get();
          scrivi.FlushAsync().get();
          scrivi.DetachStream();
          flusso.Seek(0);
          wdp::PdfDocument pdf = password.empty()
                                     ? wdp::PdfDocument::LoadFromStreamAsync(flusso).get()
                                     : wdp::PdfDocument::LoadFromStreamAsync(flusso, winrt::to_hstring(password)).get();
          auto doc = std::make_shared<Documento>();
          doc->pdf = pdf;
          const int64_t pagine = pdf.PageCount();
          if (chiuso->load()) return;
          Rimanda([this, doc, pagine, r]() {
            int64_t id;
            {
              std::lock_guard<std::mutex> g(blocco_);
              id = prossimo_++;
              documenti_[id] = doc;
            }
            r->Success(EncodableValue(EncodableMap{{EncodableValue("id"), EncodableValue(id)},
                                                   {EncodableValue("pagine"), EncodableValue(pagine)}}));
          });
        } catch (const winrt::hresult_error& e) {
          if (chiuso->load()) return;
          const bool pw = e.code() == HRESULT_FROM_WIN32(ERROR_WRONG_PASSWORD);
          const std::string m = Messaggio(e);
          Rimanda([r, pw, m]() { r->Error(pw ? "password" : "apertura", m); });
        } catch (...) {
          if (chiuso->load()) return;
          Rimanda([r]() { r->Error("apertura", "PDF non leggibile"); });
        }
      });
      return;
    }
    if (metodo == "paginaWeb") {
      std::string url;
      if (auto v = Valore(a, "url")) {
        if (auto t = std::get_if<std::string>(v)) url = *t;
      }
      if (!(url.rfind("http://", 0) == 0 || url.rfind("https://", 0) == 0) || url.find('"') != std::string::npos) {
        result->Error("web", "Indirizzo non valido");
        return;
      }
      auto r = std::shared_ptr<flutter::MethodResult<EncodableValue>>(std::move(result));
      Lavora([this, url, r, chiuso = chiuso_]() {
        // Microsoft Edge (sempre presente in Windows 10 e 11) apre la pagina senza finestra e la stampa in PDF
        std::wstring edge;
        for (const wchar_t* variabile : {L"ProgramFiles(x86)", L"ProgramFiles", L"LOCALAPPDATA"}) {
          wchar_t base[MAX_PATH];
          if (GetEnvironmentVariableW(variabile, base, MAX_PATH) == 0) continue;
          std::wstring c = std::wstring(base) + L"\\Microsoft\\Edge\\Application\\msedge.exe";
          if (GetFileAttributesW(c.c_str()) != INVALID_FILE_ATTRIBUTES) {
            edge = c;
            break;
          }
        }
        if (edge.empty()) {
          if (chiuso->load()) return;
          Rimanda([r]() { r->Error("web", "Microsoft Edge non trovato: serve per creare il PDF dalla pagina web."); });
          return;
        }
        wchar_t tmp[MAX_PATH];
        GetTempPathW(MAX_PATH, tmp);
        const std::wstring uscita = std::wstring(tmp) + L"codex-web-" + std::to_wstring(GetTickCount64()) + L".pdf";
        const std::wstring profilo = std::wstring(tmp) + L"codex-edge";
        std::wstring riga = L"\"" + edge + L"\" --headless --disable-gpu --no-first-run --no-default-browser-check --hide-scrollbars"
                            L" --no-pdf-header-footer --print-to-pdf-no-header --virtual-time-budget=8000"
                            L" --user-data-dir=\"" + profilo + L"\" --print-to-pdf=\"" + uscita + L"\" \"" + winrt::to_hstring(url).c_str() + L"\"";
        STARTUPINFOW si{};
        si.cb = sizeof(si);
        si.dwFlags = STARTF_USESHOWWINDOW;
        si.wShowWindow = SW_HIDE;
        PROCESS_INFORMATION pi{};
        std::vector<wchar_t> comando(riga.begin(), riga.end());
        comando.push_back(0);
        if (!CreateProcessW(nullptr, comando.data(), nullptr, nullptr, FALSE, CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi)) {
          if (chiuso->load()) return;
          Rimanda([r]() { r->Error("web", "Impossibile avviare Microsoft Edge"); });
          return;
        }
        const DWORD atteso = WaitForSingleObject(pi.hProcess, 90000);
        if (atteso == WAIT_TIMEOUT) TerminateProcess(pi.hProcess, 1);
        CloseHandle(pi.hProcess);
        CloseHandle(pi.hThread);
        auto dati = std::make_shared<std::vector<uint8_t>>();
        HANDLE f = CreateFileW(uscita.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
        if (f != INVALID_HANDLE_VALUE) {
          LARGE_INTEGER n{};
          GetFileSizeEx(f, &n);
          dati->resize(static_cast<size_t>(n.QuadPart));
          DWORD letti = 0;
          if (!dati->empty()) ReadFile(f, dati->data(), static_cast<DWORD>(dati->size()), &letti, nullptr);
          dati->resize(letti);
          CloseHandle(f);
          DeleteFileW(uscita.c_str());
        }
        if (chiuso->load()) return;
        if (dati->size() < 64) {
          Rimanda([r]() { r->Error("web", "La pagina non si è potuta salvare in PDF (controllare l'indirizzo e la connessione)."); });
          return;
        }
        Rimanda([r, dati]() {
          r->Success(EncodableValue(EncodableMap{{EncodableValue("pdf"), EncodableValue(*dati)}, {EncodableValue("titolo"), EncodableValue(std::string())}}));
        });
      });
      return;
    }
    if (metodo == "ocr") {
      auto v = Valore(a, "immagine");
      const auto* dati = v ? std::get_if<std::vector<uint8_t>>(v) : nullptr;
      if (!dati) {
        result->Error("argomenti", "immagine mancante");
        return;
      }
      std::vector<std::string> lingue;
      if (auto l = Valore(a, "lingue")) {
        if (auto ll = std::get_if<EncodableList>(l)) {
          for (const auto& x : *ll) {
            if (auto s = std::get_if<std::string>(&x)) lingue.push_back(*s);
          }
        }
      }
      auto copia = std::make_shared<std::vector<uint8_t>>(*dati);
      auto r = std::shared_ptr<flutter::MethodResult<EncodableValue>>(std::move(result));
      Lavora([this, copia, lingue, r, chiuso = chiuso_]() {
        try {
          wss::InMemoryRandomAccessStream flusso;
          wss::DataWriter scrivi(flusso);
          scrivi.WriteBytes(winrt::array_view<const uint8_t>(copia->data(), copia->data() + copia->size()));
          scrivi.StoreAsync().get();
          scrivi.FlushAsync().get();
          scrivi.DetachStream();
          flusso.Seek(0);
          auto decodifica = wgi::BitmapDecoder::CreateAsync(flusso).get();
          auto immagine = decodifica.GetSoftwareBitmapAsync(wgi::BitmapPixelFormat::Bgra8, wgi::BitmapAlphaMode::Premultiplied).get();
          wmo::OcrEngine motore{nullptr};
          for (const auto& l : lingue) {
            try {
              winrt::Windows::Globalization::Language lingua(winrt::to_hstring(l));
              if (wmo::OcrEngine::IsLanguageSupported(lingua)) {
                motore = wmo::OcrEngine::TryCreateFromLanguage(lingua);
                if (motore) break;
              }
            } catch (...) {
            }
          }
          if (!motore) motore = wmo::OcrEngine::TryCreateFromUserProfileLanguages();
          if (!motore) {
            if (chiuso->load()) return;
            Rimanda([r]() { r->Error("lingua", "In Windows non è installata nessuna lingua per il riconoscimento del testo (Impostazioni > Ora e lingua)."); });
            return;
          }
          auto esito = motore.RecognizeAsync(immagine).get();
          const double w = immagine.PixelWidth(), h = immagine.PixelHeight();
          auto parole = std::make_shared<EncodableList>();
          for (const auto& riga : esito.Lines()) {
            for (const auto& p : riga.Words()) {
              const auto b = p.BoundingRect();
              parole->push_back(EncodableValue(EncodableList{
                  EncodableValue(winrt::to_string(p.Text())), EncodableValue(b.X / w), EncodableValue(b.Y / h),
                  EncodableValue((b.X + b.Width) / w), EncodableValue((b.Y + b.Height) / h)}));
            }
          }
          if (chiuso->load()) return;
          Rimanda([r, parole]() { r->Success(EncodableValue(*parole)); });
        } catch (const winrt::hresult_error& e) {
          if (chiuso->load()) return;
          const std::string m = Messaggio(e);
          Rimanda([r, m]() { r->Error("ocr", m); });
        } catch (...) {
          if (chiuso->load()) return;
          Rimanda([r]() { r->Error("ocr", "riconoscimento non riuscito"); });
        }
      });
      return;
    }
    if (metodo == "chiudi") {
      std::lock_guard<std::mutex> g(blocco_);
      documenti_.erase(Intero(a, "id", 0));
      result->Success();
      return;
    }
    if (metodo == "disegna") {
      const int64_t id = Intero(a, "id", 0);
      const uint32_t indice = static_cast<uint32_t>(Intero(a, "pagina", 0));
      const uint32_t lp = static_cast<uint32_t>(Intero(a, "larghezza", 0));
      const uint32_t ap = static_cast<uint32_t>(Intero(a, "altezza", 0));
      double area[4] = {0, 0, 1, 1};
      if (auto v = Valore(a, "area")) {
        if (auto l = std::get_if<EncodableList>(v)) {
          for (size_t i = 0; i < 4 && i < l->size(); i++) {
            if (auto d = std::get_if<double>(&(*l)[i])) area[i] = *d;
          }
        } else if (auto l2 = std::get_if<std::vector<double>>(v)) {
          for (size_t i = 0; i < 4 && i < l2->size(); i++) area[i] = (*l2)[i];
        }
      }
      std::shared_ptr<Documento> doc;
      {
        std::lock_guard<std::mutex> g(blocco_);
        auto it = documenti_.find(id);
        if (it != documenti_.end()) doc = it->second;
      }
      if (!doc || lp == 0 || ap == 0 || static_cast<uint64_t>(lp) * ap > 80000000ull) {
        result->Error("documento", "documento chiuso o misura non valida");
        return;
      }
      auto r = std::shared_ptr<flutter::MethodResult<EncodableValue>>(std::move(result));
      Lavora([this, doc, indice, lp, ap, area0 = area[0], area1 = area[1], area2 = area[2], area3 = area[3], r,
              chiuso = chiuso_]() {
        try {
          std::vector<uint8_t> png;
          {
            std::lock_guard<std::mutex> g(doc->blocco);
            auto pagina = doc->pdf.GetPage(indice);
            const auto misura = pagina.Size();  // già ruotata, in DIP
            wdp::PdfPageRenderOptions opzioni;
            opzioni.SourceRect(winrt::Windows::Foundation::Rect{
                static_cast<float>(area0 * misura.Width), static_cast<float>(area1 * misura.Height),
                static_cast<float>(area2 * misura.Width), static_cast<float>(area3 * misura.Height)});
            opzioni.DestinationWidth(lp);
            opzioni.DestinationHeight(ap);
            opzioni.BackgroundColor(winrt::Windows::UI::Color{255, 255, 255, 255});
            wss::InMemoryRandomAccessStream uscita;
            pagina.RenderToStreamAsync(uscita, opzioni).get();
            const auto n = static_cast<uint32_t>(uscita.Size());
            uscita.Seek(0);
            wss::DataReader leggi(uscita);
            leggi.LoadAsync(n).get();
            png.resize(n);
            leggi.ReadBytes(winrt::array_view<uint8_t>(png.data(), png.data() + png.size()));
          }
          if (chiuso->load()) return;
          auto dati = std::make_shared<std::vector<uint8_t>>(std::move(png));
          Rimanda([r, dati, lp, ap]() {
            r->Success(EncodableValue(EncodableMap{{EncodableValue("png"), EncodableValue(*dati)},
                                                   {EncodableValue("larghezza"), EncodableValue(static_cast<int64_t>(lp))},
                                                   {EncodableValue("altezza"), EncodableValue(static_cast<int64_t>(ap))}}));
          });
        } catch (const winrt::hresult_error& e) {
          if (chiuso->load()) return;
          const std::string m = Messaggio(e);
          Rimanda([r, m]() { r->Error("disegno", m); });
        } catch (...) {
          if (chiuso->load()) return;
          Rimanda([r]() { r->Error("disegno", "pagina non disegnabile"); });
        }
      });
      return;
    }
    if (metodo == "appunti") {
      result->Success(ImmagineAppunti());
      return;
    }
    if (metodo == "stampa") {
      auto v = Valore(a, "dati");
      const auto* dati = v ? std::get_if<std::vector<uint8_t>>(v) : nullptr;
      std::string nome = "Documento";
      if (auto n = Valore(a, "nome")) {
        if (auto s = std::get_if<std::string>(n)) nome = *s;
      }
      int64_t pagine = Intero(a, "pagine", 1);
      if (!dati) {
        result->Error("argomenti", "dati mancanti");
        return;
      }
      Stampa(*dati, nome, pagine, std::move(result));
      return;
    }
    result->NotImplemented();
  }

  // Immagine negli appunti come file BMP (il formato DIB degli appunti con l'intestazione di file).
  EncodableValue ImmagineAppunti() {
    if (!::IsClipboardFormatAvailable(CF_DIB) || !::OpenClipboard(nullptr)) return EncodableValue();
    EncodableValue esito;
    HANDLE h = ::GetClipboardData(CF_DIB);
    if (h) {
      const auto* dib = static_cast<const uint8_t*>(::GlobalLock(h));
      const size_t n = ::GlobalSize(h);
      if (dib && n >= sizeof(BITMAPINFOHEADER)) {
        const auto* bih = reinterpret_cast<const BITMAPINFOHEADER*>(dib);
        size_t extra = (bih->biCompression == BI_BITFIELDS && bih->biSize == sizeof(BITMAPINFOHEADER)) ? 12 : 0;
        size_t tavolozza = bih->biClrUsed ? bih->biClrUsed * 4 : (bih->biBitCount <= 8 ? (size_t(1) << bih->biBitCount) * 4 : 0);
        const uint32_t inizio = static_cast<uint32_t>(14 + bih->biSize + extra + tavolozza);
        std::vector<uint8_t> bmp(14 + n);
        const uint32_t totale = static_cast<uint32_t>(bmp.size());
        bmp[0] = 'B';
        bmp[1] = 'M';
        memcpy(&bmp[2], &totale, 4);
        memset(&bmp[6], 0, 4);
        memcpy(&bmp[10], &inizio, 4);
        memcpy(&bmp[14], dib, n);
        esito = EncodableValue(EncodableMap{{EncodableValue("bmp"), EncodableValue(bmp)}});
      }
      if (dib) ::GlobalUnlock(h);
    }
    ::CloseClipboard();
    return esito;
  }

  // Stampa: finestra di stampa di Windows, poi ogni pagina disegnata da Windows.Data.Pdf e inviata alla stampante.
  void Stampa(const std::vector<uint8_t>& dati, const std::string& nome, int64_t pagine, Risultato result) {
    PRINTPAGERANGE intervalli[16];
    PRINTDLGEXW pd = {};
    pd.lStructSize = sizeof(pd);
    pd.hwndOwner = Finestra();
    pd.Flags = PD_RETURNDC | PD_NOSELECTION | PD_NOCURRENTPAGE | PD_USEDEVMODECOPIESANDCOLLATE;
    pd.nPageRanges = 0;
    pd.nMaxPageRanges = 16;
    pd.lpPageRanges = intervalli;
    pd.nMinPage = 1;
    pd.nMaxPage = static_cast<DWORD>(pagine < 1 ? 1 : pagine);
    pd.nCopies = 1;
    pd.nStartPage = START_PAGE_GENERAL;
    const HRESULT hr = ::PrintDlgExW(&pd);
    if (pd.hDevMode) ::GlobalFree(pd.hDevMode);
    if (pd.hDevNames) ::GlobalFree(pd.hDevNames);
    if (FAILED(hr) || pd.dwResultAction != PD_RESULT_PRINT || !pd.hDC) {
      if (pd.hDC) ::DeleteDC(pd.hDC);
      result->Success(EncodableValue(false));
      return;
    }
    std::vector<std::pair<int, int>> scelte;
    if (pd.Flags & PD_PAGENUMS) {
      for (DWORD i = 0; i < pd.nPageRanges; i++) scelte.push_back({static_cast<int>(intervalli[i].nFromPage) - 1, static_cast<int>(intervalli[i].nToPage) - 1});
    } else {
      scelte.push_back({0, static_cast<int>(pagine) - 1});
    }
    HDC dc = pd.hDC;
    auto copia = std::make_shared<std::vector<uint8_t>>(dati);
    auto r = std::shared_ptr<flutter::MethodResult<EncodableValue>>(std::move(result));
    std::wstring titolo = winrt::to_hstring(nome).c_str();
    Lavora([this, dc, copia, scelte, titolo, r, chiuso = chiuso_]() {
      bool ok = false;
      try {
        wss::InMemoryRandomAccessStream flusso;
        wss::DataWriter scrivi(flusso);
        scrivi.WriteBytes(winrt::array_view<const uint8_t>(copia->data(), copia->data() + copia->size()));
        scrivi.StoreAsync().get();
        scrivi.DetachStream();
        flusso.Seek(0);
        auto pdf = wdp::PdfDocument::LoadFromStreamAsync(flusso).get();
        DOCINFOW di = {};
        di.cbSize = sizeof(di);
        di.lpszDocName = titolo.c_str();
        if (::StartDocW(dc, &di) > 0) {
          const int larghezza = ::GetDeviceCaps(dc, HORZRES), altezza = ::GetDeviceCaps(dc, VERTRES);
          const int dpiX = ::GetDeviceCaps(dc, LOGPIXELSX);
          for (auto [da, a] : scelte) {
            for (int i = da; i <= a && i < static_cast<int>(pdf.PageCount()); i++) {
              if (i < 0) continue;
              auto pagina = pdf.GetPage(static_cast<uint32_t>(i));
              const auto m = pagina.Size();
              // adatta la pagina all'area stampabile mantenendo le proporzioni
              const double s = std::min(larghezza / static_cast<double>(m.Width), altezza / static_cast<double>(m.Height));
              const int w = static_cast<int>(m.Width * s), h = static_cast<int>(m.Height * s);
              // si disegna a non più di 300 dpi: la stampante ingrandisce il resto
              const double riduci = dpiX > 300 ? 300.0 / dpiX : 1.0;
              wdp::PdfPageRenderOptions o;
              o.DestinationWidth(static_cast<uint32_t>(w * riduci));
              o.DestinationHeight(static_cast<uint32_t>(h * riduci));
              o.BackgroundColor(winrt::Windows::UI::Color{255, 255, 255, 255});
              o.BitmapEncoderId(winrt::Windows::Graphics::Imaging::BitmapEncoder::BmpEncoderId());
              wss::InMemoryRandomAccessStream uscita;
              pagina.RenderToStreamAsync(uscita, o).get();
              const auto n = static_cast<uint32_t>(uscita.Size());
              uscita.Seek(0);
              wss::DataReader leggi(uscita);
              leggi.LoadAsync(n).get();
              std::vector<uint8_t> bmp(n);
              leggi.ReadBytes(winrt::array_view<uint8_t>(bmp.data(), bmp.data() + bmp.size()));
              if (n < 54) continue;
              uint32_t inizio;
              memcpy(&inizio, &bmp[10], 4);
              const auto* info = reinterpret_cast<const BITMAPINFO*>(&bmp[14]);
              ::StartPage(dc);
              ::SetStretchBltMode(dc, HALFTONE);
              ::StretchDIBits(dc, (larghezza - w) / 2, (altezza - h) / 2, w, h, 0, 0, info->bmiHeader.biWidth, std::abs(info->bmiHeader.biHeight),
                              &bmp[inizio], info, DIB_RGB_COLORS, SRCCOPY);
              ::EndPage(dc);
            }
          }
          ::EndDoc(dc);
          ok = true;
        }
      } catch (...) {
        ok = false;
      }
      ::DeleteDC(dc);
      if (chiuso->load()) return;
      Rimanda([r, ok]() { r->Success(EncodableValue(ok)); });
    });
  }
};

}  // namespace

void PdfNativoPluginCApiRegisterWithRegistrar(FlutterDesktopPluginRegistrarRef registrar) {
  auto* r = flutter::PluginRegistrarManager::GetInstance()->GetRegistrar<flutter::PluginRegistrarWindows>(registrar);
  r->AddPlugin(std::make_unique<PdfNativoPlugin>(r));
}
