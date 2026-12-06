package com.ryanheise.just_audio;

import java.nio.ByteBuffer;

/** Host boundary only: the real JNI DSP is compiled separately for Android. */
public final class KugouArNativeBridge implements KugouBufferedPcm {
    public interface AngleSource { float angle(); }
    public static int creates, closes;
    public static float lastAngle;
    private AngleSource angles = () -> 0;
    public KugouArNativeBridge(int rate, int channels, int encoding) { creates++; }
    public KugouArNativeBridge(int rate, int channels, int encoding, boolean space, AngleSource angles) {
        creates++;
        this.angles = angles;
    }
    @Override public int outputCapacity(int count) { return count; }
    @Override public int process(ByteBuffer input, ByteBuffer output) {
        lastAngle = angles.angle();
        int count = input.remaining(); output.put(input.duplicate()); return count;
    }
    @Override public int pendingBytes() { return 0; }
    @Override public int drain(ByteBuffer output) { return 0; }
    @Override public void close() { closes++; }
}
