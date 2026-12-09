#include "task_runner_windows.h"

#include <atomic>
#include <chrono>
#include <cstdio>
#include <future>
#include <numeric>
#include <thread>
#include <vector>

using namespace std::chrono_literals;
using flutter_webrtc_plugin::TaskRunnerWindows;

template <class Condition>
bool PumpUntil(Condition done) {
  const auto deadline = std::chrono::steady_clock::now() + 5s;
  while (!done() && std::chrono::steady_clock::now() < deadline) {
    MSG msg{};
    if (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
      DispatchMessageW(&msg);
    } else {
      MsgWaitForMultipleObjects(0, nullptr, FALSE, 20, QS_ALLINPUT);
    }
  }
  return done();
}

struct Frame {
  static std::atomic<int> copies;
  std::vector<unsigned char> bytes = std::vector<unsigned char>(16384, 7);
  Frame() = default;
  Frame(const Frame& other) : bytes(other.bytes) { ++copies; }
  Frame(Frame&&) = default;
};
std::atomic<int> Frame::copies{0};

bool ConcurrentFrames(TaskRunnerWindows& queue) {
  std::promise<void> in_callback, enqueued;
  auto ready = in_callback.get_future();
  auto submitted = enqueued.get_future();
  bool concurrent = false;
  std::vector<int> sequence;
  queue.EnqueueTask([&] {
    sequence.push_back(0);
    in_callback.set_value();
    concurrent = submitted.wait_for(2s) == std::future_status::ready;
  });
  std::thread producer([&] {
    if (ready.wait_for(5s) != std::future_status::ready) return;
    for (int i = 1; i <= 256; ++i) {
      queue.EnqueueTask([&, i, frame = Frame{}] {
        if (frame.bytes.back() == 7) sequence.push_back(i);
      });
      if (i == 1) enqueued.set_value();
    }
  });
  PumpUntil([&] { return sequence.size() == 257; });
  producer.join();
  std::vector<int> expected(257);
  std::iota(expected.begin(), expected.end(), 0);
  std::printf("FIFO=%d concurrent=%d frame_copies=%d\n",
              int(sequence == expected), int(concurrent), Frame::copies.load());
  return concurrent && sequence == expected && Frame::copies == 0;
}

bool FullQueue(TaskRunnerWindows& queue, bool from_worker) {
  MSG msg{};
  while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) DispatchMessageW(&msg);
  const DWORD owner = GetCurrentThreadId();
  // Fill this test thread's Win32 queue with unrelated messages. There is no
  // outstanding runner wake, and no subsequent frame to retry delivery.
  while (PostThreadMessageW(owner, WM_APP, 0, 0)) {}
  if (GetLastError() != ERROR_NOT_ENOUGH_QUOTA) return false;
  int delivered = 0;
  auto enqueue = [&] {
    queue.EnqueueTask([&] {
      if (GetCurrentThreadId() == owner) ++delivered;
    });
  };
  if (from_worker) {
    std::thread(enqueue).join();
  } else {
    enqueue();
  }
  PumpUntil([&] { return delivered != 0; });
  std::printf("quota_recovery worker=%d delivered=%d\n",
              int(from_worker), delivered);
  return delivered == 1;
}

int main() {
  TaskRunnerWindows queue;
  const bool passed = ConcurrentFrames(queue) &&
                      FullQueue(queue, true) && FullQueue(queue, false);
  return passed ? 0 : 1;
}
