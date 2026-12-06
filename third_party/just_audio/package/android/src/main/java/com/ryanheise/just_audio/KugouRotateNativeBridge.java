package com.ryanheise.just_audio;

import java.nio.ByteBuffer;

/** Official A4: 128-frame type-15 rotation, downstream WYF and V4A defaults. */
public final class KugouRotateNativeBridge implements KugouBufferedPcm {
    private final KugouFixedBlockPcm buffers;
    public KugouRotateNativeBridge(int rate, int channels, int encoding) {
        buffers = new KugouFixedBlockPcm(128, channels, encoding, new NativeKernel(rate, channels, encoding));
    }
    private static final class NativeKernel implements KugouFixedBlockPcm.Kernel {
        static { System.loadLibrary("mesting_kugou_bass"); }
        private long handle;
        NativeKernel(int rate, int channels, int encoding) {
            if (rate != 44100 || channels != 2 || (encoding != 2 && encoding != 4)) {
                throw new UnsupportedOperationException("unsupported_rotate_pcm");
            }
            handle = nativeCreate(rate, encoding);
            if (handle == 0) throw new IllegalStateException("Official rotation unavailable");
        }
        @Override public void process(ByteBuffer block) { nativeProcess(handle, block); }
        @Override public void close() {
            if (handle != 0) { nativeDestroy(handle); handle = 0; }
        }
    }
    @Override public int outputCapacity(int count) { return buffers.outputCapacity(count); }
    @Override public int process(ByteBuffer input, ByteBuffer output) { return buffers.process(input, output); }
    @Override public int pendingBytes() { return buffers.pendingBytes(); }
    @Override public int drain(ByteBuffer output) { return buffers.drain(output); }
    @Override public void close() { buffers.close(); }
    private static native long nativeCreate(int rate, int encoding);
    private static native void nativeProcess(long handle, ByteBuffer block);
    private static native void nativeDestroy(long handle);
}
