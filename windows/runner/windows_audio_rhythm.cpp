#include "windows_audio_rhythm.h"

#include <windows.h>
#include <audioclient.h>
#include <audioclientactivationparams.h>
#include <mmdeviceapi.h>
#include <wrl.h>

#include <algorithm>
#include <cmath>
#include <complex>
#include <functional>

namespace {

using Microsoft::WRL::ComPtr;
using Microsoft::WRL::FtmBase;
using Microsoft::WRL::Make;
using Microsoft::WRL::RuntimeClass;
using Microsoft::WRL::RuntimeClassFlags;
using Microsoft::WRL::ClassicCom;
using namespace std::chrono_literals;

constexpr size_t kWindow = 2048;
constexpr DWORD kSampleRate = 44100;
constexpr double kPi = 3.14159265358979323846;

class Activation final
    : public RuntimeClass<RuntimeClassFlags<ClassicCom>,
                          IActivateAudioInterfaceCompletionHandler, FtmBase> {
 public:
  Activation() : ready(CreateEvent(nullptr, TRUE, FALSE, nullptr)) {}
  ~Activation() override {
    if (ready) CloseHandle(ready);
  }

  HRESULT STDMETHODCALLTYPE ActivateCompleted(
      IActivateAudioInterfaceAsyncOperation*) override {
    SetEvent(ready);
    return S_OK;
  }

  HANDLE ready;
};

ComPtr<IAudioClient> OpenPlaybackCapture(const std::function<bool()>& retired) {
  // Resolve at runtime, so systems without isolated process capture still
  // launch and the Flutter scene can run from the playback clock alone.
  static const HMODULE audio = LoadLibraryExW(
      L"Mmdevapi.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (!audio) return {};
  using ActivateAsync = decltype(&ActivateAudioInterfaceAsync);
  const auto activate = reinterpret_cast<ActivateAsync>(
      GetProcAddress(audio, "ActivateAudioInterfaceAsync"));
  if (!activate) return {};
  const auto complete = Make<Activation>();
  if (!complete || !complete->ready) return {};

  AUDIOCLIENT_ACTIVATION_PARAMS params{};
  params.ActivationType = AUDIOCLIENT_ACTIVATION_TYPE_PROCESS_LOOPBACK;
  params.ProcessLoopbackParams.TargetProcessId = GetCurrentProcessId();
  params.ProcessLoopbackParams.ProcessLoopbackMode =
      PROCESS_LOOPBACK_MODE_INCLUDE_TARGET_PROCESS_TREE;
  PROPVARIANT properties{};
  properties.vt = VT_BLOB;
  properties.blob.cbSize = sizeof(params);
  properties.blob.pBlobData = reinterpret_cast<BYTE*>(&params);
  ComPtr<IActivateAudioInterfaceAsyncOperation> operation;
  if (FAILED(activate(VIRTUAL_AUDIO_DEVICE_PROCESS_LOOPBACK, __uuidof(IAudioClient),
                      &properties, complete.Get(), &operation))) {
    return {};
  }

  const auto deadline = std::chrono::steady_clock::now() + 3s;
  while (!retired() && std::chrono::steady_clock::now() < deadline) {
    const auto status = WaitForSingleObject(complete->ready, 20);
    if (status == WAIT_TIMEOUT) continue;
    if (status != WAIT_OBJECT_0) return {};
    HRESULT activation_result = E_FAIL;
    ComPtr<IUnknown> service;
    ComPtr<IAudioClient> client;
    if (SUCCEEDED(operation->GetActivateResult(&activation_result, &service)) &&
        SUCCEEDED(activation_result) && service && SUCCEEDED(service.As(&client))) {
      return client;
    }
    return {};
  }
  return {};
}

// In-place radix-2 FFT. A Hann window reduces leakage between the log bands.
std::array<double, 12> Spectrum(const std::array<double, kWindow>& samples,
                                size_t start) {
  std::array<std::complex<double>, kWindow> bins{};
  static const auto window = [] {
    std::array<double, kWindow> coefficients{};
    for (size_t i = 0; i < kWindow; ++i) {
      coefficients[i] = .5 - .5 * std::cos(2 * kPi * i / (kWindow - 1));
    }
    return coefficients;
  }();
  for (size_t i = 0, reverse = 0; i < kWindow; ++i) {
    bins[reverse] = samples[(start + i) % kWindow] * window[i];
    size_t bit = kWindow >> 1;
    while (bit != 0 && (reverse & bit) != 0) {
      reverse ^= bit;
      bit >>= 1;
    }
    reverse ^= bit;
  }
  for (size_t width = 2; width <= kWindow; width *= 2) {
    const auto step = std::polar(1.0, -2 * kPi / width);
    for (size_t base = 0; base < kWindow; base += width) {
      std::complex<double> rotation(1);
      for (size_t i = 0; i < width / 2; ++i) {
        auto& left = bins[base + i];
        auto& right = bins[base + i + width / 2];
        const auto contribution = rotation * right;
        right = left - contribution;
        left += contribution;
        rotation *= step;
      }
    }
  }
  constexpr std::array<double, 13> edges{
      20, 55, 95, 160, 260, 430, 700, 1100, 1800, 3000, 4900, 8000, 16000};
  std::array<double, 12> bands{};
  size_t band = 0;
  for (size_t i = 1; i < kWindow / 2; ++i) {
    const double hz = i * static_cast<double>(kSampleRate) / kWindow;
    while (band < bands.size() && hz >= edges[band + 1]) ++band;
    if (band == bands.size()) break;
    const double amplitude = 4.0 * std::abs(bins[i]) / kWindow;
    bands[band] = std::max(bands[band], amplitude);
  }
  return bands;
}

}  // namespace

WindowsAudioRhythm::WindowsAudioRhythm(flutter::BinaryMessenger* messenger)
    : channel_(messenger, "com.mesting.music/windows_audio_rhythm",
               &flutter::StandardMethodCodec::GetInstance()) {
  channel_.SetMethodCallHandler(
      [this](const auto& call, std::unique_ptr<flutter::MethodResult<>> result) {
        if (call.method_name() != "sample") {
          result->NotImplemented();
          return;
        }
        const auto* enabled =
            call.arguments() ? std::get_if<bool>(call.arguments()) : nullptr;
        if (enabled && *enabled) {
          result->Success(flutter::EncodableValue(Read()));
        } else {
          StopReading();
          result->Success(flutter::EncodableValue(flutter::EncodableMap{}));
        }
      });
}

WindowsAudioRhythm::~WindowsAudioRhythm() {
  channel_.SetMethodCallHandler(nullptr);
  {
    const std::lock_guard<std::mutex> lock(mutex_);
    closing_ = true;
    ++generation_;
  }
  changed_.notify_one();
  if (worker_.joinable()) worker_.join();
}

flutter::EncodableMap WindowsAudioRhythm::Read() {
  const std::lock_guard<std::mutex> lock(mutex_);
  if (!reading_) {
    reading_ = true;
    ++generation_;
    if (!worker_.joinable()) worker_ = std::thread([this] { Run(); });
    changed_.notify_one();
  }
  if (frame_.id == 0 ||
      std::chrono::steady_clock::now() - frame_.captured_at > 180ms) {
    return {};
  }
  flutter::EncodableList bands;
  for (const auto level : frame_.bands) bands.emplace_back(level);
  return {
      {flutter::EncodableValue("available"), flutter::EncodableValue(true)},
      {flutter::EncodableValue("frameId"), flutter::EncodableValue(frame_.id)},
      {flutter::EncodableValue("rms"), flutter::EncodableValue(frame_.rms)},
      {flutter::EncodableValue("peak"), flutter::EncodableValue(frame_.peak)},
      {flutter::EncodableValue("bands"), flutter::EncodableValue(bands)},
  };
}

void WindowsAudioRhythm::StopReading() {
  const std::lock_guard<std::mutex> lock(mutex_);
  if (!reading_) return;
  // Account and player routes can change while WASAPI is opening or stopping.
  // Retire the capture without waiting on WASAPI from the Flutter thread.
  reading_ = false;
  ++generation_;
  frame_ = {};
}

void WindowsAudioRhythm::Run() {
  uint64_t observed = 0;
  for (;;) {
    {
      std::unique_lock<std::mutex> lock(mutex_);
      changed_.wait(lock, [&] {
        return closing_ || (reading_ && generation_.load() != observed);
      });
      if (closing_) return;
      observed = generation_.load();
    }
    Capture(observed);
  }
}

void WindowsAudioRhythm::Capture(uint64_t generation) {
  const auto retired = [&] { return generation != generation_.load(); };
  if (FAILED(CoInitializeEx(nullptr, COINIT_MULTITHREADED))) return;
  const auto uninitialize = [](void*) { CoUninitialize(); };
  const std::unique_ptr<void, decltype(uninitialize)> apartment(this, uninitialize);
  const auto client = OpenPlaybackCapture(retired);
  if (!client || retired()) return;
  WAVEFORMATEX format{};
  format.wFormatTag = WAVE_FORMAT_PCM;
  format.nChannels = 2;
  format.nSamplesPerSec = kSampleRate;
  format.wBitsPerSample = 16;
  format.nBlockAlign = 4;
  format.nAvgBytesPerSec = kSampleRate * format.nBlockAlign;
  const auto close_event = [](void* event) { CloseHandle(event); };
  const std::unique_ptr<void, decltype(close_event)> packet_ready(
      CreateEvent(nullptr, FALSE, FALSE, nullptr), close_event);
  ComPtr<IAudioCaptureClient> capture;
  if (!packet_ready ||
      FAILED(client->Initialize(AUDCLNT_SHAREMODE_SHARED,
                                AUDCLNT_STREAMFLAGS_LOOPBACK |
                                    AUDCLNT_STREAMFLAGS_EVENTCALLBACK,
                                0, 0, &format, nullptr)) ||
      FAILED(client->SetEventHandle(packet_ready.get())) ||
      FAILED(client->GetService(IID_PPV_ARGS(&capture))) ||
      FAILED(client->Start())) {
    return;
  }

  std::array<double, kWindow> history{};
  size_t write = 0;
  int64_t frame_id = 0;
  while (!retired()) {
    const DWORD ready = WaitForSingleObject(packet_ready.get(), 28);
    if (ready == WAIT_TIMEOUT) continue;
    if (ready != WAIT_OBJECT_0) break;
    UINT32 count = 0;
    bool received = false;
    while (SUCCEEDED(capture->GetNextPacketSize(&count)) && count != 0 &&
           !retired()) {
      BYTE* data = nullptr;
      DWORD flags = 0;
      if (FAILED(capture->GetBuffer(&data, &count, &flags, nullptr, nullptr))) break;
      const auto* pcm = reinterpret_cast<const int16_t*>(data);
      const bool silence = !pcm || (flags & AUDCLNT_BUFFERFLAGS_SILENT);
      for (size_t i = 0; i < count; ++i) {
        history[write] = silence ? 0.0 :
            (static_cast<double>(pcm[2 * i]) + pcm[2 * i + 1]) / 65536.0;
        write = (write + 1) % kWindow;
      }
      capture->ReleaseBuffer(count);
      received = received || count != 0;
    }
    if (received) {
      Frame measured{};
      for (const double sample : history) {
        measured.rms += sample * sample;
        measured.peak = std::max(measured.peak, std::abs(sample));
      }
      measured.rms = std::sqrt(measured.rms / kWindow);
      measured.bands = Spectrum(history, write);
      measured.id = ++frame_id;
      measured.captured_at = std::chrono::steady_clock::now();
      const std::lock_guard<std::mutex> lock(mutex_);
      if (!retired()) frame_ = measured;
    }
  }
  client->Stop();
}
