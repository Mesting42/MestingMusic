#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <shobjidl.h>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  // Give the executable and installer shortcut one Windows taskbar identity.
  SetCurrentProcessExplicitAppUserModelID(L"MestingMusic.Windows.Stable");

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"Mesting Music", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  const auto dispatch = [](const MSG& message) {
    ::TranslateMessage(&message);
    ::DispatchMessageW(&message);
  };
  MSG message{};
  BOOL result = 0;
  while (true) {
    // GetMessage serves posted work before hardware input. When the next
    // platform refreshes its feeds and audio state, allow one queued input
    // event through first. Still service the normal queue every iteration.
    if (::PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE | PM_QS_INPUT)) {
      if (message.message == WM_QUIT) break;
      dispatch(message);
    }
    result = ::GetMessageW(&message, nullptr, 0, 0);
    if (result <= 0) break;
    dispatch(message);
  }

  ::CoUninitialize();
  return result == -1 ? EXIT_FAILURE : EXIT_SUCCESS;
}
