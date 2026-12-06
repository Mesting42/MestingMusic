package com.ryanheise.just_audio;

import java.nio.ByteBuffer;
import java.util.ArrayDeque;

/** A scripted variable-output native boundary. Its methods preserve source
 * input positions, matching JNI's direct-buffer access convention. */
public final class KugouIsolateNativeBridge implements KugouBufferedPcm {
    public static final ArrayDeque<byte[]> outputs = new ArrayDeque<>();
    public static byte[] tail = new byte[0];
    public static int created;
    public static int closed;
    public static int processCalls;
    public static int drainCalls;
    public static boolean failProcess;
    public static boolean failDrain;

    public static void reset() {
        outputs.clear();
        tail = new byte[0];
        created = 0;
        closed = 0;
        processCalls = 0;
        drainCalls = 0;
        failProcess = false;
        failDrain = false;
    }

    public KugouIsolateNativeBridge(int rate, int channels, int encoding) { created++; }

    public int process(ByteBuffer input, ByteBuffer output) {
        processCalls++;
        if (failProcess) {
            if (output.hasRemaining()) output.put(output.position(), (byte) 0x55);
            throw new IllegalStateException("injected isolator failure");
        }
        byte[] bytes = outputs.isEmpty() ? new byte[0] : outputs.remove();
        for (int i = 0; i < bytes.length; i++) output.put(output.position() + i, bytes[i]);
        return bytes.length;
    }

    public int pendingBytes() { return tail.length; }

    public int drain(ByteBuffer output) {
        drainCalls++;
        if (failDrain) throw new IllegalStateException("injected tail failure");
        byte[] pending = tail;
        for (int i = 0; i < pending.length; i++) output.put(output.position() + i, pending[i]);
        tail = new byte[0];
        return pending.length;
    }

    @Override public void close() { closed++; }
}
