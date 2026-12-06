package com.ryanheise.just_audio;

import java.nio.ByteBuffer;

/** A11 uses the real type-25 AR engine and the official concert/seat-8 scene.
 * The native owner consumes fixed 1024-frame windows in both PCM encodings. */
public final class KugouArNativeBridge implements KugouBufferedPcm {
    public interface AngleSource { float angle(); }
    private final KugouFixedBlockPcm buffers;

    public KugouArNativeBridge(int rate, int channels, int encoding) {
        this(rate, channels, encoding, false, () -> 0);
    }

    public KugouArNativeBridge(int rate, int channels, int encoding,
            boolean space, AngleSource angles) {
        buffers = new KugouFixedBlockPcm(1024, channels, encoding,
                new NativeKernel(rate, channels, encoding, space, angles));
    }

    private static final class NativeKernel implements KugouFixedBlockPcm.Kernel {
        static { System.loadLibrary("mesting_kugou_bass"); }
        private long handle;
        private final AngleSource angles;
        NativeKernel(int rate, int channels, int encoding, boolean space, AngleSource angles) {
            if (rate <= 0 || channels != 2 || (encoding != 2 && encoding != 4)) {
                throw new UnsupportedOperationException("unsupported_ar_pcm");
            }
            this.angles = angles;
            handle = nativeCreate(rate, encoding, space);
            if (handle == 0) throw new IllegalStateException("Official AR unavailable");
        }
        @Override public void process(ByteBuffer buffer) { nativeProcess(handle, buffer, angles.angle()); }
        @Override public void close() {
            if (handle != 0) { nativeDestroy(handle); handle = 0; }
        }
    }

    @Override public int outputCapacity(int count) { return buffers.outputCapacity(count); }
    @Override public int process(ByteBuffer input, ByteBuffer output) { return buffers.process(input, output); }
    @Override public int pendingBytes() { return buffers.pendingBytes(); }
    @Override public int drain(ByteBuffer output) { return buffers.drain(output); }
    @Override public void close() { buffers.close(); }

    private static native long nativeCreate(int rate, int encoding, boolean space);
    private static native void nativeProcess(long handle, ByteBuffer block, float angle);
    private static native void nativeDestroy(long handle);
}
