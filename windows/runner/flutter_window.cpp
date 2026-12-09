#include "flutter_window.h"

#include <dwmapi.h>
#include <optional>

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  // Windows 10 can still paint DWM's standard caption over an extended
  // client area. Remove the caption style and retain the native resize frame,
  // system menu, and window commands behind the Flutter caption buttons.
  const HWND handle = GetHandle();
  const LONG_PTR style = GetWindowLongPtr(handle, GWL_STYLE);
  SetWindowLongPtr(handle, GWL_STYLE, style & ~WS_CAPTION);
  SetWindowPos(handle, nullptr, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE |
                   SWP_FRAMECHANGED);

  // Win11 rounds the real top-level window while preserving snap and max.
  // The attribute is ignored on downlevel Windows, where the frame still works.
  constexpr DWORD kCornerPreference = 33;
  const DWORD corner = 2;  // DWMWCP_ROUND.
  DwmSetWindowAttribute(handle, kCornerPreference, &corner, sizeof(corner));

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  desktop_lyrics_ = std::make_unique<DesktopLyricsWindow>(
      GetHandle(), flutter_controller_->engine()->messenger());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  desktop_chrome_ = std::make_unique<DesktopWindowChrome>(
      GetHandle(), flutter_controller_->view()->GetNativeWindow(),
      flutter_controller_->engine()->messenger());
  audio_rhythm_ = std::make_unique<WindowsAudioRhythm>(
      flutter_controller_->engine()->messenger());
  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  // Native window channels must release the engine messenger first.
  desktop_lyrics_.reset();
  desktop_chrome_.reset();
  audio_rhythm_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  switch (message) {
    case WM_CLOSE:
      if (desktop_chrome_ && desktop_chrome_->RequestCloseConfirmation()) {
        return 0;
      }
      break;
    case WM_NCCALCSIZE:
      return DesktopWindowChrome::CalculateClientRect(hwnd, wparam, lparam);
    case WM_NCHITTEST:
      return DesktopWindowChrome::HitTest(hwnd, lparam);
    case WM_NCLBUTTONDOWN:
      if (wparam == HTMAXBUTTON) {
        // The custom button sits on the left. Default NC mouse tracking
        // expects the caption-button rectangle on the right.
        PostMessage(hwnd, WM_SYSCOMMAND,
                    IsZoomed(hwnd) ? SC_RESTORE : SC_MAXIMIZE, 0);
        return 0;
      }
      break;
    case WM_GETMINMAXINFO:
      DesktopWindowChrome::SetMinimumSize(
          hwnd, reinterpret_cast<MINMAXINFO*>(lparam));
      return 0;
    case WM_SIZE:
      if (desktop_chrome_) desktop_chrome_->NotifyWindowSize();
      break;
  }
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      if (flutter_controller_) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
