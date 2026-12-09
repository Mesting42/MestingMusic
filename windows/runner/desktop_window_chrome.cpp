#include "desktop_window_chrome.h"

#include <commctrl.h>
#include <windowsx.h>

namespace {

int Pixels(HWND window, int dip) {
  const UINT dpi = GetDpiForWindow(window);
  return MulDiv(dip, dpi == 0 ? 96 : dpi, 96);
}

int ResizeBorder(HWND window) {
  const UINT dpi = GetDpiForWindow(window);
  return GetSystemMetricsForDpi(SM_CYFRAME, dpi == 0 ? 96 : dpi) +
         GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi == 0 ? 96 : dpi);
}

int CaptionHit(HWND window, LPARAM position) {
  POINT point{GET_X_LPARAM(position), GET_Y_LPARAM(position)};
  if (!ScreenToClient(window, &point)) return HTCLIENT;
  // The app paints the restored window's top edge. Keep that same area an
  // ordinary native resize target, including diagonal resizing at its ends.
  const int border = ResizeBorder(window);
  if (!IsZoomed(window) && point.y >= 0 && point.y < border) {
    RECT client{};
    GetClientRect(window, &client);
    if (point.x < border) return HTTOPLEFT;
    if (point.x >= client.right - border) return HTTOPRIGHT;
    return HTTOP;
  }
  // The traffic lights are Flutter client controls. A native HTMAXBUTTON
  // here starts the shell snap hover UI over the custom frame and steals input.
  // Snapping still uses the drag strip or the operating system shortcuts.
  // Keep a native drag strip above interactive content on every route.
  if (point.x >= Pixels(window, 16) && point.y >= 0 &&
      point.y < Pixels(window, 14)) {
    return HTCAPTION;
  }
  return HTCLIENT;
}

}  // namespace

DesktopWindowChrome::DesktopWindowChrome(HWND window, HWND view,
                                         flutter::BinaryMessenger* messenger)
    : window_(window),
      view_(view),
      maximized_(IsZoomed(window) != FALSE),
      channel_(messenger, "com.mesting.music/window_chrome",
               &flutter::StandardMethodCodec::GetInstance()) {
  SetWindowSubclass(view_, ViewHitTest, 1, reinterpret_cast<DWORD_PTR>(this));
  channel_.SetMethodCallHandler(
      [this](const auto& call, std::unique_ptr<flutter::MethodResult<>> result) {
        if (call.method_name() == "maximized") {
          result->Success(flutter::EncodableValue(IsZoomed(window_) != FALSE));
          return;
        }
        if (call.method_name() == "enableCloseConfirmation") {
          confirm_close_ = true;
          result->Success();
          return;
        }
        WPARAM command;
        if (call.method_name() == "minimize") {
          command = SC_MINIMIZE;
        } else if (call.method_name() == "toggleMaximize") {
          command = IsZoomed(window_) ? SC_RESTORE : SC_MAXIMIZE;
        } else if (call.method_name() == "close") {
          // Flutter confirmed the exit, or the updater has already obtained
          // explicit consent. Let the resulting WM_CLOSE reach the runner.
          close_approved_ = true;
          command = SC_CLOSE;
        } else {
          result->NotImplemented();
          return;
        }
        PostMessage(window_, WM_SYSCOMMAND, command, 0);
        result->Success();
      });
}

DesktopWindowChrome::~DesktopWindowChrome() {
  RemoveWindowSubclass(view_, ViewHitTest, 1);
  channel_.SetMethodCallHandler(nullptr);
}

LRESULT DesktopWindowChrome::CalculateClientRect(HWND window, WPARAM wparam,
                                                  LPARAM lparam) {
  auto* requested = wparam
                        ? &reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam)->rgrc[0]
                        : reinterpret_cast<RECT*>(lparam);
  const LONG top = requested->top;
  DefWindowProc(window, WM_NCCALCSIZE, wparam, lparam);
  // Paint the top edge in a restored window. When maximized Windows places
  // the outer resize frame off-screen, so offset by that frame's thickness.
  requested->top = top + (IsZoomed(window) ? ResizeBorder(window) : 0);
  if (IsZoomed(window)) {
    // The custom frame must keep all interactive content above the taskbar
    // and inside the work area of the monitor this window is maximized on.
    MONITORINFO monitor{sizeof(MONITORINFO)};
    if (GetMonitorInfo(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST),
                       &monitor)) {
      const RECT& work = monitor.rcWork;
      if (requested->left < work.left) requested->left = work.left;
      if (requested->top < work.top) requested->top = work.top;
      if (requested->right > work.right) requested->right = work.right;
      if (requested->bottom > work.bottom) requested->bottom = work.bottom;
    }
  }
  return 0;
}

LRESULT DesktopWindowChrome::HitTest(HWND window, LPARAM lparam) {
  const int hit = CaptionHit(window, lparam);
  return hit == HTCLIENT
             ? DefWindowProc(window, WM_NCHITTEST, 0, lparam)
             : hit;
}

void DesktopWindowChrome::SetMinimumSize(HWND window, MINMAXINFO* limits) {
  limits->ptMinTrackSize.x = Pixels(window, 500);
  limits->ptMinTrackSize.y = Pixels(window, 405);
}

bool DesktopWindowChrome::RequestCloseConfirmation() {
  if (!confirm_close_ || close_approved_) return false;
  channel_.InvokeMethod("requestClose", nullptr);
  return true;
}

void DesktopWindowChrome::NotifyWindowSize() {
  const bool maximized = IsZoomed(window_) != FALSE;
  if (maximized_ == maximized) return;
  maximized_ = maximized;
  channel_.InvokeMethod("maximized", std::make_unique<flutter::EncodableValue>(
                                         maximized_));
}

LRESULT CALLBACK DesktopWindowChrome::ViewHitTest(
    HWND window, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR id,
    DWORD_PTR reference) {
  auto* chrome = reinterpret_cast<DesktopWindowChrome*>(reference);
  if (message == WM_NCHITTEST && CaptionHit(chrome->window_, lparam) != HTCLIENT) {
    // Only the outer resize border and drag strip go to the parent.
    return HTTRANSPARENT;
  }
  if (message == WM_NCDESTROY) RemoveWindowSubclass(window, ViewHitTest, id);
  return DefSubclassProc(window, message, wparam, lparam);
}
