package com.ryanheise.just_audio;

import java.nio.ByteBuffer;

/** Owns one official CreativeCore profile and preserves variable DSP output. */
public final class KugouCreativeNativeBridge implements KugouBufferedPcm {
    static { System.loadLibrary("mesting_kugou_bass"); }
    private long handle;
    private final int frameBytes;

    public KugouCreativeNativeBridge(int rate, int channels, int encoding, byte[] profile) {
        if (rate <= 0 || channels != 2 || (encoding != 2 && encoding != 4)) {
            throw new UnsupportedOperationException("unsupported_creative_pcm");
        }
        frameBytes = channels * encoding;
        handle = nativeCreate(rate, encoding, profile);
        if (handle == 0) throw new IllegalStateException("Official CreativeCore unavailable");
    }
    @Override public int outputCapacity(int count) { return count; }
    @Override public synchronized int process(ByteBuffer input, ByteBuffer output) {
        requireOpen();
        if (input.remaining() % frameBytes != 0 || output.isReadOnly()) {
            throw new IllegalArgumentException("Invalid CreativeCore PCM buffers");
        }
        return nativeProcess(handle, input, input.position(), input.remaining(),
                output, output.position(), output.remaining());
    }
    @Override public synchronized int pendingBytes() { requireOpen(); return nativePendingBytes(handle); }
    @Override public synchronized int drain(ByteBuffer output) {
        requireOpen();
        if (output.isReadOnly()) throw new IllegalArgumentException("Read-only CreativeCore output");
        return nativeDrain(handle, output, output.position(), output.remaining());
    }
    private void requireOpen() {
        if (handle == 0) throw new IllegalStateException("Official CreativeCore closed");
    }
    @Override public synchronized void close() {
        if (handle != 0) { nativeDestroy(handle); handle = 0; }
    }
    private static native long nativeCreate(int rate, int encoding, byte[] profile);
    private static native int nativeProcess(long handle, ByteBuffer input, int offset, int bytes,
            ByteBuffer output, int outOffset, int capacity);
    private static native int nativePendingBytes(long handle);
    private static native int nativeDrain(long handle, ByteBuffer output, int offset, int capacity);
    private static native void nativeDestroy(long handle);
}
