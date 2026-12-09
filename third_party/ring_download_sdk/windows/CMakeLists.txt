cmake_minimum_required(VERSION 3.15)

# Flutter adds regular Windows plugins before FFI plugins. This SDK's Dart
# registration stays in place. Only the existing WebRTC DLL needs recompiling.
if(NOT TARGET flutter_webrtc_plugin)
  return()
endif()
get_target_property(webrtc_dir flutter_webrtc_plugin SOURCE_DIR)
get_target_property(webrtc_sources flutter_webrtc_plugin SOURCES)
list(FIND webrtc_sources "task_runner_windows.cc" runner_index)
if(runner_index EQUAL -1)
  return()
endif()

# A host can override flutter_webrtc. Keep its runner unless all the inputs
# defining this queue match 1.6.2+hotfix.3, on either LF or CRLF checkouts.
function(read_pinned_source path digest result)
  set(${result} "" PARENT_SCOPE)
  if(NOT EXISTS "${path}")
    return()
  endif()
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${path}")
  file(READ "${path}" contents)
  string(REPLACE "\r\n" "\n" contents "${contents}")
  string(SHA256 actual "${contents}")
  if(actual STREQUAL digest)
    set(${result} "${contents}" PARENT_SCOPE)
  endif()
endfunction()

read_pinned_source("${webrtc_dir}/task_runner_windows.cc"
  ec922afed84a5f87b2c1a106d836a06bc71247116a9002cd1814160f7141840c runner)
read_pinned_source("${webrtc_dir}/task_runner_windows.h"
  8e89759d92ce4eecd5c2434dcec231473afcae9a7c06810115241f29fd88474e runner_header)
read_pinned_source("${webrtc_dir}/../common/cpp/include/task_runner.h"
  bfedee349a4ae7d0febc3c077dc7abcc72b02d43cfc15b67807a3f0e01646358 closure_header)
if(NOT runner OR NOT runner_header OR NOT closure_header)
  message(STATUS "Ring SDK: retaining host WebRTC task runner")
  return()
endif()

string(FIND "${runner}" "void TaskRunnerWindows::EnqueueTask(" begin)
string(FIND "${runner}" "WNDCLASS TaskRunnerWindows::RegisterWindowClass(" end)
string(SUBSTRING "${runner}" 0 ${begin} upstream_before_queue)
string(SUBSTRING "${runner}" ${end} -1 upstream_after_queue)
set(generated "${CMAKE_CURRENT_BINARY_DIR}/ring_webrtc_task_runner_windows.cc")
configure_file(task_runner_windows.cc.in "${generated}" @ONLY)
list(REMOVE_AT webrtc_sources ${runner_index})
list(INSERT webrtc_sources ${runner_index} "${generated}")
message(STATUS "Ring SDK: enabled Windows WebRTC task queue optimization")

# Replace only the payload conversion in the known Windows data channel.
# A host override with different source keeps its own implementation.
set(channel_source "../common/cpp/src/flutter_data_channel.cc")
list(FIND webrtc_sources "${channel_source}" channel_index)
if(NOT channel_index EQUAL -1)
  read_pinned_source("${webrtc_dir}/${channel_source}"
    8976b80f4d5e0d7c3a943eeb11a86e30142e7ff36b92bb4fe710e874bf90b6cd channel)
  if(channel)
    string(FIND "${channel}" "void FlutterRTCDataChannelObserver::OnMessage(" begin)
    string(FIND "${channel}" "\n}  // namespace flutter_webrtc_plugin" end REVERSE)
    string(SUBSTRING "${channel}" 0 ${begin} upstream_before_message)
    string(SUBSTRING "${channel}" ${end} -1 upstream_after_message)
    set(generated_channel "${CMAKE_CURRENT_BINARY_DIR}/ring_webrtc_data_channel.cc")
    configure_file(data_channel.cc.in "${generated_channel}" @ONLY)
    list(REMOVE_AT webrtc_sources ${channel_index})
    list(INSERT webrtc_sources ${channel_index} "${generated_channel}")
    message(STATUS "Ring SDK: enabled Windows WebRTC receive payload optimization")
  endif()
endif()
set_property(TARGET flutter_webrtc_plugin PROPERTY SOURCES "${webrtc_sources}")
