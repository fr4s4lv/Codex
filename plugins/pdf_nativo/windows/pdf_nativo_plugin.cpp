// Codex su Windows: disegno delle pagine PDF con Windows.Data.Pdf (componente del sistema).
// Il lavoro si fa in thread separati; i risultati tornano al thread dell'interfaccia
// con un messaggio alla finestra principale, perché Flutter accetta le risposte solo lì.

#include "include/pdf_nativo/pdf_nativo_plugin_c_api.h"

#include <windows.h>

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>

#include <winrt/Windows.Data.Pdf.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Storage.Streams.h>
#include <winrt/Windows.UI.h>

#include <atomic>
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
    result->NotImplemented();
  }
};

}  // namespace

void PdfNativoPluginCApiRegisterWithRegistrar(FlutterDesktopPluginRegistrarRef registrar) {
  auto* r = flutter::PluginRegistrarManager::GetInstance()->GetRegistrar<flutter::PluginRegistrarWindows>(registrar);
  r->AddPlugin(std::make_unique<PdfNativoPlugin>(r));
}
