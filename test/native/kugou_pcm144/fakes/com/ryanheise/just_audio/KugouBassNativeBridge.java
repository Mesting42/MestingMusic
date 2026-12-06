package com.ryanheise.just_audio;

import java.nio.ByteBuffer;

/** Controlled native seam. No vendor DSO or Android runtime is executed. */
public final class KugouBassNativeBridge implements AutoCloseable {
    public static final int PCM_SIGNED_16 = 2;
    public static final int PCM_FLOAT_32 = 4;
    public static int created;
    public static int closed;
    public static boolean failProcess;
    public static boolean failCreate;

    public static void reset() {
        created = 0;
        closed = 0;
        failProcess = false;
        failCreate = false;
    }

    public KugouBassNativeBridge(int rate, int channels, int encoding,
            boolean bass, boolean voice, int equalizer) {
        if (failCreate) throw new IllegalStateException("injected create failure");
        created++;
    }

    public static KugouBassNativeBridge vinyl(int rate, int channels, int encoding) {
        return makeVinyl(rate, channels, encoding);
    }

    static KugouBassNativeBridge blackDiamondVinyl(int rate, int channels, int encoding, boolean speaker) {
        return makeVinyl(rate, channels, encoding);
    }

    private static KugouBassNativeBridge makeVinyl(int rate, int channels, int encoding) {
        return new KugouBassNativeBridge(rate, channels, encoding, false, false, 31);
    }

    public void processInPlace(ByteBuffer pcm) {
        if (pcm.hasRemaining()) pcm.put(pcm.position(), (byte) 0x66);
        if (failProcess) throw new IllegalStateException("injected processing failure");
    }

    @Override public void close() { closed++; }
}
