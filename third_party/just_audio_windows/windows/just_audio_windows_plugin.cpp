#pragma comment(lib, "windowsapp")

#include "include/just_audio_windows/just_audio_windows_plugin.h"

// This must be included before many other Windows headers.
#include <windows.h>

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <cwctype>
#include <mmdeviceapi.h>
#include <map>
#include <memory>
#include <sstream>
#include <winrt/Windows.Devices.Enumeration.h>
#include <winrt/Windows.Media.Devices.h>

#include "player.hpp"

using flutter::EncodableMap;
using flutter::EncodableValue;
using winrt::Windows::Devices::Enumeration::DeviceInformation;
using winrt::Windows::Devices::Enumeration::DeviceInformationCollection;
using winrt::Windows::Media::Devices::AudioDeviceRole;
using winrt::Windows::Media::Devices::MediaDevice;

namespace {

constexpr wchar_t kEndpointFormFactor[] = L"{1DA5D803-D492-4EDD-8C23-E0C0FFEE7F0E} 0";

const char* EndpointKind(const DeviceInformation& device) {
  auto name = std::wstring(device.Name());
  std::transform(name.begin(), name.end(), name.begin(), [](wchar_t ch) {
    return static_cast<wchar_t>(std::towlower(ch));
  });
  // Windows reports the same form factor for in-ear and over-ear headphones.
  if (name.find(L"airpods") != name.npos && name.find(L"max") == name.npos)
    return "earphones";
  if (name.find(L"earbuds") != name.npos || name.find(L"ear buds") != name.npos ||
      name.find(L"入耳") != name.npos)
    return "earphones";
  auto properties = device.Properties();
  if (properties.HasKey(kEndpointFormFactor)) {
    const auto factor = winrt::unbox_value_or<uint32_t>(
        properties.Lookup(kEndpointFormFactor), UnknownFormFactor);
    switch (factor) {
      case Headset:
      case Headphones:
        return "headphones";
      case DigitalAudioDisplayDevice:
        return "display";
      case RemoteNetworkDevice:
        return "remote";
    }
  }
  // Some Bluetooth and virtual drivers omit the form-factor property.
  if (name.find(L"headphone") != name.npos || name.find(L"headset") != name.npos ||
      name.find(L"耳机") != name.npos || name.find(L"wh-ch") != name.npos)
    return "headphones";
  if (name.find(L"hdmi") != name.npos || name.find(L"display audio") != name.npos)
    return "display";
  return "speaker";
}

class JustAudioWindowsPlugin : public flutter::Plugin {
 public:
  static void RegisterWithRegistrar(flutter::PluginRegistrarWindows *registrar);

  explicit JustAudioWindowsPlugin(flutter::BinaryMessenger* messenger);

  virtual ~JustAudioWindowsPlugin();

 private:
  // Called when a method is called on this plugin's channel from Dart.
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue> &method_call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result,
      flutter::BinaryMessenger* messenger);
  using InitReply = std::shared_ptr<flutter::MethodResult<EncodableValue>>;
  winrt::fire_and_forget InitializePlayer(
      std::string id, flutter::BinaryMessenger* messenger, InitReply reply);
  void DisposePlayerByPlayerId(const std::string& id,
                               std::function<void()> complete);
  void HandleOutput(
      const flutter::MethodCall<EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<EncodableValue>> result);
  EncodableMap OutputSnapshot(const DeviceInformationCollection& devices);
  void ApplyOutput(const DeviceInformation& device);
  std::unique_ptr<flutter::MethodChannel<EncodableValue>> output_channel_;
  std::shared_ptr<PlatformDispatcher> dispatcher_ =
      std::make_shared<PlatformDispatcher>();
  std::vector<std::shared_ptr<AudioPlayer>> players_;
  std::map<std::string, InitReply> pending_players_;
  DeviceInformation output_{nullptr};
};

// static
void JustAudioWindowsPlugin::RegisterWithRegistrar(
    flutter::PluginRegistrarWindows *registrar) {
  auto channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          registrar->messenger(), "com.ryanheise.just_audio.methods",
          &flutter::StandardMethodCodec::GetInstance());

  auto plugin = std::make_unique<JustAudioWindowsPlugin>(registrar->messenger());

  channel->SetMethodCallHandler(
      [plugin_pointer = plugin.get(), messenger_pointer = registrar->messenger()](const auto &call, auto result) {
        plugin_pointer->HandleMethodCall(call, std::move(result), std::move(messenger_pointer));
      });

  registrar->AddPlugin(std::move(plugin));
}

JustAudioWindowsPlugin::JustAudioWindowsPlugin(flutter::BinaryMessenger* messenger) {
  output_channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "com.mesting.music/audio_output",
      &flutter::StandardMethodCodec::GetInstance());
  output_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    HandleOutput(call, std::move(result));
  });
}

JustAudioWindowsPlugin::~JustAudioWindowsPlugin() {
  // The embedder has already disconnected the engine's messenger here.
  dispatcher_->Close();
  for (const auto& player : players_) player->Dispose({}, false);
  players_.clear();
}

void JustAudioWindowsPlugin::ApplyOutput(const DeviceInformation& device) {
  // Roll the decks already updated back if a device disconnects mid-switch.
  size_t updated = 0;
  try {
    for (const auto& player : players_) {
      player->SetOutput(device);
      ++updated;
    }
  } catch (const winrt::hresult_error&) {
    while (updated > 0) {
      try {
        players_[--updated]->SetOutput(output_);
      } catch (const winrt::hresult_error&) {
      }
    }
    throw;
  }
  output_ = device;
}

EncodableMap JustAudioWindowsPlugin::OutputSnapshot(
    const DeviceInformationCollection& devices) {
  constexpr char kDefault[] = "system-default";
  const auto default_id = MediaDevice::GetDefaultAudioRenderId(AudioDeviceRole::Default);
  std::string selected = kDefault;
  std::string name = "系统默认设备";
  bool found = !output_;
  std::string kind = "system";
  std::string default_name = "系统默认设备";
  std::string default_kind = "system";
  flutter::EncodableList routes;
  for (const auto& device : devices) {
    if (!device.IsEnabled()) continue;
    const auto device_id = winrt::to_string(device.Id());
    const auto device_name = winrt::to_string(device.Name());
    const std::string device_kind = EndpointKind(device);
    if (default_id == device.Id()) {
      default_name = device_name;
      default_kind = device_kind;
    }
    const bool chosen = output_ && output_.Id() == device.Id();
    if (chosen) {
      found = true;
      selected = device_id;
      name = device_name;
      kind = device_kind;
    }
    routes.emplace_back(EncodableMap{
        {EncodableValue("id"), EncodableValue(device_id)},
        {EncodableValue("name"), EncodableValue(device_name)},
        {EncodableValue("kind"), EncodableValue(device_kind)},
        {EncodableValue("selected"), EncodableValue(chosen)},
        {EncodableValue("selectable"), EncodableValue(true)}});
  }
  if (!found) ApplyOutput(nullptr);
  if (!output_) {
    name = default_name;
    kind = default_kind;
  }
  routes.insert(routes.begin(), EncodableValue(EncodableMap{
      {EncodableValue("id"), EncodableValue(kDefault)},
      {EncodableValue("name"), EncodableValue("本机（跟随系统）")},
      {EncodableValue("kind"), EncodableValue("system")},
      {EncodableValue("selected"), EncodableValue(!output_)},
      {EncodableValue("selectable"), EncodableValue(true)}}));
  return {{EncodableValue("id"), EncodableValue(selected)},
          {EncodableValue("name"), EncodableValue(name)},
          {EncodableValue("kind"), EncodableValue(kind)},
          {EncodableValue("available"), EncodableValue(true)},
          {EncodableValue("routes"), EncodableValue(routes)}};
}

void JustAudioWindowsPlugin::HandleOutput(
    const flutter::MethodCall<EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  const auto& method = call.method_name();
  std::string requested;
  if (method == "transfer") {
    const auto* args = std::get_if<EncodableMap>(call.arguments());
    const auto* id = args ? std::get_if<std::string>(ValueOrNull(*args, "id")) : nullptr;
    if (!id) return result->Success(EncodableValue(false));
    requested = *id;
  } else if (method != "current" && method != "routes") {
    return result->NotImplemented();
  }

  auto reply = std::shared_ptr<flutter::MethodResult<EncodableValue>>(std::move(result));
  try {
    auto properties = winrt::single_threaded_vector<winrt::hstring>(
        {winrt::hstring(kEndpointFormFactor)});
    auto enumerate = DeviceInformation::FindAllAsync(
        MediaDevice::GetAudioRenderSelector(), properties);
    enumerate.Completed([this, dispatcher = dispatcher_, reply, requested](
        const auto& operation, auto) {
      try {
        auto devices = operation.GetResults();
        dispatcher->Post([this, reply, requested, devices] {
          try {
            if (requested.empty()) {
              reply->Success(EncodableValue(OutputSnapshot(devices)));
              return;
            }
            if (requested == "system-default") {
              ApplyOutput(nullptr);
              reply->Success(EncodableValue(true));
              return;
            }
            for (const auto& device : devices) {
              if (device.IsEnabled() && winrt::to_string(device.Id()) == requested) {
                ApplyOutput(device);
                reply->Success(EncodableValue(true));
                return;
              }
            }
            reply->Success(EncodableValue(false));
          } catch (const winrt::hresult_error& error) {
            reply->Error("output_unavailable", winrt::to_string(error.message()));
          }
        });
      } catch (const winrt::hresult_error& error) {
        dispatcher->Post([reply, message = winrt::to_string(error.message())] {
          reply->Error("output_unavailable", message);
        });
      }
    });
  } catch (const winrt::hresult_error& error) {
    reply->Error("output_unavailable", winrt::to_string(error.message()));
  }
}

void JustAudioWindowsPlugin::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue> &method_call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result,
    flutter::BinaryMessenger* messenger) {
  const auto* args =std::get_if<flutter::EncodableMap>(method_call.arguments());
  if (args) {
    if (method_call.method_name().compare("init") == 0) {
      const auto* id = std::get_if<std::string>(ValueOrNull(*args, "id"));
      if (!id) {
        return result->Error("argument_error", "id argument missing");
      }
      if (pending_players_.count(*id) || std::any_of(
              players_.begin(), players_.end(),
              [id](const auto& player) { return player->HasPlayerId(*id); })) {
        return result->Error("init_error", "The audio player already exists");
      }
      auto reply = InitReply(std::move(result));
      pending_players_.emplace(*id, reply);
      InitializePlayer(*id, messenger, std::move(reply));
    } else if (method_call.method_name().compare("disposePlayer") == 0) {
      const auto* id = std::get_if<std::string>(ValueOrNull(*args, "id"));
      if (!id) {
        return result->Error("argument_error", "id argument missing");
      }
      auto reply = std::shared_ptr<flutter::MethodResult<EncodableValue>>(std::move(result));
      DisposePlayerByPlayerId(*id, [reply] {
        reply->Success(flutter::EncodableMap());
      });
    } else if (method_call.method_name().compare("disposeAllPlayers") == 0) {
      for (const auto& [id, reply] : pending_players_) {
        reply->Error("init_cancelled", "The audio player was disposed");
      }
      pending_players_.clear();
      for (const auto& player : players_) player->Dispose();
      players_.clear();
      result->Success(flutter::EncodableMap());
    } else {
      result->NotImplemented();
    }
  } else {
    result->NotImplemented();
  }
}

winrt::fire_and_forget JustAudioWindowsPlugin::InitializePlayer(
    std::string id, flutter::BinaryMessenger* messenger, InitReply reply) {
  const auto dispatcher = dispatcher_;
  // MediaPlayer and MediaPlaybackList are agile WinRT objects. Activate them
  // in the MTA where retired decks close. A player activated on Flutter's
  // STA can dispatch back into its window while Close holds a media lock.
  co_await winrt::resume_background();
  std::shared_ptr<AudioPlayer> player;
  std::string failure;
  try {
    player = std::make_shared<AudioPlayer>(id, messenger);
  } catch (const winrt::hresult_error& error) {
    failure = winrt::to_string(error.message());
  } catch (const std::exception& error) {
    failure = error.what();
  }
  dispatcher->Post([this, id = std::move(id), reply = std::move(reply),
                    player = std::move(player), failure = std::move(failure)] {
    // Only the platform thread owns channels and the player registry. Closing
    // the dispatcher drops the callback if the engine is already gone.
    const auto pending = pending_players_.find(id);
    if (pending == pending_players_.end() || pending->second != reply) return;
    pending_players_.erase(pending);
    if (!player) return reply->Error("init_error", failure);
    try {
      player->BindEvents(dispatcher_);
      if (output_) player->SetOutput(output_);
      players_.push_back(player);
    } catch (const winrt::hresult_error& error) {
      player->Dispose();
      return reply->Error("init_error", winrt::to_string(error.message()));
    } catch (const std::exception& error) {
      player->Dispose();
      return reply->Error("init_error", error.what());
    }
    reply->Success();
  });
}

void JustAudioWindowsPlugin::DisposePlayerByPlayerId(
    const std::string& id, std::function<void()> complete) {
  const auto pending = pending_players_.find(id);
  if (pending != pending_players_.end()) {
    auto reply = std::move(pending->second);
    pending_players_.erase(pending);
    reply->Error("init_cancelled", "The audio player was disposed");
    complete();
    return;
  }
  for (auto it = begin(players_); it != end(players_); ++it) {
    if ((*it)->HasPlayerId(id)) {
      auto player = std::move(*it);
      players_.erase(it);
      player->Dispose(std::move(complete));
      return;
    }
  }
  complete();
}

}  // namespace

void JustAudioWindowsPluginRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar) {
  JustAudioWindowsPlugin::RegisterWithRegistrar(
      flutter::PluginRegistrarManager::GetInstance()
          ->GetRegistrar<flutter::PluginRegistrarWindows>(registrar));
}
