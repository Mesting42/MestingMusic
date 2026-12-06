package com.ryanheise.just_audio;

import java.nio.ByteBuffer;

/**
 * Owns the official BassEffect processor for decoded interleaved PCM.
 *
 * This wrapper is confined to the Media3 audio thread by its caller. Its
 * synchronized lifecycle also prevents close from racing with an outstanding
 * call if an owner releases the player on another thread.
 */
public final class KugouBassNativeBridge implements AutoCloseable {
    public static final int PCM_SIGNED_16 = 2;
    public static final int PCM_FLOAT_32 = 4;

    static {
        System.loadLibrary("mesting_kugou_bass");
    }

    private final int bytesPerFrame;
    private long nativeHandle;

    /**
     * Creates a fresh official processor for one output format. A format change
     * requires a fresh instance so the vendor's internal sample state is reset.
     *
     * The official A2 preset additionally sets the ten-band equalizer to
     * {42,42,0,0,0,0,-42,-42,-42,-42}. This bridge applies the official native
     * ten-band equalizer before Bass. A3 bypasses EQ, matching its ten zeros.
     * Both use balance values {0,0,50} in the owning official player.
     */
    public KugouBassNativeBridge(
            int sampleRate, int channelCount, int pcmEncoding,
            boolean dynamicBass, boolean clearVoice) {
        this(sampleRate, channelCount, pcmEncoding, dynamicBass, clearVoice, 31);
    }

    /**
     * Selects official IIR factory 31 on SDK >= 29, or legacy factory 0 below.
     * The official threshold is remotely configurable; 29 is its DEX default.
     */
    public KugouBassNativeBridge(
            int sampleRate, int channelCount, int pcmEncoding,
            boolean dynamicBass, boolean clearVoice, int equalizerType) {
        if (sampleRate <= 0 || channelCount < 1 || channelCount > 2) {
            throw new IllegalArgumentException("Invalid PCM sample rate or channel count");
        }
        if (pcmEncoding != PCM_SIGNED_16 && pcmEncoding != PCM_FLOAT_32) {
            throw new IllegalArgumentException("Unsupported PCM encoding");
        }
        if (equalizerType != 0 && equalizerType != 31) {
            throw new IllegalArgumentException("Unsupported official EQ factory");
        }
        bytesPerFrame = channelCount * pcmEncoding;
        nativeHandle = nativeCreate(
                sampleRate, channelCount, pcmEncoding, dynamicBass, clearVoice, equalizerType, 1, 0);
        if (nativeHandle == 0) {
            throw new IllegalStateException("Official bass processor is unavailable");
        }
    }

    /** Creates the official VinylEngine using its default 2010 record preset. */
    public static KugouBassNativeBridge vinyl(
            int sampleRate, int channelCount, int pcmEncoding) {
        return new KugouBassNativeBridge(sampleRate, channelCount, pcmEncoding, 0);
    }

    static KugouBassNativeBridge blackDiamondVinyl(int rate, int channels, int encoding, boolean speaker) {
        return new KugouBassNativeBridge(rate, channels, encoding, speaker ? 1 : 2);
    }

    private KugouBassNativeBridge(int sampleRate, int channelCount, int pcmEncoding, int vinylPreset) {
        // The official owner upsamples low rates and mono before VinylEngine.
        // Accept only formats which can reach the vendor engine unchanged.
        if (sampleRate < 44100 || channelCount != 2 ||
                (pcmEncoding != PCM_SIGNED_16 && pcmEncoding != PCM_FLOAT_32)) {
            throw new UnsupportedOperationException("unsupported_vinyl_pcm");
        }
        bytesPerFrame = channelCount * pcmEncoding;
        nativeHandle = nativeCreate(
                sampleRate, channelCount, pcmEncoding, false, false, 31, 21, vinylPreset);
        if (nativeHandle == 0) {
            throw new IllegalStateException("Official vinyl processor is unavailable");
        }
    }

    /** Changes the two independent boolean parameters on the existing handle. */
    public synchronized void setModes(boolean dynamicBass, boolean clearVoice) {
        requireOpen();
        nativeSetModes(nativeHandle, dynamicBass, clearVoice);
    }

    /**
     * Processes all remaining frames in a writable direct buffer in place.
     * Position and limit stay owned by the caller. No copy or array allocation
     * occurs in the processing call.
     */
    public synchronized void processInPlace(ByteBuffer pcm) {
        requireOpen();
        if (!pcm.isDirect() || pcm.isReadOnly()) {
            throw new IllegalArgumentException("PCM requires a writable direct buffer");
        }
        int byteCount = pcm.remaining();
        if (byteCount % bytesPerFrame != 0) {
            throw new IllegalArgumentException("PCM buffer ends within a frame");
        }
        if (byteCount != 0) {
            nativeProcess(nativeHandle, pcm, pcm.position(), byteCount);
        }
    }

    @Override
    public synchronized void close() {
        if (nativeHandle != 0) {
            nativeDestroy(nativeHandle);
            nativeHandle = 0;
        }
    }

    private void requireOpen() {
        if (nativeHandle == 0) {
            throw new IllegalStateException("Official bass processor is closed");
        }
    }

    private static native long nativeCreate(
            int sampleRate, int channelCount, int pcmEncoding,
            boolean dynamicBass, boolean clearVoice, int equalizerType, int effectType, int vinylPreset);
    private static native void nativeSetModes(
            long handle, boolean dynamicBass, boolean clearVoice);
    private static native void nativeProcess(
            long handle, ByteBuffer pcm, int offset, int byteCount);
    private static native void nativeDestroy(long handle);
}
