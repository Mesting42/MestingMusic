package com.ryanheise.just_audio;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/** Adapts the official HiFi processor's in-place windows to Media3. */
public final class KugouVirtualizerNativeBridge implements KugouBufferedPcm {
    private static final int FRAMES = 4096;
    private static final int MAX_DELAY_WINDOWS = 16;
    static { System.loadLibrary("mesting_kugou_bass"); }
    private final ByteBuffer window;
    private final int frameBytes;
    private long handle;
    private int pendingBytes;

    KugouVirtualizerNativeBridge(int rate, int channels, int encoding) {
        frameBytes = channels * encoding;
        window = ByteBuffer.allocateDirect(FRAMES * frameBytes).order(ByteOrder.LITTLE_ENDIAN);
        handle = nativeCreate(rate, encoding);
        if (handle == 0) throw new IllegalStateException("Official HiFi processor unavailable");
    }

    @Override public int outputCapacity(int inputBytes) {
        return Math.addExact(inputBytes, pendingBytes);
    }

    @Override public int process(ByteBuffer input, ByteBuffer output) {
        ByteBuffer remaining = input.duplicate();
        if (remaining.remaining() % frameBytes != 0) {
            throw new IllegalArgumentException("Incomplete HiFi PCM frame");
        }
        int initial = output.position();
        while (remaining.hasRemaining()) {
            int count = Math.min(window.remaining(), remaining.remaining());
            int limit = remaining.limit();
            remaining.limit(remaining.position() + count);
            window.put(remaining);
            remaining.limit(limit);
            pendingBytes += count;
            if (!window.hasRemaining()) writeWindow(output);
            if (pendingBytes > window.capacity() * MAX_DELAY_WINDOWS) {
                throw new IllegalStateException("Official HiFi output stalled");
            }
        }
        return output.position() - initial;
    }

    private void writeWindow(ByteBuffer output) {
        int bytes = Math.min(pendingBytes, nativeProcess(handle, window));
        window.position(0).limit(bytes);
        output.put(window);
        pendingBytes -= bytes;
        window.clear();
    }

    @Override public int pendingBytes() { return pendingBytes; }

    @Override public int drain(ByteBuffer output) {
        int initial = output.position();
        // The final partial window and any engine latency should emit only
        // the frames accepted from the source, even when padding is needed.
        for (int attempt = 0; pendingBytes > 0 && attempt <= MAX_DELAY_WINDOWS; attempt++) {
            while (window.hasRemaining()) window.put((byte) 0);
            writeWindow(output);
        }
        if (pendingBytes != 0) throw new IllegalStateException("Official HiFi tail stalled");
        return output.position() - initial;
    }

    @Override public void close() {
        if (handle != 0) { nativeDestroy(handle); handle = 0; }
    }

    private static native long nativeCreate(int rate, int encoding);
    private static native int nativeProcess(long handle, ByteBuffer window);
    private static native void nativeDestroy(long handle);
}
