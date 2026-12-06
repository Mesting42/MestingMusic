import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ring_download_sdk/ring_download_sdk.dart';
import 'package:ring_download_sdk/src/sdk/engine.dart';

class _PendingCancellationEngine implements RingTransferEngine {
  final started = Completer<void>();
  final release = Completer<void>();
  var disposed = false;

  @override
  Future<File> download(
    RingDownloadRequest request,
    void Function(int, int) onProgress,
    CancelToken cancelToken,
  ) async {
    started.complete();
    await release.future;
    if (cancelToken.isCancelled) throw cancelToken.cancelError!;
    throw StateError('The fixture requires cancellation');
  }

  @override
  void setForeground(bool foreground) {}
  @override
  void setSharingEnabled(bool enabled) {}
  @override
  Future<void> dispose() async => disposed = true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final observerReenters in [false, true]) {
    test(
      'cancel emits once while cleanup is pending; observer=$observerReenters',
      () async {
        final engine = _PendingCancellationEngine();
        final sdk = RingDownloadSdk.withEngine(
          const RingDownloadConfig(
            appId: 'cancel-test',
            observeLifecycle: false,
          ),
          engine,
        );
        addTearDown(() async {
          if (!engine.release.isCompleted) engine.release.complete();
          await sdk.dispose();
        });
        final task = sdk.download(
          RingDownloadRequest(
            url: Uri.parse('https://cdn.example.test/package.exe'),
          ),
        );
        var notifications = 0;
        var completed = false;
        final streamClosed = Completer<void>();
        task.statistics.listen((sample) {
          if (sample.cancelling) {
            notifications++;
            // Bound the reproduction so the old implementation fails without
            // exhausting memory or starving the test runner's event loop.
            if (observerReenters && notifications < 8) task.cancel();
          }
        }, onDone: streamClosed.complete);
        unawaited(
          task.completed.then<void>(
            (_) => completed = true,
            onError: (Object _) => completed = true,
          ),
        );
        await engine.started.future;
        task.cancel();
        if (!observerReenters) {
          for (var i = 0; i < 7; i++) {
            task.cancel();
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(notifications, 1);
        expect(completed, false, reason: 'Cancel must still wait for cleanup');
        engine.release.complete();
        await expectLater(
          task.completed,
          throwsA(
            isA<RingDownloadException>().having(
              (e) => e.code,
              'code',
              RingDownloadError.cancelled,
            ),
          ),
        );
        await streamClosed.future;
        expect(task.latest.state, RingDownloadState.cancelled);
        final terminal = task.latestStatistics;
        task.cancel();
        expect(identical(task.latestStatistics, terminal), true);
        await sdk.dispose();
        expect(engine.disposed, true);
      },
    );
  }
}
