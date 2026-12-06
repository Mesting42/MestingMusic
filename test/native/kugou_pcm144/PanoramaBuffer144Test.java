package com.ryanheise.just_audio;

import java.io.ByteArrayOutputStream;
import java.nio.ByteBuffer;
import java.util.Arrays;

/** Runs the production fixed-window buffer, with only its DSP kernel scripted. */
public final class PanoramaBuffer144Test {
    private static final class Kernel implements KugouPanoramaNativeBridge.Kernel {
        int calls, closes;
        final int bytes;
        Kernel(int frames, int encoding) { bytes = frames * 2 * encoding; }
        @Override public void process(ByteBuffer block) {
            if (block.remaining() != bytes) throw new AssertionError("kernel did not receive full window");
            calls++;
            for (int i = 0; i < bytes; i++) block.put(i, (byte) (block.get(i) ^ 0x3a));
        }
        @Override public void close() { closes++; }
    }
    public static void main(String[] args) throws Exception {
        int passed = 0;
        for (int window : new int[]{128, 1024, 2048}) for (int encoding : new int[]{2, 4}) {
            Kernel kernel = new Kernel(window, encoding);
            KugouBufferedPcm engine = window == 2048
                    ? new KugouPanoramaNativeBridge(2, encoding, kernel)
                    : new KugouFixedBlockPcm(window, 2, encoding, kernel);
            ByteArrayOutputStream actual = new ByteArrayOutputStream();
            ByteArrayOutputStream expected = new ByteArrayOutputStream();
            int seed = 0;
            boolean largerThanInput = false;
            for (int frames : new int[]{17, 1000, 2031, 1, 4097, 17000, 51}) {
                int count = frames * 2 * encoding;
                ByteBuffer input = ByteBuffer.allocateDirect(count);
                for (int i = 0; i < count; i++) {
                    byte value = (byte) (seed++ * 13);
                    input.put(value);
                    expected.write((byte) (value ^ 0x3a));
                }
                input.flip();
                int capacity = engine.outputCapacity(count);
                largerThanInput |= capacity > count;
                ByteBuffer output = ByteBuffer.allocateDirect(capacity);
                int produced = engine.process(input, output);
                output.flip();
                if (produced != output.remaining()) throw new AssertionError("output length mismatch");
                byte[] bytes = new byte[produced]; output.get(bytes); actual.write(bytes);
            }
            int tailSize = engine.pendingBytes();
            ByteBuffer tail = ByteBuffer.allocateDirect(tailSize);
            if (engine.drain(tail) != tailSize) throw new AssertionError("lost tail");
            tail.flip(); byte[] last = new byte[tail.remaining()]; tail.get(last); actual.write(last);
            if (!Arrays.equals(expected.toByteArray(), actual.toByteArray())) throw new AssertionError("PCM lost/repeated/reordered");
            if (!largerThanInput) throw new AssertionError("test did not cover larger cached output");
            if (engine.pendingBytes() != 0 || engine.drain(ByteBuffer.allocateDirect(0)) != 0) throw new AssertionError("tail replayed");
            int expectedCalls = (expected.size() + kernel.bytes - 1) / kernel.bytes;
            if (kernel.calls != expectedCalls) throw new AssertionError("wrong fixed-window count");
            engine.close(); engine.close();
            if (kernel.closes != 1) throw new AssertionError("kernel lifecycle mismatch");
            System.out.println("PASS fixed-window exact stream and EOS window=" + window + " encoding=" + encoding);
            passed++;
        }
        System.out.println("Fixed-window buffer host: " + passed + " passed; production buffer, DSP kernel simulated.");
    }
}
