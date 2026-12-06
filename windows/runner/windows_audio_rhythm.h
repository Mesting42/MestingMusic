#ifndef RUNNER_WINDOWS_AUDIO_RHYTHM_H_
#define RUNNER_WINDOWS_AUDIO_RHYTHM_H_

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <array>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <mutex>
#include <thread>

/// Publishes short-lived measurements of this app's playback stream only.
class WindowsAudioRhythm {
 public:
  explicit WindowsAudioRhythm(flutter::BinaryMessenger* messenger);
  ~WindowsAudioRhythm();

 private:
  struct Frame {
    int64_t id = 0;
    double rms = 0;
    double peak = 0;
    std::array<double, 12> bands{};
    std::chrono::steady_clock::time_point captured_at;
  };

  void Run();
  void Capture(uint64_t generation);
  void StopReading();
  flutter::EncodableMap Read();

  flutter::MethodChannel<flutter::EncodableValue> channel_;
  std::thread worker_;
  std::mutex mutex_;
  std::condition_variable changed_;
  std::atomic<uint64_t> generation_{0};
  bool reading_ = false;
  bool closing_ = false;
  Frame frame_;
};

#endif  // RUNNER_WINDOWS_AUDIO_RHYTHM_H_
