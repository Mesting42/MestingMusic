#pragma once

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

#include <flutter/method_channel.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>
#include <winrt/Windows.Media.Core.h>
#include <winrt/Windows.Media.MediaProperties.h>
#include <winrt/Windows.Storage.Streams.h>

#include "platform_dispatcher.hpp"

namespace mesting {

// The producer supplies consecutive PCM frames on demand. The Windows media
// pipeline pulls directly from this source and still owns the audio device.
class PcmMediaSource : public std::enable_shared_from_this<PcmMediaSource> {
  using Value = flutter::EncodableValue;
  using TimeSpan = winrt::Windows::Foundation::TimeSpan;
  using Request = winrt::Windows::Media::Core::MediaStreamSourceSampleRequest;
  using Deferral = winrt::Windows::Media::Core::MediaStreamSourceSampleRequestDeferral;

 public:
  PcmMediaSource(flutter::BinaryMessenger* messenger,
                 std::shared_ptr<PlatformDispatcher> dispatcher,
                 const std::string& endpoint, int64_t rate, int64_t frames,
                 int64_t start)
      : channel_(messenger, "com.mesting.music/pcm/" + endpoint,
                 &flutter::StandardMethodCodec::GetInstance()),
        dispatcher_(std::move(dispatcher)),
        rate_(rate),
        frames_(frames),
        frame_(std::clamp<int64_t>(start, 0, frames)) {}

  winrt::Windows::Media::Core::MediaSource Create() {
    using namespace winrt::Windows::Media::Core;
    using winrt::Windows::Media::MediaProperties::AudioEncodingProperties;
    auto format = AudioEncodingProperties::CreatePcm(
        static_cast<uint32_t>(rate_), 2, 24);
    MediaStreamSource stream(AudioStreamDescriptor{format});
    stream.Duration(At(frames_));
    stream.CanSeek(true);
    stream.BufferTime(std::chrono::milliseconds(120));
    const auto self = shared_from_this();
    stream.Starting([self](const auto&, const auto& args) {
      const auto request = args.Request();
      const auto position = request.StartPosition();
      // The load already carries the intended start. WinRT can first ask to
      // start a new media item at zero even when a seek was queued on load.
      TimeSpan start;
      {
        std::lock_guard lock(self->mutex_);
        if (self->started_ && position) {
          self->frame_ = self->ToFrame(position.Value());
        }
        self->started_ = true;
        ++self->generation_;
        start = self->At(self->frame_);
      }
      request.SetActualStartPosition(start);
    });
    stream.SampleRequested([self](const auto& sender, const auto& args) {
      self->RequestSample(sender, args.Request());
    });
    stream.Closed([self](const auto&, const auto&) { self->Cancel(); });
    return MediaSource::CreateFromMediaStreamSource(stream);
  }

  void Cancel() {
    std::vector<std::weak_ptr<PendingSample>> pending;
    {
      std::lock_guard lock(mutex_);
      closed_ = true;
      ++generation_;
      pending.swap(pending_);
    }
    for (const auto& entry : pending) {
      if (const auto sample = entry.lock()) sample->Complete();
    }
  }

 private:
  using Stream = winrt::Windows::Media::Core::MediaStreamSource;
  class PendingSample {
   public:
    explicit PendingSample(Deferral deferred) : deferred_(std::move(deferred)) {}
    ~PendingSample() { Complete(); }

    void Complete() noexcept {
      if (completed_.exchange(true)) return;
      try {
        deferred_.Complete();
      } catch (const winrt::hresult_error&) {
        // The media engine can revoke a pending request during shutdown.
      }
    }

   private:
    const Deferral deferred_;
    std::atomic<bool> completed_ = false;
  };

  static constexpr int64_t kTicksPerSecond = 10000000;
  static constexpr int64_t kFrameBytes = 6;

  TimeSpan At(int64_t frame) const {
    return TimeSpan{frame * kTicksPerSecond / rate_};
  }

  int64_t ToFrame(TimeSpan position) const {
    const auto bounded = std::clamp<int64_t>(position.count(), 0, At(frames_).count());
    return (bounded * rate_ + kTicksPerSecond / 2) / kTicksPerSecond;
  }

  void RequestSample(const Stream& stream, const Request& request) {
    int64_t generation;
    int64_t first;
    int64_t count;
    std::shared_ptr<PendingSample> pending;
    {
      std::lock_guard lock(mutex_);
      if (closed_ || frame_ >= frames_) return;
      generation = generation_;
      first = frame_;
      count = (std::min)(rate_ / 10, frames_ - first);
      frame_ += count;
      pending = std::make_shared<PendingSample>(request.GetDeferral());
      std::erase_if(pending_, [](const auto& entry) { return entry.expired(); });
      pending_.emplace_back(pending);
    }
    const auto weak_stream = winrt::make_weak(stream);
    dispatcher_->Post([self = shared_from_this(), weak_stream, request, pending,
                       generation, first, count] {
      if (!self->IsCurrent(generation)) {
        pending->Complete();
        return;
      }
      auto done = [self, weak_stream, request, pending, generation, first, count]
                  (const Value* value) {
        bool failed = false;
        if (self->IsCurrent(generation)) {
          try {
            const auto* bytes = value ? std::get_if<std::vector<uint8_t>>(value) : nullptr;
            if (!bytes || bytes->size() != static_cast<size_t>(count * kFrameBytes)) {
              failed = true;
            } else {
              winrt::Windows::Storage::Streams::DataWriter writer;
              writer.WriteBytes(*bytes);
              auto sample = winrt::Windows::Media::Core::MediaStreamSample::CreateFromBuffer(
                  writer.DetachBuffer(), self->At(first));
              sample.Duration(self->At(first + count) - self->At(first));
              request.Sample(sample);
            }
          } catch (const winrt::hresult_error&) {
            // A seek or source replacement can cancel the pending request.
          }
        }
        // Finish the outstanding request before signaling a decoder failure.
        // WinRT can stop the source as part of processing NotifyError.
        pending->Complete();
        if (failed && self->IsCurrent(generation)) {
          try {
            if (const auto source = weak_stream.get()) {
              source.NotifyError(winrt::Windows::Media::Core::MediaStreamSourceErrorStatus::Other);
            }
          } catch (const winrt::hresult_error&) {
            // A winning replacement can close the source before notification.
          }
        }
      };
      self->channel_.InvokeMethod(
          "read", std::make_unique<Value>(flutter::EncodableList{Value(first), Value(count)}),
          std::make_unique<flutter::MethodResultFunctions<Value>>(
              done, [done](const auto&, const auto&, const auto*) { done(nullptr); },
              [done] { done(nullptr); }));
    });
  }

  bool IsCurrent(int64_t generation) {
    std::lock_guard lock(mutex_);
    return !closed_ && generation == generation_;
  }

  flutter::MethodChannel<Value> channel_;
  std::shared_ptr<PlatformDispatcher> dispatcher_;
  const int64_t rate_;
  const int64_t frames_;
  std::mutex mutex_;
  std::vector<std::weak_ptr<PendingSample>> pending_;
  int64_t frame_;
  int64_t generation_ = 0;
  bool started_ = false;
  bool closed_ = false;
};

}  // namespace mesting
