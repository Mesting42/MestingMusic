#ifndef RUNNER_DESKTOP_WINDOW_CHROME_H_
#define RUNNER_DESKTOP_WINDOW_CHROME_H_

#include <windows.h>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

// Win32 still owns sizing, system commands, and dragging. Flutter draws the
// caption and supplies a keyboard-accessible version of each window button.
class DesktopWindowChrome {
 public:
  DesktopWindowChrome(HWND window, HWND view,
                      flutter::BinaryMessenger* messenger);
  ~DesktopWindowChrome();

  static LRESULT CalculateClientRect(HWND window, WPARAM wparam, LPARAM lparam);
  static LRESULT HitTest(HWND window, LPARAM lparam);
  static void SetMinimumSize(HWND window, MINMAXINFO* limits);
  void NotifyWindowSize();
  bool RequestCloseConfirmation();

 private:
  static LRESULT CALLBACK ViewHitTest(HWND window, UINT message, WPARAM wparam,
                                      LPARAM lparam, UINT_PTR id,
                                      DWORD_PTR reference);
  HWND window_;
  HWND view_;
  bool maximized_;
  bool confirm_close_ = false;
  bool close_approved_ = false;
  flutter::MethodChannel<flutter::EncodableValue> channel_;
};

#endif  // RUNNER_DESKTOP_WINDOW_CHROME_H_
