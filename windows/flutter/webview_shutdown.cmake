# flutter_inappwebview_windows 0.6.0 owns a DComp compositor in static state.
# Release it on the app's COM thread when its plugin closes, before DLL unload.
# Compile a patched build-directory copy and keep the pub cache untouched.
function(mesting_fix_webview_shutdown)
  set(target flutter_inappwebview_windows_plugin)
  if(NOT TARGET ${target})
    return()
  endif()
  get_target_property(plugin_dir ${target} SOURCE_DIR)
  get_target_property(sources ${target} SOURCES)
  set(manager "in_app_webview/in_app_webview_manager.cpp")
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${plugin_dir}/${manager}")
  file(READ "${plugin_dir}/${manager}" native_source)
  set(anchor [=[    windowWebViews.clear();
    UnregisterClass(windowClass_.lpszClassName, nullptr);]=])
  set(replacement [=[    windowWebViews.clear();
    // The views are gone. Release COM objects in dependency order while the
    // platform thread and dispatcher still exist.
    compositor_ = nullptr;
    graphics_context_.reset();
    dispatcher_queue_controller_ = nullptr;
    rohelper_.reset();
    valid_ = false;
    UnregisterClass(windowClass_.lpszClassName, nullptr);]=])
  string(REPLACE "${anchor}" "${replacement}" patched "${native_source}")
  if(patched STREQUAL native_source)
    message(FATAL_ERROR "Review the WebView2 shutdown correction for the updated plugin.")
  endif()
  set(patched_path "${CMAKE_CURRENT_BINARY_DIR}/mesting-patches/in_app_webview_manager.cpp")
  if(EXISTS "${patched_path}")
    file(READ "${patched_path}" previous)
  endif()
  if(NOT patched STREQUAL previous)
    file(WRITE "${patched_path}" "${patched}")
  endif()
  list(REMOVE_ITEM sources "${manager}")
  list(APPEND sources "${patched_path}")
  set_property(TARGET ${target} PROPERTY SOURCES "${sources}")
  target_include_directories(${target} PRIVATE "${plugin_dir}/in_app_webview")
endfunction()
