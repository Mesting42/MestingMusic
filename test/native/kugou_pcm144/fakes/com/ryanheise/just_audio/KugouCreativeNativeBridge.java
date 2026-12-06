package com.ryanheise.just_audio;

import java.nio.ByteBuffer;

/** Observable JNI boundary for the production decoder policy tests. */
public final class KugouCreativeNativeBridge implements KugouBufferedPcm {
    public static int creates, closes;
    public KugouCreativeNativeBridge(int rate, int channels, int encoding, byte[] profile) {
        creates++;
    }
    @Override public int outputCapacity(int count) { return count; }
    @Override public int process(ByteBuffer input, ByteBuffer output) {
        int count = input.remaining(); output.put(input.duplicate()); return count;
    }
    @Override public int pendingBytes() { return 0; }
    @Override public int drain(ByteBuffer output) { return 0; }
    @Override public void close() { closes++; }
}
