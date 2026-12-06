package com.ryanheise.just_audio;

import java.nio.ByteBuffer;

/** Simulates only the native HiFi boundary for host lifecycle verification. */
final class KugouVirtualizerNativeBridge implements KugouBufferedPcm {
    KugouVirtualizerNativeBridge(int rate, int channels, int encoding) {}
    @Override public int process(ByteBuffer input, ByteBuffer output) {
        int count = input.remaining();
        output.put(input.duplicate());
        return count;
    }
    @Override public int pendingBytes() { return 0; }
    @Override public int drain(ByteBuffer output) { return 0; }
    @Override public void close() {}
}
