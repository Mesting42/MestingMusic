#pragma once

#include <windows.h>

#include <functional>
#include <mutex>
#include <queue>

// WinRT audio events can arrive on media threads. Flutter channels and the
// player registry are owned by the Windows platform thread.
class PlatformDispatcher {
 public:
  PlatformDispatcher() {
    WNDCLASSW window_class{};
    window_class.lpfnWndProc = HandleMessage;
    window_class.hInstance = GetModuleHandleW(nullptr);
    window_class.lpszClassName = L"MestingAudioDispatcher";
    RegisterClassW(&window_class);
    window_ = CreateWindowExW(0, window_class.lpszClassName, L"", 0, 0, 0,
                             0, 0, HWND_MESSAGE, nullptr, window_class.hInstance,
                             this);
  }

  void Close() {
    HWND window;
    std::queue<std::function<void()>> abandoned;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      window = window_;
      window_ = nullptr;
      abandoned.swap(pending_);
    }
    if (window) DestroyWindow(window);
  }

  void Post(std::function<void()> task) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!window_) return;
    if (pending_.empty() && !PostMessageW(window_, kDispatch, 0, 0)) return;
    pending_.push(std::move(task));
  }

 private:
  static constexpr UINT kDispatch = WM_APP + 1;

  static LRESULT CALLBACK HandleMessage(HWND window, UINT message, WPARAM wp,
                                        LPARAM lp) {
    if (message == WM_NCCREATE) {
      const auto create = reinterpret_cast<const CREATESTRUCTW*>(lp);
      SetWindowLongPtrW(window, GWLP_USERDATA,
                        reinterpret_cast<LONG_PTR>(create->lpCreateParams));
    }
    if (message == kDispatch) {
      auto dispatcher = reinterpret_cast<PlatformDispatcher*>(
          GetWindowLongPtrW(window, GWLP_USERDATA));
      dispatcher->Drain();
      return 0;
    }
    return DefWindowProcW(window, message, wp, lp);
  }

  void Drain() {
    std::queue<std::function<void()>> tasks;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      tasks.swap(pending_);
    }
    while (!tasks.empty()) {
      tasks.front()();
      tasks.pop();
    }
  }

  std::mutex mutex_;
  HWND window_ = nullptr;
  std::queue<std::function<void()>> pending_;
};
