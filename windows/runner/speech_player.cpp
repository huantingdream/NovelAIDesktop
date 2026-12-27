#include "speech_player.h"

#include <windows.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfmediaengine.h>
#include <shlwapi.h>
#include <wrl.h>

namespace {
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::RuntimeClass;
using Microsoft::WRL::RuntimeClassFlags;

class PlaybackEvents final
    : public RuntimeClass<RuntimeClassFlags<Microsoft::WRL::ClassicCom>,
                          IMFMediaEngineNotify> {
 public:
  HRESULT STDMETHODCALLTYPE EventNotify(DWORD event, DWORD_PTR parameter,
                                        DWORD) override {
    if (event == MF_MEDIA_ENGINE_EVENT_NOTIFYSTABLESTATE) {
      ::SetEvent(reinterpret_cast<HANDLE>(parameter));
    }
    return S_OK;
  }
};
}  // namespace

SpeechPlayer::~SpeechPlayer() {
  Stop();
  if (ready_) ::MFShutdown();
}

bool SpeechPlayer::Play(const std::vector<uint8_t>& mp3) {
  Stop();
  if (mp3.empty() || mp3.size() > UINT_MAX) return false;
  if (!ready_) {
    HMODULE platform = ::LoadLibraryExW(L"mfplat.dll", nullptr,
                                        LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!platform) return false;
    ready_ = SUCCEEDED(::MFStartup(MF_VERSION));
    ::FreeLibrary(platform);
    if (!ready_) return false;
  }
  ComPtr<IMFMediaEngineClassFactory> factory;
  ComPtr<IMFAttributes> attributes;
  auto events = Microsoft::WRL::Make<PlaybackEvents>();
  if (!events ||
      FAILED(::CoCreateInstance(CLSID_MFMediaEngineClassFactory, nullptr,
                                CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory))) ||
      FAILED(::MFCreateAttributes(&attributes, 1)) ||
      FAILED(attributes->SetUnknown(MF_MEDIA_ENGINE_CALLBACK, events.Get()))) {
    return false;
  }

  ComPtr<IStream> data;
  data.Attach(::SHCreateMemStream(mp3.data(), static_cast<UINT>(mp3.size())));
  ComPtr<IMFByteStream> stream;
  ComPtr<IMFAttributes> metadata;
  if (!data || FAILED(::MFCreateMFByteStreamOnStream(data.Get(), &stream)) ||
      FAILED(stream.As(&metadata)) ||
      FAILED(metadata->SetString(MF_BYTESTREAM_CONTENT_TYPE, L"audio/mpeg"))) {
    return false;
  }
  ComPtr<IMFMediaEngine> base;
  if (FAILED(factory->CreateInstance(MF_MEDIA_ENGINE_AUDIOONLY,
                                     attributes.Get(), &base))) {
    return false;
  }
  if (FAILED(base->QueryInterface(IID_PPV_ARGS(&engine_)))) {
    base->Shutdown();
    return false;
  }
  // A constant file name hints at the format. No path, text or credentials
  // are passed to the decoder and the source is a seekable byte stream.
  BSTR name = ::SysAllocString(L"voice.mp3");
  HRESULT loaded = name ? engine_->SetSourceFromByteStream(stream.Get(), name)
                        : E_OUTOFMEMORY;
  ::SysFreeString(name);
  if (FAILED(loaded) || FAILED(engine_->Play())) {
    Stop();
    return false;
  }
  return true;
}

void SpeechPlayer::Stop() {
  if (!engine_) return;
  engine_->Shutdown();
  engine_->Release();
  engine_ = nullptr;
}

std::optional<bool> SpeechPlayer::IsPlaying() {
  if (!engine_) return false;
  ComPtr<IMFMediaError> error;
  if (FAILED(engine_->GetError(&error)) || error) {
    Stop();
    return std::nullopt;
  }
  // Include the asynchronous startup phase in playback time.
  if (!engine_->IsEnded()) return true;
  Stop();
  return false;
}
