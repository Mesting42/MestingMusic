package com.ryanheise.just_audio;

import java.nio.ByteBuffer;

/** Scripted boundary for testing selection, independent of the vendor DSP. */
final class KugouPlusNativeBridge implements KugouBufferedPcm {
    KugouPlusNativeBridge(int rate, int encoding, String[] resources) {}
    @Override public int process(ByteBuffer input, ByteBuffer output) {
        int count = input.remaining();
        output.put(input.duplicate());
        return count;
    }
    @Override public int pendingBytes() { return 0; }
    @Override public int drain(ByteBuffer output) { return 0; }
    @Override public void close() {}
}
