#pragma comment(lib, "windowsapp")

#include <chrono>
#include <algorithm>
#include <map>
#include <utility>

// This must be included before many other Windows headers.
#include <windows.h>

#include <flutter/event_channel.h>
#include <flutter/event_stream_handler_functions.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include "uri_utils.hpp"
#include "platform_dispatcher.hpp"
#include "pcm_media_source.hpp"

#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Media.Audio.h>
#include <winrt/Windows.Media.Core.h>
#include <winrt/Windows.Media.Playback.h>
#include <winrt/Windows.Storage.h>
#include <winrt/Windows.System.h>
#define TO_MILLISECONDS(timespan) timespan.count() / 10000
#define TO_MICROSECONDS(timespan) TO_MILLISECONDS(timespan) * 1000

using flutter::EncodableMap;
using flutter::EncodableValue;

using namespace winrt::Windows::Foundation;
using namespace winrt::Windows::Media;

using winrt::Windows::Media::Core::MediaSource;

// Looks for |key| in |map|, returning the associated value if it is present, or
// a nullptr if not.
//
// The variant types are mapped with Dart types in following ways:
// std::monostate       -> null
// bool                 -> bool
// int32_t              -> int
// int64_t              -> int
// double               -> double
// std::string          -> String
// std::vector<uint8_t> -> Uint8List
// std::vector<int32_t> -> Int32List
// std::vector<int64_t> -> Int64List
// std::vector<float>   -> Float32List
// std::vector<double>  -> Float64List
// EncodableList        -> List
// EncodableMap         -> Map
const EncodableValue* ValueOrNull(const EncodableMap& map, const char* key) {
  auto it = map.find(EncodableValue(key));
  if (it == map.end()) {
    return nullptr;
  }
  return &(it->second);
}

// Converts a std::string to std::wstring
auto TO_WIDESTRING = [](std::string string) -> std::wstring {
  if (string.empty()) {
    return std::wstring();
  }
  int32_t target_length =
    ::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, string.data(),
      static_cast<int32_t>(string.length()), nullptr, 0);
  if (target_length == 0) {
    return std::wstring();
  }
  std::wstring utf16_string;
  utf16_string.resize(target_length);
  int32_t converted_length =
    ::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, string.data(),
      static_cast<int32_t>(string.length()),
      utf16_string.data(), target_length);
  if (converted_length == 0) {
    return std::wstring();
  }
  return utf16_string;
};


class JustAudioEventSink {
public:
  // Prevent copying.
  JustAudioEventSink(JustAudioEventSink const&) = delete;
  JustAudioEventSink& operator=(JustAudioEventSink const&) = delete;

  JustAudioEventSink(flutter::BinaryMessenger* messenger, const std::string& id) {
    event_channel_ =
      std::make_unique<flutter::EventChannel<flutter::EncodableValue>>(messenger, id, &flutter::StandardMethodCodec::GetInstance());

    auto event_handler = std::make_unique<flutter::StreamHandlerFunctions<>>(
      [self = this](const EncodableValue* arguments, std::unique_ptr<flutter::EventSink<>>&& events) -> std::unique_ptr<flutter::StreamHandlerError<>> {
      self->sink = std::move(events);
      return nullptr;
    }, [self = this](const EncodableValue* arguments) -> std::unique_ptr<flutter::StreamHandlerError<>> {
      self->sink.reset();
      return nullptr;
    });

    event_channel_->SetStreamHandler(std::move(event_handler));
  }

  void Detach() {
    event_channel_->SetStreamHandler(nullptr);
  }

  void Success(const EncodableValue& event) {
    if (sink) {
      sink->Success(event);
    }
  }

  void Error(const std::string& error_code,
    const std::string& error_message) {
    if (sink) {
      sink->Error(error_code, error_message);
    }
  }
private:
  std::unique_ptr<flutter::EventChannel<flutter::EncodableValue>> event_channel_;
  std::unique_ptr<flutter::EventSink<>> sink = nullptr;
};

class AudioPlayer : public std::enable_shared_from_this<AudioPlayer> {
private:
  bool disposed_ = false;
  using FileSources = std::map<std::string, MediaSource>;
  using LoadReply = std::shared_ptr<flutter::MethodResult<EncodableValue>>;
  std::shared_ptr<PlatformDispatcher> dispatcher_;
  flutter::BinaryMessenger* messenger_;
  mutable std::shared_ptr<mesting::PcmMediaSource> pcm_source_;
  uint64_t load_generation_ = 0;
  bool play_requested_ = false;
  bool opening_source_ = false;
  bool waiting_for_playback_ = false;

  static void CollectLocalFiles(const EncodableMap& source, FileSources& files) {
    const auto* uri = std::get_if<std::string>(ValueOrNull(source, "uri"));
    if (uri && uri->rfind("file:", 0) == 0) files.emplace(*uri, nullptr);
    if (const auto* child = std::get_if<EncodableMap>(ValueOrNull(source, "child"))) {
      CollectLocalFiles(*child, files);
    }
    if (const auto* children = std::get_if<flutter::EncodableList>(ValueOrNull(source, "children"))) {
      for (const auto& entry : *children) {
        if (const auto* child = std::get_if<EncodableMap>(&entry)) CollectLocalFiles(*child, files);
      }
    }
  }

  // MediaSource::CreateFromUri can misinterpret an escaped local file path
  // containing # or non-ASCII characters. Open the real file on a worker and
  // give Media Foundation a storage object on the platform thread.
  static winrt::fire_and_forget OpenFileSources(
      std::weak_ptr<AudioPlayer> weak, std::shared_ptr<PlatformDispatcher> dispatcher,
      uint64_t generation, EncodableMap source, FileSources files,
      int64_t position, int index, LoadReply reply) {
    co_await winrt::resume_background();
    try {
      for (auto& [id, media] : files) {
        const auto path = winrt::to_hstring(WindowsPathFromFileUri(id));
        const auto file = co_await winrt::Windows::Storage::StorageFile::GetFileFromPathAsync(path);
        media = MediaSource::CreateFromStorageFile(file);
      }
      dispatcher->Post([weak, generation, source = std::move(source),
                        files = std::move(files), position, index, reply] {
        auto player = weak.lock();
        if (!player || player->disposed_ || generation != player->load_generation_) {
          reply->Error("load_cancelled", "The selected audio file changed");
          return;
        }
        player->FinishLoad(source, files, position, index, reply);
      });
    } catch (const winrt::hresult_error&) {
      dispatcher->Post([reply] {
        reply->Error("load_error", "Could not open the local audio file");
      });
    } catch (const std::exception&) {
      dispatcher->Post([reply] {
        reply->Error("load_error", "Could not prepare the local audio file");
      });
    }
  }

  void FinishLoad(const EncodableMap& source, const FileSources& files,
                  int64_t position, int index, const LoadReply& reply) {
    try {
      loadSource(source, files);
      if (index > 0) seekToItem(static_cast<uint32_t>(index));
      if (position > 0) seekToPosition(position);
      if (!mediaPlayer.Source()) opening_source_ = false;
      broadcastState();
      reply->Success(EncodableMap());
    } catch (const winrt::hresult_error& error) {
      opening_source_ = false;
      reply->Error("load_error", winrt::to_string(error.message()));
    } catch (const std::exception& error) {
      opening_source_ = false;
      reply->Error("load_error", error.what());
    }
  }

public:
  void Dispose(std::function<void()> complete = {}, bool engine_alive = true) {
    if (disposed_) {
      if (complete) complete();
      return;
    }
    disposed_ = true;
    cancelPcmSource();
    // Flutter detaches the messenger from the engine before destroying the
    // plugin registrar. Channel unregister calls require a live engine.
    if (engine_alive) {
      if (player_channel_) player_channel_->SetMethodCallHandler(nullptr);
      if (event_sink_) event_sink_->Detach();
      if (data_sink_) data_sink_->Detach();
    }
    player_channel_.reset();
    event_sink_.reset();
    data_sink_.reset();
    // Closing a WinRT deck can wait for codecs, network reads and audio
    // callbacks. Weak event handlers stop publishing at disposal, then the
    // MTA worker can close it without blocking the window.
    CloseRetiredPlayer(std::exchange(mediaPlayer, nullptr),
                       std::exchange(mediaPlaybackList, nullptr), dispatcher_,
                       std::move(complete));
  }

private:
  static winrt::fire_and_forget CloseRetiredPlayer(
      Playback::MediaPlayer player, Playback::MediaPlaybackList list,
      std::shared_ptr<PlatformDispatcher> dispatcher,
      std::function<void()> complete) {
    co_await winrt::resume_background();
    try {
      player.Close();
    } catch (const winrt::hresult_error& error) {
      std::cerr << "[just_audio_windows] Close error: "
                << winrt::to_string(error.message()) << std::endl;
    }
    player = nullptr;
    list = nullptr;
    if (complete && dispatcher) dispatcher->Post(std::move(complete));
  }
public:
  std::string id;
  Playback::MediaPlayer mediaPlayer{};
  Playback::MediaPlaybackList mediaPlaybackList{};

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> player_channel_;
  std::unique_ptr<JustAudioEventSink> event_sink_ = nullptr;
  std::unique_ptr<JustAudioEventSink> data_sink_ = nullptr;

public:
  AudioPlayer(std::string idx, flutter::BinaryMessenger* messenger)
      : messenger_(messenger) {
    id = idx;

    // Attach once per deck so playback, prefetch and crossfade share the preset.
    // Hosts without this optional WinRT component retain ordinary playback.
    try {
      // A non-null configuration can fault in Windows.Media.
      mediaPlayer.AddAudioEffect(L"Mesting.Audio.DesktopSoundEffect", true, nullptr);
    } catch (const winrt::hresult_error&) {
    }

  }

  void BindEvents(std::shared_ptr<PlatformDispatcher> dispatcher) {
    dispatcher_ = dispatcher;
    player_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
        messenger_, "com.ryanheise.just_audio.methods." + id,
        &flutter::StandardMethodCodec::GetInstance()
        );

    player_channel_->SetMethodCallHandler(
      [player = this](const auto& call, auto result) {
      // WinRT errors are returned to Dart rather than escaping a window callback.
      try {
        player->HandleMethodCall(call, result);
      } catch (const winrt::hresult_error& error) {
        if (result) result->Error("audio_error", winrt::to_string(error.message()));
      } catch (const std::exception& error) {
        if (result) result->Error("audio_error", error.what());
      }
    });

    event_sink_ = std::make_unique<JustAudioEventSink>(messenger_, "com.ryanheise.just_audio.events." + id);
    data_sink_ = std::make_unique<JustAudioEventSink>(messenger_, "com.ryanheise.just_audio.data." + id);
    // Queued events can outlive a deck. Only promote its weak reference on
    // the platform thread, where disposal and channel calls are serialized.
    const auto post = [weak = weak_from_this(), dispatcher](auto action) {
      dispatcher->Post([weak, action = std::move(action)] {
        if (auto player = weak.lock(); player && !player->disposed_) action(*player);
      });
    };
    const auto state_changed = [post](auto, const auto&) {
      post([](AudioPlayer& player) { player.broadcastState(); });
    };
    mediaPlayer.PlaybackSession().PlaybackStateChanged(state_changed);
    mediaPlayer.MediaOpened([post](const auto&, const auto&) {
      post([](AudioPlayer& player) { player.broadcastState(); });
    });
    mediaPlayer.MediaFailed([post](auto, const Playback::MediaPlayerFailedEventArgs& args) -> void {
      std::string errorMessage = winrt::to_string(args.ErrorMessage());

      std::cerr << "[just_audio_windows] Media error: " << errorMessage << std::endl;

      auto code = "unknown";

      switch (args.Error()) {
      case Playback::MediaPlayerError::Unknown:
        break;
      case Playback::MediaPlayerError::Aborted:
        code = "aborted";
        break;
      case Playback::MediaPlayerError::NetworkError:
        code = "networkError";
        break;
      case Playback::MediaPlayerError::DecodingError:
        code = "decodingError";
        break;
      case Playback::MediaPlayerError::SourceNotSupported:
        code = "sourceNotSupported";
        break;
      }

      post([code, errorMessage](AudioPlayer& player) {
        player.opening_source_ = false;
        player.waiting_for_playback_ = false;
        player.play_requested_ = false;
        if (player.event_sink_) player.event_sink_->Error(code, errorMessage);
      });
    });

    mediaPlaybackList.MaxPlayedItemsToKeepOpen(2);
    mediaPlaybackList.CurrentItemChanged(state_changed);
    mediaPlaybackList.ItemFailed([post](auto, const Playback::MediaPlaybackItemFailedEventArgs& args) -> void {
      auto error = winrt::hresult_error(args.Error().ExtendedError());

      auto message = winrt::to_string(error.message());

      std::cerr << "[just_audio_windows] Item error: " << message << std::endl;

      auto code = "unknown";

      switch (args.Error().ErrorCode()) {
      case Playback::MediaPlaybackItemErrorCode::Aborted:
        code = "aborted";
        break;
      case Playback::MediaPlaybackItemErrorCode::NetworkError:
        code = "networkError";
        break;
      case Playback::MediaPlaybackItemErrorCode::DecodeError:
        code = "decodeError";
        break;
      case Playback::MediaPlaybackItemErrorCode::SourceNotSupportedError:
        code = "sourceNotSupportedError";
        break;
      case Playback::MediaPlaybackItemErrorCode::EncryptionError:
        code = "encryptionError";
        break;
      }

      post([code, message](AudioPlayer& player) {
        if (player.event_sink_) player.event_sink_->Error(code, message);
      });
    });
  }

  ~AudioPlayer() {
    Dispose({}, false);
  }

  bool HasPlayerId(std::string playerId) {
    return id == playerId;
  }

  void SetOutput(const winrt::Windows::Devices::Enumeration::DeviceInformation& device) {
    if (!disposed_) mediaPlayer.AudioDevice(device);
  }

  void HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& method_call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>& result
  ) {
    const auto* args = std::get_if<flutter::EncodableMap>(method_call.arguments());

    std::cerr << "[just_audio_windows] Called " << method_call.method_name() << std::endl;

    if (method_call.method_name().compare("load") == 0) {
      if (!args) return result->Error("load_error", "audioSource is missing");
      const auto* audioSourceData = std::get_if<flutter::EncodableMap>(ValueOrNull(*args, "audioSource"));
      if (!audioSourceData) return result->Error("load_error", "audioSource is missing");
      const auto* initialPosition = ValueOrNull(*args, "initialPosition");
      const auto* initialIndex = std::get_if<int>(ValueOrNull(*args, "initialIndex"));
      const auto position = initialPosition &&
              (std::holds_alternative<int32_t>(*initialPosition) ||
               std::holds_alternative<int64_t>(*initialPosition))
          ? initialPosition->LongValue() : -1;
      const auto index = initialIndex ? *initialIndex : -1;
      const auto generation = ++load_generation_;
      FileSources files;
      CollectLocalFiles(*audioSourceData, files);
      opening_source_ = true;
      LoadReply reply(std::move(result));
      if (files.empty()) {
        FinishLoad(*audioSourceData, files, position, index, reply);
      } else {
        OpenFileSources(weak_from_this(), dispatcher_, generation,
                        *audioSourceData, std::move(files), position, index, reply);
      }
    } else if (method_call.method_name().compare("play") == 0) {
      if (!disposed_) {
        const auto session = mediaPlayer.PlaybackSession();
        waiting_for_playback_ =
            session.PlaybackState() != Playback::MediaPlaybackState::Playing;
        play_requested_ = true;
        broadcastState();
        try {
          mediaPlayer.Play();
        } catch (...) {
          play_requested_ = false;
          waiting_for_playback_ = false;
          broadcastState();
          throw;
        }
      }
      result->Success(flutter::EncodableMap());
    } else if (method_call.method_name().compare("pause") == 0) {
      if (!disposed_) {
        play_requested_ = false;
        waiting_for_playback_ = false;
        mediaPlayer.Pause();
        broadcastState();
      }
      result->Success(flutter::EncodableMap());
    } else if (method_call.method_name() == "mestingWindowsCancelPcm") {
      cancelPcmSource();
      result->Success();
    } else if (method_call.method_name() == "mestingWindowsPlayingPosition" ||
               method_call.method_name() == "mestingWindowsPausedPosition") {
      try {
        const auto session = mediaPlayer.PlaybackSession();
        const bool paused = method_call.method_name() == "mestingWindowsPausedPosition";
        const auto state = session.PlaybackState();
        const bool ready = paused
            ? state == Playback::MediaPlaybackState::Paused &&
                session.CanSeek() && session.NaturalDuration().count() > 0
            : state == Playback::MediaPlaybackState::Playing;
        if (!disposed_ && ready) {
          result->Success(EncodableValue(static_cast<int64_t>(session.Position().count() / 10)));
        } else {
          result->Success();
        }
      } catch (const winrt::hresult_error&) {
        result->Success();
      }
    } else if (method_call.method_name().compare("setVolume") == 0) {
      const auto* volume = std::get_if<double>(ValueOrNull(*args, "volume"));
      if (!volume) {
        return result->Error("volume_error", "volume argument missing");
      }
      float volumeFloat = (float)*volume;
      if (!disposed_) {
        mediaPlayer.Volume(volumeFloat);
      }
      result->Success(flutter::EncodableMap());
    } else if (method_call.method_name().compare("setSpeed") == 0) {
      const auto* speed = std::get_if<double>(ValueOrNull(*args, "speed"));
      if (!speed) {
        return result->Error("speed_error", "speed argument missing");
      }
      float speedFloat = (float)*speed;
      if (!disposed_) {
        mediaPlayer.PlaybackRate(speedFloat);
      }
      result->Success(flutter::EncodableMap());
    } else if (method_call.method_name().compare("setPitch") == 0) {
      result->Success(flutter::EncodableMap());
    } else if (method_call.method_name().compare("setSkipSilence") == 0) {
      result->Success(flutter::EncodableMap());
    } else if (method_call.method_name().compare("setLoopMode") == 0) {
      const auto* loopModePtr = std::get_if<int32_t>(ValueOrNull(*args, "loopMode"));
      if (loopModePtr == nullptr) {
        return result->Error("loopMode_error", "loopMode argument missing");
      }

      if (!disposed_) {
        switch (*loopModePtr) {
        case 0: // off
          mediaPlayer.IsLoopingEnabled(false);
          mediaPlaybackList.AutoRepeatEnabled(false);
          break;
        case 1: // one
          mediaPlayer.IsLoopingEnabled(true);
          mediaPlaybackList.AutoRepeatEnabled(false);
          break;
        case 2: // all
          mediaPlayer.IsLoopingEnabled(false);
          mediaPlaybackList.AutoRepeatEnabled(true);
          break;
        default:
          return result->Error("loopMode_error", "loopMode is invalid");
        }
      }  
      result->Success(flutter::EncodableMap());
    } else if (method_call.method_name().compare("setShuffleMode") == 0) {
      const auto* shuffleModePtr = std::get_if<int32_t>(ValueOrNull(*args, "shuffleMode"));
      if (shuffleModePtr == nullptr) {
        return result->Error("shuffleMode_error", "shuffleMode argument missing");
      }

      switch (*shuffleModePtr) {
      case 0: // none
        mediaPlaybackList.ShuffleEnabled(false);
        break;
      case 1: // all
        mediaPlaybackList.ShuffleEnabled(true);
        break;
      default:
        return result->Error("shuffleMode_error", "shuffleMode is invalid");
      }

      result->Success(flutter::EncodableMap());
    } else if (method_call.method_name().compare("setShuffleOrder") == 0) {
      const auto* source = std::get_if<flutter::EncodableMap>(ValueOrNull(*args, "audioSource"));

      setShuffleOrder(*source);

      result->Success(flutter::EncodableMap());
    } else if (method_call.method_name().compare("setAutomaticallyWaitsToMinimizeStalling") == 0) {
      result->Success(flutter::EncodableMap());
    } else if (method_call.method_name().compare("setCanUseNetworkResourcesForLiveStreamingWhilePaused") == 0) {
      result->Success(flutter::EncodableMap());
    } else if (method_call.method_name().compare("setPreferredPeakBitRate") == 0) {
      result->Success(flutter::EncodableMap());
    } else if (method_call.method_name().compare("seek") == 0) {
      const auto* index = std::get_if<int>(ValueOrNull(*args, "index"));
      if (index != nullptr) {
        seekToItem((uint32_t)*index);
      }

      const auto* position = ValueOrNull(*args, "position");

      if (position != nullptr && !position->IsNull()) {
        seekToPosition((*position).LongValue());
      }
      
      result->Success(flutter::EncodableMap());
    } else if (method_call.method_name().compare("concatenatingInsertAll") == 0) {
      const auto* index = std::get_if<int>(ValueOrNull(*args, "index"));
      const auto* children = std::get_if<flutter::EncodableList>(ValueOrNull(*args, "children"));

      auto items = mediaPlaybackList.Items();

      int currentIndex = *index;
      for (auto& child : *children) {
        const auto* childMap = std::get_if<flutter::EncodableMap>(&child);
        auto mediaSource = createMediaPlaybackItem(*childMap);
        auto item = Playback::MediaPlaybackItem(mediaSource);

        items.InsertAt(currentIndex, item);
        currentIndex++;
      }

      result->Success(flutter::EncodableMap());
    } else if (method_call.method_name().compare("concatenatingRemoveRange") == 0) {
      const auto* start = std::get_if<int>(ValueOrNull(*args, "startIndex"));
      const auto* end = std::get_if<int>(ValueOrNull(*args, "endIndex")); // Does not include this item

      int startIndex = *start;
      int endIndex = *end;

      auto items = mediaPlaybackList.Items();
      auto size = (int) items.Size();

      if (endIndex > startIndex && startIndex >= 0 && endIndex <= size) {
        int count = endIndex - startIndex;

        for (int i = 0; i < count; i++) {
          // The item to remove should always be located at `startIndex`.
          items.RemoveAt(startIndex);
        }
        return result->Success(flutter::EncodableMap());
      } else {
        return result->Error("concatenatingRemoveRange_error", "invalid range");
      }
    } else if (method_call.method_name().compare("concatenatingMove") == 0) {
      const auto* from = std::get_if<int>(ValueOrNull(*args, "currentIndex"));
      const auto* to = std::get_if<int>(ValueOrNull(*args, "newIndex"));

      auto items = mediaPlaybackList.Items();
      auto size = (int) items.Size();

      int currentIndex = *from;
      int newIndex = *to;

      auto item = items.GetAt(currentIndex);

      if (currentIndex >= size || newIndex > size) {
        return result->Error("concatenatingMove_error", "index out of bounds");
      }

      items.RemoveAt(currentIndex);
      items.InsertAt(newIndex, item);
      // Do nothing if the two equals
      result->Success(flutter::EncodableMap());
    } else if (method_call.method_name().compare("setAndroidAudioAttributes") == 0) {
      result->Success(flutter::EncodableMap());
    } else if (method_call.method_name().compare("audioEffectSetEnabled") == 0) {
      result->Success(flutter::EncodableMap());
    } else if (method_call.method_name().compare("androidLoudnessEnhancerSetTargetGain") == 0) {
      result->Success(flutter::EncodableMap());
    } else if (method_call.method_name().compare("androidEqualizerGetParameters") == 0) {
      result->Success(flutter::EncodableMap());
    } else if (method_call.method_name().compare("androidEqualizerBandSetGain") == 0) {
      result->Success(flutter::EncodableMap());
    } else if (method_call.method_name().compare("dispose") == 0) {
      auto reply = std::shared_ptr<flutter::MethodResult<EncodableValue>>(std::move(result));
      Dispose([reply] { reply->Success(flutter::EncodableMap()); });
    } else {
      result->NotImplemented();
    }
  }

  void loadSource(const flutter::EncodableMap& source, const FileSources& files) const& {
    if(disposed_) return;
    cancelPcmSource();
    auto items = mediaPlaybackList.Items();
    items.Clear(); // Always clear the list since we are resetting

    const std::string* type = std::get_if<std::string>(ValueOrNull(source, "type"));

    if (type->compare("concatenating") == 0) {
      const auto* children = std::get_if<flutter::EncodableList>(ValueOrNull(source, "children"));

      for (auto& child : *children) {
        const auto* childMap = std::get_if<flutter::EncodableMap>(&child);
        auto item = createMediaPlaybackItem(*childMap, files);
        items.Append(item);
      }

      if (items.Size() == 0) {
        mediaPlayer.Source(nullptr);
      } else {
        mediaPlayer.Source(mediaPlaybackList.as<Playback::IMediaPlaybackSource>());
      }
    } else {
      mediaPlayer.Source(createMediaPlaybackItem(source, files).as<Playback::IMediaPlaybackSource>());
    }
  }

  /**
  * Creates a single MediaPlaybackItem, which can be used directly or inside a list.
  */
  Playback::MediaPlaybackItem createMediaPlaybackItem(
      const flutter::EncodableMap& source, const FileSources& files = {}) const& {
    const std::string* type = std::get_if<std::string>(ValueOrNull(source, "type"));

    if (type->compare("clipping") == 0) {
      const auto* child = std::get_if<flutter::EncodableMap>(ValueOrNull(source, "child"));
      auto childSource = createMediaSource(*child, files);

      const auto* startUs = std::get_if<int32_t>(ValueOrNull(*child, "start"));
      const auto* endUs = std::get_if<int32_t>(ValueOrNull(*child, "end"));

      auto start = 0; // Default to 0
      if (startUs != nullptr) {
        start = *startUs;
      }

      if (endUs != nullptr) {
        // We have a duration limit
        auto duration = *endUs - start;

        return Playback::MediaPlaybackItem(
          childSource,
          TimeSpan(std::chrono::microseconds(start)),
          TimeSpan(std::chrono::microseconds(duration))
        );
      } else {
        return Playback::MediaPlaybackItem(
          childSource,
          TimeSpan(std::chrono::microseconds(start))
        );
      }
    } else {
      return Playback::MediaPlaybackItem(createMediaSource(source, files));
    }
  }

  /**
  * Creates a single MediaSource.
  */
  MediaSource createMediaSource(const flutter::EncodableMap& source,
                                             const FileSources& files) const {
      const std::string* type = std::get_if<std::string>(ValueOrNull(source, "type"));
      if (type->compare("progressive") == 0 || type->compare("dash") == 0 || type->compare("hls") == 0) {
          const auto* uri = std::get_if<std::string>(ValueOrNull(source, "uri"));
          if (uri && uri->starts_with("mest-pcm://")) {
              return createPcmMediaSource(*uri);
          }
          if (const auto local = files.find(*uri); local != files.end()) {
              return local->second;
          }
          return MediaSource::CreateFromUri(
              Uri(TO_WIDESTRING(EncodeSpacesInUri(*uri)))
          );
      }
      else {
          throw std::invalid_argument("Source is unsupported or can not be nested: " + *type);
      }
  }

  MediaSource createPcmMediaSource(const std::string& value) const {
    const auto uri = Uri(TO_WIDESTRING(value));
    const auto endpoint = winrt::to_string(uri.Host());
    if (endpoint.size() != 32 || endpoint.find_first_not_of("0123456789abcdef") != std::string::npos) {
      throw std::invalid_argument("Invalid native PCM endpoint");
    }
    const auto fields = uri.QueryParsed();
    const auto rate = std::stoll(winrt::to_string(fields.GetFirstValueByName(L"rate")));
    const auto frames = std::stoll(winrt::to_string(fields.GetFirstValueByName(L"frames")));
    const auto first = std::stoll(winrt::to_string(fields.GetFirstValueByName(L"first")));
    if (rate < 8000 || rate > 192000 || frames <= 0 || frames > 180000000 || first < 0 || first >= frames) {
      throw std::invalid_argument("Invalid native PCM format or position");
    }
    pcm_source_ = std::make_shared<mesting::PcmMediaSource>(
        messenger_, dispatcher_, endpoint, rate, frames, first);
    return pcm_source_->Create();
  }

  void cancelPcmSource() const {
    if (auto retired = std::exchange(pcm_source_, nullptr)) retired->Cancel();
  }


  void broadcastState() {
    try {
      broadcastPlaybackEvent();
    } catch (winrt::hresult_error const& ex) {
      std::cerr << "[just_audio_windows] Broadcast event error: " << winrt::to_string(ex.message()) << std::endl;
    }

    try {
      broadcastDataEvent();
    } catch (winrt::hresult_error const& ex) {
      std::cerr << "[just_audio_windows] Broadcast data error: " << winrt::to_string(ex.message()) << std::endl;
    }
  }

  void broadcastPlaybackEvent() {
    if(disposed_) return;
    auto session = mediaPlayer.PlaybackSession();

    auto eventData = flutter::EncodableMap();

    auto duration = TO_MICROSECONDS(session.NaturalDuration());

    auto now = std::chrono::system_clock::now();

    // Try to get the buffering progress or use 1 if an error occurs
    double bufferingProgress;
    try
    {
      bufferingProgress = session.BufferingProgress();
    }
    catch (...)
    {
      // If an error occurs, log it and use 1 as the buffering progress
      std::cerr << "[just_audio_windows]: Broadcast playback event error: Error accessing BufferingProgress. Using default value of 1." << std::endl;
      bufferingProgress = 1;
    }

    const auto state = session.PlaybackState();
    const auto processing = processingState(state);
    if (processing >= 2) opening_source_ = false;
    if (state == Playback::MediaPlaybackState::Playing) waiting_for_playback_ = false;
    // While the render session is opening, Dart must not extrapolate time
    // from a paused (ready) position or a closed source's previous position.
    eventData[flutter::EncodableValue("processingState")] =
        flutter::EncodableValue(opening_source_ && processing < 2 ? 1
                               : waiting_for_playback_ && processing == 3 ? 2
                               : processing);
    eventData[flutter::EncodableValue("updatePosition")] = flutter::EncodableValue(TO_MICROSECONDS(session.Position())); //int
    eventData[flutter::EncodableValue("updateTime")] = flutter::EncodableValue(TO_MILLISECONDS(now.time_since_epoch())); //int
    eventData[flutter::EncodableValue("bufferedPosition")] = flutter::EncodableValue((int64_t)(duration * bufferingProgress)); //int
    if (duration > 0) {
      eventData[flutter::EncodableValue("duration")] = flutter::EncodableValue(duration);
    }

    if (mediaPlaybackList.Items().Size() > 0) {
      int64_t currentIndex = mediaPlaybackList.CurrentItemIndex();
      if (currentIndex != 4294967295) { // UINT32_MAX - 1
        eventData[flutter::EncodableValue("currentIndex")] = flutter::EncodableValue(currentIndex); //int
      }
    } else {
      eventData[flutter::EncodableValue("currentIndex")] = flutter::EncodableValue(0); //int
    }

    event_sink_->Success(eventData);
  }

  int processingState(Playback::MediaPlaybackState state) {
    if(disposed_) return 0;
    auto session = mediaPlayer.PlaybackSession();

    if (state == Playback::MediaPlaybackState::None) {
      return 0; //idle
    } else if (state == Playback::MediaPlaybackState::Opening) {
      return 1; //loading
    } else if (state == Playback::MediaPlaybackState::Buffering) {
      return 2;//buffering
    } else if (session.NaturalDuration().count() > 0 &&
               session.Position() >= session.NaturalDuration()) {
      return 4; //completed
    }
    return 3; //ready
  }

  void broadcastDataEvent() {
    if(disposed_) return;
    auto session = mediaPlayer.PlaybackSession();
    auto eventData = flutter::EncodableMap();

    // Just_audio separates the user's play intent from decoder readiness.
    // Keep the play intent through loading, buffering, and queue completion.
    eventData[flutter::EncodableValue("playing")] =
        flutter::EncodableValue(play_requested_);
    eventData[flutter::EncodableValue("volume")] = flutter::EncodableValue(mediaPlayer.Volume());
    eventData[flutter::EncodableValue("speed")] = flutter::EncodableValue(session.PlaybackRate());
    eventData[flutter::EncodableValue("loopMode")] = flutter::EncodableValue(getLoopMode());
    eventData[flutter::EncodableValue("shuffleMode")] = flutter::EncodableValue(getShuffleMode());

    data_sink_->Success(eventData);
  }

  int getLoopMode() {
    if (mediaPlayer.IsLoopingEnabled()) {
      // one
      return 1;
    } else if (mediaPlaybackList.AutoRepeatEnabled()) {
      // all
      return 2;
    } else {
      // pff
      return 0;
    }
  }

  int getShuffleMode() {
    // TODO(bdlukaa): playlists
    return 0;
  }

  flutter::EncodableMap collectIcyMetadata() {
    auto icyData = flutter::EncodableMap();

    // TODO: Icy Metadata
    // mediaPlayer.PlaybackMediaMarkers();

    return icyData;
  }

  /// Transforms a num into positive, if negative
  int negativeToPositive(int num) {
    if (num < 0) { return num * (-1); }
    return num;
  }

  void seekToItem(uint32_t index) {
    if (index >= mediaPlaybackList.Items().Size()) {
      return;
    }

    try {
      mediaPlaybackList.MoveTo(index);
    } catch (winrt::hresult_error const& ex) {
      std::cerr << "[just_audio_windows] Failed to seek to item: " << winrt::to_string(ex.message()) << std::endl;
    }

    broadcastState();
  }

  void seekToPosition(int64_t microseconds) {
    if(disposed_) return;
    mediaPlayer.Position(TimeSpan(std::chrono::microseconds(microseconds)));

    broadcastState();
  }

  void setShuffleOrder(const flutter::EncodableMap& source) {
    const std::string* type = std::get_if<std::string>(ValueOrNull(source, "type"));
    // const std::string* id = std::get_if<std::string>(ValueOrNull(source, "id"));

    if (type->compare("concatenating") == 0) {
      const auto* shuffleOrder = std::get_if<flutter::EncodableList>(ValueOrNull(source, "shuffleOrder"));

      // A copy of mediaPlaybackList.Items()
      std::vector<Playback::MediaPlaybackItem> itemsCopy {};
      for (auto item : mediaPlaybackList.Items()) {
        itemsCopy.push_back(item);
      }

      // then we apply the suffling to itemsCopy
      for (int i = 0; i < ((int) shuffleOrder->size()); i++) {
        auto item = itemsCopy.at(i);

        auto insertAt = (*shuffleOrder).at(i).LongValue();

        // delete the item at i
        itemsCopy.erase(itemsCopy.begin() + i);
        itemsCopy.insert(itemsCopy.begin() + insertAt, item);
      }

      // and finnaly provide it to the player list
      mediaPlaybackList.SetShuffledItems(itemsCopy);

      itemsCopy.clear();
      itemsCopy.shrink_to_fit();

      const auto* children = std::get_if<flutter::EncodableList>(ValueOrNull(source, "children"));
      for (auto child : *children) {
        setShuffleOrder(std::get<flutter::EncodableMap>(child));
      }
    } else if (type->compare("looping") == 0) {
      const flutter::EncodableMap* child = std::get_if<flutter::EncodableMap>(ValueOrNull(source, "child"));
      setShuffleOrder(*child);
    } else {
      // can not shuffle a single-audio media source
    }
  }

};
