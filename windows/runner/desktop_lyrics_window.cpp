#include "desktop_lyrics_window.h"

#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <charconv>
#include <variant>

namespace {

constexpr wchar_t kLyricsWindowClass[] = L"MestingDesktopLyrics";

template <typename T>
const T* ReadValue(const flutter::EncodableMap& payload, const char* name) {
  auto entry = payload.find(flutter::EncodableValue(name));
  return entry == payload.end() ? nullptr : std::get_if<T>(&entry->second);
}

std::wstring ToWide(const std::string& text) {
  if (text.empty()) {
    return {};
  }
  int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(),
                                 static_cast<int>(text.size()), nullptr, 0);
  if (size <= 0) {
    return {};
  }
  std::wstring wide(static_cast<size_t>(size), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                      wide.data(), size);
  return wide;
}

COLORREF ReadColor(const std::string& text) {
  if (text.size() != 9 || text.front() != '#') {
    return RGB(255, 255, 255);
  }
  unsigned int rgb = 0;
  const char* end = text.data() + text.size();
  if (std::from_chars(text.data() + 3, end, rgb, 16).ptr != end) {
    return RGB(255, 255, 255);
  }
  return RGB((rgb >> 16) & 255, (rgb >> 8) & 255, rgb & 255);
}

void DrawLine(HDC dc, const std::wstring& text, RECT bounds, int height,
              int weight, COLORREF color, const wchar_t* family) {
  HFONT font = CreateFontW(-height, 0, 0, 0, weight, FALSE, FALSE, FALSE,
                           DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
                           CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
                           DEFAULT_PITCH, family);
  HGDIOBJ previous = font ? SelectObject(dc, font) : nullptr;
  SetTextColor(dc, color);
  DrawTextW(dc, text.c_str(), static_cast<int>(text.size()), &bounds,
             DT_CENTER | DT_SINGLELINE | DT_VCENTER | DT_END_ELLIPSIS |
                 DT_NOPREFIX);
  if (previous) {
    SelectObject(dc, previous);
  }
  if (font) {
    DeleteObject(font);
  }
}

}  // namespace

DesktopLyricsWindow::DesktopLyricsWindow(HWND owner,
                                         flutter::BinaryMessenger* messenger)
    : owner_(owner),
      channel_(messenger, "com.mesting.music/lyrics_overlay",
               &flutter::StandardMethodCodec::GetInstance()) {
  channel_.SetMethodCallHandler(
      [this](const auto& call, auto result) {
        const auto& method = call.method_name();
        if (method == "canDrawOverlays") {
          result->Success(flutter::EncodableValue(true));
        } else if (method == "show" || method == "update") {
          const auto* payload =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (!payload) {
            result->Error("payload", "Missing lyrics window content");
            return;
          }
          if (method == "show") {
            if (!CreateIfNeeded()) {
              result->Success(flutter::EncodableValue(false));
              return;
            }
            Update(*payload);
            ShowWindow(window_, SW_SHOWNOACTIVATE);
            result->Success(flutter::EncodableValue(true));
          } else {
            if (window_) {
              Update(*payload);
            }
            result->Success();
          }
        } else if (method == "hide" || method == "requestPermission") {
          if (method == "hide") {
            Hide();
          }
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
}

DesktopLyricsWindow::~DesktopLyricsWindow() {
  channel_.SetMethodCallHandler(nullptr);
  if (window_) {
    DestroyWindow(window_);
  }
}

bool DesktopLyricsWindow::CreateIfNeeded() {
  if (window_) {
    return true;
  }
  const HINSTANCE instance = GetModuleHandleW(nullptr);
  WNDCLASSEXW window_class{};
  window_class.cbSize = sizeof(window_class);
  window_class.lpfnWndProc = WindowProc;
  window_class.hInstance = instance;
  window_class.hCursor = LoadCursorW(nullptr, IDC_SIZEALL);
  window_class.lpszClassName = kLyricsWindowClass;
  if (!RegisterClassExW(&window_class) &&
      GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
    return false;
  }

  // Keep the caption on the monitor where music is currently being controlled.
  MONITORINFO monitor{};
  monitor.cbSize = sizeof(monitor);
  if (!GetMonitorInfoW(MonitorFromWindow(owner_, MONITOR_DEFAULTTONEAREST),
                       &monitor)) {
    return false;
  }
  const int dpi = static_cast<int>(GetDpiForWindow(owner_));
  const int width = MulDiv(600, dpi ? dpi : 96, 96);
  const int height = MulDiv(94, dpi ? dpi : 96, 96);
  const RECT area = monitor.rcWork;
  const DWORD style =
      WS_EX_TOOLWINDOW | WS_EX_TOPMOST | WS_EX_NOACTIVATE | WS_EX_LAYERED;
  window_ = CreateWindowExW(
      style, kLyricsWindowClass, L"Mesting Music lyrics", WS_POPUP,
      area.left + (area.right - area.left - width) / 2,
      area.bottom - height - MulDiv(80, dpi ? dpi : 96, 96), width, height,
      nullptr, nullptr, instance, this);
  if (window_) {
    SetLayeredWindowAttributes(window_, 0, 223, LWA_ALPHA);
  }
  return window_ != nullptr;
}

void DesktopLyricsWindow::Update(const flutter::EncodableMap& payload) {
  if (const auto* line = ReadValue<std::string>(payload, "current")) {
    current_ = ToWide(*line);
  }
  if (const auto* line = ReadValue<std::string>(payload, "next")) {
    next_ = ToWide(*line);
  }
  if (const auto* family = ReadValue<std::string>(payload, "fontStyle")) {
    font_family_ = *family == "serif" ? L"SimSun" :
                   *family == "kai" ? L"KaiTi" : L"Microsoft YaHei UI";
  }
  if (const auto* size = ReadValue<double>(payload, "fontSize")) {
    font_size_ = std::clamp(*size, 14.0, 34.0);
  }
  if (const auto* color = ReadValue<std::string>(payload, "textColor")) {
    text_color_ = ReadColor(*color);
  }
  if (const auto* locked = ReadValue<bool>(payload, "locked");
      locked && *locked != locked_) {
    locked_ = *locked;
    LONG_PTR style = GetWindowLongPtrW(window_, GWL_EXSTYLE);
    style = locked_ ? style | WS_EX_TRANSPARENT : style & ~WS_EX_TRANSPARENT;
    SetWindowLongPtrW(window_, GWL_EXSTYLE, style);
  }
  InvalidateRect(window_, nullptr, FALSE);
}

void DesktopLyricsWindow::Paint(HWND window) const {
  PAINTSTRUCT paint{};
  HDC dc = BeginPaint(window, &paint);
  RECT bounds{};
  GetClientRect(window, &bounds);
  const HBRUSH background = CreateSolidBrush(RGB(24, 23, 32));
  FillRect(dc, &bounds, background);
  DeleteObject(background);
  SetBkMode(dc, TRANSPARENT);

  const int scale = static_cast<int>(GetDpiForWindow(window));
  const int current_size = MulDiv(static_cast<int>(font_size_), scale ? scale : 96, 96);
  const int next_size = MulDiv(static_cast<int>(font_size_ * .80), scale ? scale : 96, 96);
  const LONG middle = bounds.bottom / 2;
  RECT current{12, 6, bounds.right - 12, middle + 6};
  RECT next{12, middle + 6, bounds.right - 12, bounds.bottom - 6};
  DrawLine(dc, current_, current, current_size, FW_SEMIBOLD, text_color_,
           font_family_.c_str());
  DrawLine(dc, next_, next, next_size, FW_NORMAL, RGB(188, 188, 201),
           font_family_.c_str());
  EndPaint(window, &paint);
}

void DesktopLyricsWindow::Hide() const {
  if (window_) {
    ShowWindow(window_, SW_HIDE);
  }
}

LRESULT CALLBACK DesktopLyricsWindow::WindowProc(HWND window, UINT message,
                                                  WPARAM wparam, LPARAM lparam) {
  if (message == WM_NCCREATE) {
    const auto* create = reinterpret_cast<const CREATESTRUCTW*>(lparam);
    SetWindowLongPtrW(window, GWLP_USERDATA,
                      reinterpret_cast<LONG_PTR>(create->lpCreateParams));
  }
  auto* self = reinterpret_cast<DesktopLyricsWindow*>(
      GetWindowLongPtrW(window, GWLP_USERDATA));
  if (self) {
    switch (message) {
      case WM_PAINT:
        self->Paint(window);
        return 0;
      case WM_MOUSEACTIVATE:
        return MA_NOACTIVATE;
      case WM_NCHITTEST:
        // A locked caption is click-through, so underlying apps keep focus.
        return self->locked_ ? HTTRANSPARENT : HTCAPTION;
      case WM_CLOSE:
        self->Hide();
        self->channel_.InvokeMethod(
            "overlayAction",
            std::make_unique<flutter::EncodableValue>(flutter::EncodableMap{
                {flutter::EncodableValue("action"), flutter::EncodableValue("close")},
            }));
        return 0;
    }
  }
  return DefWindowProcW(window, message, wparam, lparam);
}
