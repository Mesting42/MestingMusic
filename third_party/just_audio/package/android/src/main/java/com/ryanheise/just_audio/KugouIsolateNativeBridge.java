package com.ryanheise.just_audio;

import java.nio.ByteBuffer;

/** Owns the official A9 Isolate engine, including its variable-length output.
 * The Media3 audio thread owns this object. Input and output are distinct:
 * cached frames are never replaced by dry input or counted as audible output. */
public final class KugouIsolateNativeBridge implements KugouBufferedPcm {
    static { System.loadLibrary("mesting_kugou_bass"); }

    private final int bytesPerFrame;
    private long handle;

    public KugouIsolateNativeBridge(int sampleRate, int channels, int encoding) {
        // The official owner converts arbitrary channel layouts to stereo.
        // This bridge accepts the already matching layout without a resampler.
        if (sampleRate <= 0 || channels != 2 || (encoding != 2 && encoding != 4)) {
            throw new UnsupportedOperationException("unsupported_isolate_pcm");
        }
        bytesPerFrame = channels * encoding;
        handle = nativeCreate(sampleRate, encoding);
        if (handle == 0) throw new IllegalStateException("Official isolate unavailable");
    }

    /** Consumes all input frames and returns only frames produced by the DSP. */
    public synchronized int process(ByteBuffer input, ByteBuffer output) {
        requireOpen();
        requireBuffer(input, false);
        requireBuffer(output, true);
        return nativeProcess(handle, input, input.position(), input.remaining(),
                output, output.position(), output.remaining());
    }

    /** The two official cache parts count stereo frames, not bytes/samples. */
    public synchronized int pendingBytes() {
        requireOpen();
        return nativePendingBytes(handle);
    }

    /** Writes the two official cache parts in order at end of the stream. */
    public synchronized int drain(ByteBuffer output) {
        requireOpen();
        requireBuffer(output, true);
        return nativeDrain(handle, output, output.position(), output.remaining());
    }

    private void requireOpen() {
        if (handle == 0) throw new IllegalStateException("Official isolate closed");
    }

    private void requireBuffer(ByteBuffer buffer, boolean writable) {
        if (!buffer.isDirect() || (writable && buffer.isReadOnly()) ||
                buffer.remaining() % bytesPerFrame != 0) {
            throw new IllegalArgumentException("Invalid isolate PCM buffer");
        }
    }

    @Override public synchronized void close() {
        if (handle != 0) {
            nativeDestroy(handle);
            handle = 0;
        }
    }

    private static native long nativeCreate(int sampleRate, int encoding);
    private static native int nativeProcess(long handle, ByteBuffer input, int inputOffset,
            int inputBytes, ByteBuffer output, int outputOffset, int capacity);
    private static native int nativePendingBytes(long handle);
    private static native int nativeDrain(long handle, ByteBuffer output, int offset, int capacity);
    private static native void nativeDestroy(long handle);
}
