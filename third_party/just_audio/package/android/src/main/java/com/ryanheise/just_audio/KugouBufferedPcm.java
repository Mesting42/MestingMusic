package com.ryanheise.just_audio;

import java.nio.ByteBuffer;

/** Common lifecycle for official processors that retain decoded input frames.
 * Process consumes a complete input range and reports produced bytes. Draining
 * returns only retained audio; seeking/format reset closes and discards it. */
public interface KugouBufferedPcm extends AutoCloseable {
    int process(ByteBuffer input, ByteBuffer output);
    /** A fixed-window engine can release frames cached by an earlier call. */
    default int outputCapacity(int inputBytes) { return inputBytes; }
    int pendingBytes();
    int drain(ByteBuffer output);
    @Override void close();
}
