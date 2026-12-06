package com.ryanheise.just_audio;

import java.nio.ByteBuffer;

/** Official A6: shared n.t EQ, optional headphone WYF, then type-18 panorama.
 * The native panorama owns a fixed 2048-frame window. This adapter retains
 * partial windows and releases their actual samples when the stream ends. */
public final class KugouPanoramaNativeBridge implements KugouBufferedPcm {
    interface Kernel extends KugouFixedBlockPcm.Kernel {}
    private final KugouFixedBlockPcm buffers;

    public KugouPanoramaNativeBridge(int rate, int channels, int encoding,
            int route, boolean extraEnabled, int equalizerType) {
        this(channels, encoding, new NativeKernel(rate, channels, encoding,
                route, extraEnabled, equalizerType));
    }

    // The buffering owner is independently testable with fixed-window kernels;
    // native loading and vendor state stay confined to the production kernel.
    KugouPanoramaNativeBridge(int channels, int encoding, Kernel kernel) {
        buffers = new KugouFixedBlockPcm(2048, channels, encoding, kernel);
    }

    private static final class NativeKernel implements Kernel {
        static { System.loadLibrary("mesting_kugou_bass"); }
        private final KugouLityNativeBridge prefix;
        private long handle;
        NativeKernel(int rate, int channels, int encoding,
                int route, boolean extraEnabled, int equalizerType) {
            if (rate <= 0 || channels != 2 || (encoding != 2 && encoding != 4) ||
                    (route != 1 && route != 2)) {
                throw new UnsupportedOperationException("unsupported_panorama_pcm");
            }
            // Both official chains share EQ n.t and neutral BV n.J. Extra is
            // disabled on the speaker; a headphone uses the verified WYF prefix.
            prefix = route == 2 && extraEnabled
                    ? new KugouLityNativeBridge(rate, channels, encoding, false, equalizerType)
                    : KugouLityNativeBridge.equalizer(rate, channels, encoding, equalizerType);
            try {
                handle = nativeCreate(rate, encoding, route, extraEnabled);
                if (handle == 0) throw new IllegalStateException("Official panorama unavailable");
            } catch (RuntimeException | LinkageError error) {
                prefix.close();
                throw error;
            }
        }
        @Override public void process(ByteBuffer buffer) {
            prefix.processInPlace(buffer);
            nativeProcess(handle, buffer);
        }
        @Override public void close() {
            if (handle != 0) {
                nativeDestroy(handle);
                handle = 0;
                prefix.close();
            }
        }
    }

    @Override public int outputCapacity(int count) { return buffers.outputCapacity(count); }
    @Override public int process(ByteBuffer input, ByteBuffer output) { return buffers.process(input, output); }
    @Override public int pendingBytes() { return buffers.pendingBytes(); }
    @Override public int drain(ByteBuffer output) { return buffers.drain(output); }
    @Override public void close() { buffers.close(); }

    private static native long nativeCreate(int rate, int encoding, int route, boolean extra);
    private static native void nativeProcess(long handle, ByteBuffer block);
    private static native void nativeDestroy(long handle);
}
