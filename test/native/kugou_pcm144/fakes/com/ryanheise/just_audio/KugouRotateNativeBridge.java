package com.ryanheise.just_audio;

import java.nio.ByteBuffer;

/** JNI seam for checking Media3 dispatch; no simulated spatial DSP. */
public final class KugouRotateNativeBridge implements KugouBufferedPcm {
    public static int creates;
    public KugouRotateNativeBridge(int rate, int channels, int encoding) { creates++; }
    @Override public int outputCapacity(int count) { return count; }
    @Override public int process(ByteBuffer input, ByteBuffer output) {
        int count = input.remaining(); output.put(input.duplicate()); return count;
    }
    @Override public int pendingBytes() { return 0; }
    @Override public int drain(ByteBuffer output) { return 0; }
    @Override public void close() {}
}
