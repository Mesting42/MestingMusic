package com.ryanheise.just_audio;

import java.nio.ByteBuffer;

/**
 * Owns the official A1 3D Liyin PCM chain for one immutable output route.
 *
 * The caller supplies the actual speaker/headset route and recreates this
 * object whenever the route or PCM format changes. It runs the pinned EQ
 * followed by vendor WYF for headphones or vendor V4A for the speaker. No
 * local approximation of the selected vendor engine is used.
 */
public final class KugouLityNativeBridge implements AutoCloseable {
    public static final int PCM_SIGNED_16 = 2;
    public static final int PCM_FLOAT_32 = 4;

    /** Original bundled 20.8.8 speaker preset retained for release auditing. */
    public static final String SPEAKER_PROFILE_ASSET = "kugou_effect_runtime/3d_output2.vpf";
    public static final String SPEAKER_PROFILE_SHA256 =
            "ef9cdd54bea9bee041c3272cde4c942e7cb502e790b68d7b9a83d0ffee2ae52f";

    static {
        System.loadLibrary("mesting_kugou_bass");
    }

    private final int bytesPerFrame;
    private final boolean speaker;
    private long nativeHandle;

    static KugouLityNativeBridge blackDiamond(int rate, int encoding, boolean speaker, String path) {
        return new KugouLityNativeBridge(rate, encoding, speaker, path);
    }

    private KugouLityNativeBridge(int rate, int encoding, boolean speaker, String path) {
        bytesPerFrame = 2 * encoding;
        this.speaker = speaker;
        nativeHandle = nativeCreateBlackDiamond(rate, encoding, path);
        if (nativeHandle == 0) throw new IllegalStateException("Official A14 processor unavailable");
    }

    /** Uses the current official default IIR10 factory (31). */
    public KugouLityNativeBridge(
            int sampleRate, int channelCount, int pcmEncoding, boolean speaker) {
        this(sampleRate, channelCount, pcmEncoding, speaker, 31);
    }

    /**
     * Creates a fresh chain with an explicit route and official EQ factory.
     * The caller can select legacy IIR factory 0 below the official default
     * SDK threshold 29. V4A natively consumes 44.1/48kHz stereo; other speaker
     * formats require the original owner's separate resampler and are refused.
     */
    public KugouLityNativeBridge(
            int sampleRate, int channelCount, int pcmEncoding, boolean speaker,
            int equalizerType) {
        this(sampleRate, channelCount, pcmEncoding, speaker, equalizerType, false);
    }

    /** Shared n.t EQ prefix for the official A6 speaker chain, with neutral BV. */
    public static KugouLityNativeBridge equalizer(
            int sampleRate, int channelCount, int pcmEncoding, int equalizerType) {
        return new KugouLityNativeBridge(sampleRate, channelCount, pcmEncoding,
                false, equalizerType, true);
    }

    private KugouLityNativeBridge(int sampleRate, int channelCount, int pcmEncoding,
            boolean speaker, int equalizerType, boolean equalizerOnly) {
        if (!supportsFormat(sampleRate, channelCount, pcmEncoding, speaker)) {
            throw new UnsupportedOperationException("unsupported_lity_pcm");
        }
        if (equalizerType != 0 && equalizerType != 31) {
            throw new IllegalArgumentException("Unsupported official EQ factory");
        }
        bytesPerFrame = channelCount * pcmEncoding;
        this.speaker = speaker;
        nativeHandle = nativeCreate(
                sampleRate, channelCount, pcmEncoding, speaker, equalizerType, equalizerOnly);
        if (nativeHandle == 0) {
            throw new IllegalStateException("Official A1 processor is unavailable");
        }
    }

    /** Checks the formats this bridge can feed unchanged into the real engine. */
    public static boolean supportsFormat(
            int sampleRate, int channelCount, int pcmEncoding, boolean speaker) {
        return sampleRate > 0 && channelCount == 2 &&
                (pcmEncoding == PCM_SIGNED_16 || pcmEncoding == PCM_FLOAT_32) &&
                (!speaker || sampleRate == 44100 || sampleRate == 48000);
    }

    /** Exposes the pinned route so an owner can detect and rebuild on changes. */
    public boolean isSpeaker() {
        return speaker;
    }

    /**
     * Processes whole interleaved frames in place without moving position or
     * limit. Synchronization keeps lifecycle calls from racing vendor state;
     * the Media3 audio thread remains the normal owner of this instance.
     */
    public synchronized void processInPlace(ByteBuffer pcm) {
        requireOpen();
        if (!pcm.isDirect() || pcm.isReadOnly()) {
            throw new IllegalArgumentException("PCM requires a writable direct buffer");
        }
        if (pcm.position() % bytesPerFrame != 0 || pcm.remaining() % bytesPerFrame != 0) {
            throw new IllegalArgumentException("PCM buffer begins or ends within a frame");
        }
        if (pcm.hasRemaining()) {
            nativeProcess(nativeHandle, pcm, pcm.position(), pcm.remaining());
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
            throw new IllegalStateException("Official A1 processor is closed");
        }
    }

    private static native long nativeCreate(
            int sampleRate, int channelCount, int pcmEncoding, boolean speaker,
            int equalizerType, boolean equalizerOnly);
    private static native long nativeCreateBlackDiamond(int rate, int encoding, String path);
    private static native void nativeProcess(
            long handle, ByteBuffer pcm, int offset, int byteCount);
    private static native void nativeDestroy(long handle);
}
