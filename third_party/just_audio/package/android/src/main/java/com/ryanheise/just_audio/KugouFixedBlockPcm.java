package com.ryanheise.just_audio;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/** Owns fixed-window PCM buffering independently of a vendor's native ABI.
 * A kernel always receives one complete window. End-of-stream padding never
 * increases the song duration: only actual retained frames are emitted. */
final class KugouFixedBlockPcm implements KugouBufferedPcm {
    interface Kernel extends AutoCloseable {
        void process(ByteBuffer block);
        @Override void close();
    }
    private final ByteBuffer block;
    private final int frameBytes;
    private final Kernel kernel;
    private boolean closed;

    KugouFixedBlockPcm(int frames, int channels, int encoding, Kernel kernel) {
        if (frames <= 0 || channels != 2 || (encoding != 2 && encoding != 4)) {
            kernel.close();
            throw new IllegalArgumentException("Unsupported fixed-window PCM");
        }
        this.kernel = kernel;
        frameBytes = channels * encoding;
        try {
            block = ByteBuffer.allocateDirect(Math.multiplyExact(frames, frameBytes))
                    .order(ByteOrder.LITTLE_ENDIAN);
        } catch (RuntimeException | OutOfMemoryError error) {
            kernel.close();
            throw error;
        }
    }

    @Override public synchronized int outputCapacity(int inputBytes) {
        requireOpen();
        if (inputBytes < 0 || inputBytes % frameBytes != 0) {
            throw new IllegalArgumentException("Incomplete PCM frame");
        }
        return Math.multiplyExact(Math.addExact(inputBytes, block.position()) /
                block.capacity(), block.capacity());
    }

    @Override public synchronized int process(ByteBuffer input, ByteBuffer output) {
        requireOpen();
        if (!input.isDirect() || !output.isDirect() || output.isReadOnly() ||
                output.remaining() < outputCapacity(input.remaining())) {
            throw new IllegalArgumentException("Invalid fixed-window buffers");
        }
        int start = output.position();
        ByteBuffer remaining = input.duplicate();
        while (remaining.hasRemaining()) {
            int count = Math.min(remaining.remaining(), block.remaining());
            ByteBuffer part = remaining.duplicate();
            part.limit(part.position() + count);
            block.put(part);
            remaining.position(remaining.position() + count);
            if (!block.hasRemaining()) {
                processBlock();
                output.put(block);
                block.clear();
            }
        }
        return output.position() - start;
    }

    private void processBlock() { block.flip(); kernel.process(block); }

    @Override public synchronized int pendingBytes() {
        requireOpen();
        return block.position();
    }

    @Override public synchronized int drain(ByteBuffer output) {
        requireOpen();
        int valid = block.position();
        if (!output.isDirect() || output.isReadOnly() || output.remaining() < valid) {
            throw new IllegalArgumentException("Fixed-window tail capacity");
        }
        if (valid == 0) return 0;
        while (block.hasRemaining()) block.put((byte) 0);
        processBlock();
        block.limit(valid);
        output.put(block);
        block.clear();
        return valid;
    }

    private void requireOpen() {
        if (closed) throw new IllegalStateException("Fixed-window PCM closed");
    }

    @Override public synchronized void close() {
        if (!closed) { closed = true; kernel.close(); }
    }
}
