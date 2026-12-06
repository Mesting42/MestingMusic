package com.ryanheise.just_audio;

import java.nio.ByteBuffer;

/** Scripted boundary only; no vendor DSP executes in host lifecycle checks. */
public final class KugouLityNativeBridge implements AutoCloseable {
    public static int creates, closes, calls;
    public static boolean speaker;
    public static String irsPath;
    public static void reset() { creates = closes = calls = 0; }
    public static boolean supportsFormat(int rate, int channels, int encoding, boolean onSpeaker) {
        return rate > 0 && channels == 2 && (encoding == 2 || encoding == 4) &&
                (!onSpeaker || rate == 44100 || rate == 48000);
    }
    public KugouLityNativeBridge(int rate, int channels, int encoding, boolean onSpeaker, int eq) {
        creates++;
        speaker = onSpeaker;
    }
    public void processInPlace(ByteBuffer output) { calls++; }
    static KugouLityNativeBridge blackDiamond(int rate, int encoding, boolean onSpeaker, String path) {
        irsPath = path;
        return new KugouLityNativeBridge(rate, 2, encoding, onSpeaker, 31);
    }
    public static KugouLityNativeBridge equalizer(int rate, int channels, int encoding, int eq) {
        return new KugouLityNativeBridge(rate, channels, encoding, false, eq);
    }
    @Override public void close() { closes++; }
}
