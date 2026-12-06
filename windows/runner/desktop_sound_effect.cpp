#include <windows.h>
#include <roapi.h>
#include <winstring.h>

#include <atomic>
#include <cstdint>

#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Media.h>
#include <winrt/Windows.Media.Effects.h>
#include <winrt/Windows.Media.MediaProperties.h>

#include "desktop_sound_processor.h"

namespace {
using namespace winrt;
using namespace winrt::Windows::Foundation;
using namespace winrt::Windows::Foundation::Collections;
using namespace winrt::Windows::Media;
using namespace winrt::Windows::Media::Effects;
using namespace winrt::Windows::Media::MediaProperties;

constexpr wchar_t kClassName[] = L"Mesting.Audio.DesktopSoundEffect";
// Preset and generation are published together so an audio callback already
// in flight cannot acknowledge a newer selection, including A -> B -> A.
std::atomic<uint32_t> selection{0};
std::atomic<uint64_t> processed_frames{0};

void RecordFrames(uint32_t request, size_t frames) noexcept {
  if (frames == 0) return;
  auto previous = processed_frames.load(std::memory_order_relaxed);
  while (selection.load(std::memory_order_acquire) == request) {
    const auto total = previous >> 32 == request ? static_cast<uint32_t>(previous) : 0;
    const auto next = std::min<uint64_t>(UINT32_MAX, static_cast<uint64_t>(total) + frames);
    const auto snapshot = (static_cast<uint64_t>(request) << 32) | next;
    if (processed_frames.compare_exchange_weak(previous, snapshot,
                                               std::memory_order_relaxed)) return;
  }
}

// AudioBuffer exposes interleaved PCM through the WinRT buffer reference.
struct __declspec(uuid("5B0D3235-4DBA-4D44-865E-8F1D0E4FD04D"))
    BufferByteAccess : ::IUnknown {
  virtual HRESULT __stdcall GetBuffer(uint8_t** bytes, uint32_t* capacity) = 0;
};

struct DesktopSoundEffect : implements<DesktopSoundEffect, IBasicAudioEffect> {
  bool UseInputFrameForOutput() const noexcept { return true; }
  IVectorView<AudioEncodingProperties> SupportedEncodingProperties() const {
    auto formats = single_threaded_vector<AudioEncodingProperties>();
    for (const uint32_t rate : {32000u, 44100u, 48000u, 88200u, 96000u, 176400u, 192000u}) {
      for (const uint32_t channels : {1u, 2u, 6u, 8u}) {
        auto format = AudioEncodingProperties::CreatePcm(rate, channels, 32);
        format.Subtype(L"Float");
        formats.Append(format);
        formats.Append(AudioEncodingProperties::CreatePcm(rate, channels, 16));
      }
    }
    return formats.GetView();
  }
  void SetProperties(IPropertySet const&) {}
  void SetEncodingProperties(AudioEncodingProperties const& format) {
    const auto subtype = format.Subtype();
    floating_ = subtype == L"Float" && format.BitsPerSample() == 32;
    const bool int16 = subtype == L"PCM" && format.BitsPerSample() == 16;
    supported_ = (floating_ || int16) && format.ChannelCount() > 0 &&
                 format.ChannelCount() <= 8 && format.SampleRate() >= 8000 &&
                 format.SampleRate() <= 192000;
    if (supported_) processor_.Configure(format.SampleRate(), format.ChannelCount());
  }
  void ProcessFrame(ProcessAudioFrameContext const& context) noexcept {
    const auto request = selection.load(std::memory_order_acquire);
    const int id = request & 0xff;
    if (request != applied_request_) {
      processor_.Reset();
      applied_request_ = request;
    }
    if (!supported_ || id == 0) return;
    try {
      auto buffer = context.InputFrame().LockBuffer(AudioBufferAccessMode::ReadWrite);
      auto reference = buffer.CreateReference();
      auto access = reference.as<BufferByteAccess>();
      uint8_t* bytes = nullptr;
      uint32_t capacity = 0;
      check_hresult(access->GetBuffer(&bytes, &capacity));
      const auto length = std::min(buffer.Length(), capacity);
      if (bytes == nullptr || length == 0) return;
      const size_t changed_frames = floating_
          ? processor_.Process(reinterpret_cast<float*>(bytes),
                               length / sizeof(float), id)
          : processor_.Process(reinterpret_cast<int16_t*>(bytes),
                               length / sizeof(int16_t), id);
      RecordFrames(request, changed_frames);
    } catch (...) {
      // If a device changes format mid-frame, pass its PCM through untouched.
    }
  }
  void DiscardQueuedFrames() noexcept { processor_.Reset(); }
  void Close(MediaEffectClosedReason) noexcept { supported_ = false; }

 private:
  mesting::DesktopSoundProcessor processor_;
  bool floating_ = false;
  bool supported_ = false;
  uint32_t applied_request_ = 0;
};

struct SoundEffectFactory : implements<SoundEffectFactory, winrt::Windows::Foundation::IActivationFactory> {
  IInspectable ActivateInstance() const { return make<DesktopSoundEffect>(); }
};
}  // namespace

extern "C" __declspec(dllexport) HRESULT __stdcall DllGetActivationFactory(
    HSTRING class_id, void** result) noexcept {
  if (!result) return E_POINTER;
  *result = nullptr;
  if (std::wstring_view(WindowsGetStringRawBuffer(class_id, nullptr)) != kClassName) {
    return CLASS_E_CLASSNOTAVAILABLE;
  }
  try {
    *result = winrt::detach_abi(winrt::make<SoundEffectFactory>());
    return S_OK;
  } catch (...) {
    return winrt::to_hresult();
  }
}

extern "C" __declspec(dllexport) int32_t MestingSelectSoundPreset(int32_t id) noexcept {
  if (!mesting::IsDesktopSoundPreset(id)) return 0;
  if (id != 0) {
    const HRESULT apartment = RoInitialize(RO_INIT_MULTITHREADED);
    if (FAILED(apartment) && apartment != RPC_E_CHANGED_MODE) return 0;
    bool available = false;
    try {
      // Confirm registration in the calling app before reporting configuration.
      winrt::hstring class_name(kClassName);
      winrt::com_ptr<::IActivationFactory> factory;
      winrt::check_hresult(RoGetActivationFactory(
          static_cast<HSTRING>(winrt::get_abi(class_name)),
          __uuidof(::IActivationFactory),
          factory.put_void()));
      available = true;
    } catch (...) {
    }
    if (SUCCEEDED(apartment)) RoUninitialize();
    if (!available) return 0;
  }
  auto previous = selection.load(std::memory_order_relaxed);
  do {
    const auto request = ((previous & ~0xffu) + 0x100u) | static_cast<uint32_t>(id);
    if (selection.compare_exchange_weak(previous, request, std::memory_order_release,
                                        std::memory_order_relaxed)) break;
  } while (true);
  return 1;
}

extern "C" __declspec(dllexport) int64_t MestingProcessedSoundFrames() noexcept {
  const auto snapshot = processed_frames.load(std::memory_order_relaxed);
  return snapshot >> 32 == selection.load(std::memory_order_acquire)
      ? static_cast<uint32_t>(snapshot) : 0;
}
