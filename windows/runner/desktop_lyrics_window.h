#ifndef RUNNER_DESKTOP_LYRICS_WINDOW_H_
#define RUNNER_DESKTOP_LYRICS_WINDOW_H_

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <string>

// Owns the non-activating Windows lyrics window and its Flutter channel.
class DesktopLyricsWindow {
 public:
  DesktopLyricsWindow(HWND owner, flutter::BinaryMessenger* messenger);
  ~DesktopLyricsWindow();

  DesktopLyricsWindow(const DesktopLyricsWindow&) = delete;
  DesktopLyricsWindow& operator=(const DesktopLyricsWindow&) = delete;

 private:
  static LRESULT CALLBACK WindowProc(HWND window, UINT message, WPARAM wparam,
                                     LPARAM lparam);
  bool CreateIfNeeded();
  void Update(const flutter::EncodableMap& payload);
  void Paint(HWND window) const;
  void Hide() const;

  HWND owner_;
  HWND window_ = nullptr;
  flutter::MethodChannel<flutter::EncodableValue> channel_;
  std::wstring current_;
  std::wstring next_;
  std::wstring font_family_ = L"Microsoft YaHei UI";
  double font_size_ = 21;
  COLORREF text_color_ = RGB(255, 255, 255);
  bool locked_ = false;
};

#endif  // RUNNER_DESKTOP_LYRICS_WINDOW_H_
