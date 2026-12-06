package com.ryanheise.just_audio;

import java.nio.ByteBuffer;

/** Owns the official separation engine for one decoder and PCM format. */
public final class KugouPlusNativeBridge implements KugouBufferedPcm {
    static { System.loadLibrary("mesting_kugou_bass"); }
    private long handle;

    KugouPlusNativeBridge(int rate, int encoding, String[] resources) {
        handle = nativeCreate(rate, encoding, resources[0], resources[1], resources[2]);
        if (handle == 0) throw new IllegalStateException("Official Plus effect unavailable");
    }

    @Override public int outputCapacity(int inputBytes) {
        return Math.addExact(inputBytes, pendingBytes());
    }
    @Override public int process(ByteBuffer input, ByteBuffer output) {
        return nativeProcess(handle, input, input.position(), input.remaining(),
                output, output.position(), output.remaining());
    }
    @Override public int pendingBytes() { return nativePendingBytes(handle); }
    @Override public int drain(ByteBuffer output) {
        return nativeDrain(handle, output, output.position(), output.remaining());
    }
    @Override public void close() {
        if (handle != 0) { nativeDestroy(handle); handle = 0; }
    }

    private static native long nativeCreate(int rate, int encoding, String model, String inference, String audio);
    private static native int nativeProcess(long handle, ByteBuffer input, int offset, int bytes,
            ByteBuffer output, int outOffset, int capacity);
    private static native int nativePendingBytes(long handle);
    private static native int nativeDrain(long handle, ByteBuffer output, int offset, int capacity);
    private static native void nativeDestroy(long handle);
}
