# Flutter 3.41 disconnects the messenger before the Windows plugin registrar
# destroys its plugins. Older plugins can still unregister channels there.
# Guard the common wrapper after Flutter generates it for this build.
file(READ "${MESSENGER_SOURCE}" source)
set(marker "Mesting: the plugin registrar can outlive the engine")
string(FIND "${source}" "${marker}" guarded)
if(NOT guarded EQUAL -1)
  return()
endif()
set(anchor [=[void BinaryMessengerImpl::SetMessageHandler(const std::string& channel,
                                            BinaryMessageHandler handler) {
]=])
set(guard [=[  // Mesting: the plugin registrar can outlive the engine.
  // Channel registration and removal occur on the Windows platform thread.
  if (!FlutterDesktopMessengerIsAvailable(messenger_)) {
    if (!handler) handlers_.erase(channel);
    return;
  }
]=])
string(REPLACE "${anchor}" "${anchor}${guard}" patched "${source}")
if(patched STREQUAL source)
  message(FATAL_ERROR "Flutter changed BinaryMessengerImpl::SetMessageHandler. Review the Windows shutdown guard.")
endif()
file(WRITE "${MESSENGER_SOURCE}" "${patched}")
