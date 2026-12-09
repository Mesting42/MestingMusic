cmake_minimum_required(VERSION 3.15)
project(ring_windows_task_queue_test LANGUAGES CXX)

# Set HOST_BUILD to a configured Flutter host's build/windows/x64 directory.
load_cache("${HOST_BUILD}" READ_WITH_PREFIX host_ CMAKE_HOME_DIRECTORY)
set(plugin "${host_CMAKE_HOME_DIRECTORY}/flutter/ephemeral/.plugin_symlinks/flutter_webrtc")
add_executable(task_queue_test task_queue_test.cc
  "${HOST_BUILD}/plugins/ring_download_sdk/ring_webrtc_task_runner_windows.cc")
target_include_directories(task_queue_test PRIVATE
  "${plugin}/windows" "${plugin}/common/cpp/include")
target_compile_features(task_queue_test PRIVATE cxx_std_17)
target_compile_definitions(task_queue_test PRIVATE UNICODE _UNICODE)
target_link_libraries(task_queue_test PRIVATE user32)
enable_testing()
add_test(NAME task_queue COMMAND task_queue_test)
