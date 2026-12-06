import androidx.media3.common.C;
import androidx.media3.common.audio.AudioProcessor;
import com.ryanheise.just_audio.KugouIsolateNativeBridge;
import com.ryanheise.just_audio.KugouPcmAudioProcessor;
import java.io.ByteArrayOutputStream;
import java.nio.ByteBuffer;
import java.util.Arrays;

/** A focused continuity probe: changing an effect is not a seek/flush. */
public final class KugouPcmSwitch144Probe {
    private static ByteBuffer input(byte[] bytes) {
        ByteBuffer buffer = ByteBuffer.allocateDirect(bytes.length);
        return buffer.put(bytes).flip();
    }

    private static void take(KugouPcmAudioProcessor processor, ByteArrayOutputStream result) {
        ByteBuffer output = processor.getOutput();
        byte[] bytes = new byte[output.remaining()];
        output.get(bytes);
        result.write(bytes, 0, bytes.length);
    }

    public static void main(String[] args) throws Exception {
        KugouIsolateNativeBridge.reset();
        KugouPcmAudioProcessor processor = new KugouPcmAudioProcessor();
        processor.select("A9");
        processor.configure(new AudioProcessor.AudioFormat(48000, 2, C.ENCODING_PCM_16BIT));
        processor.flush();
        // All first-input frames are buffered by the scripted native analysis
        // window. Their bytes must still be delivered on a live effect change.
        byte[] cached = {1, 2, 3, 4, 5, 6, 7, 8};
        KugouIsolateNativeBridge.tail = cached;
        processor.queueInput(input(cached));
        ByteArrayOutputStream actual = new ByteArrayOutputStream();
        take(processor, actual);
        processor.select(null);
        byte[] dry = {21, 22, 23, 24, 25, 26, 27, 28};
        ByteBuffer next = input(dry);
        for (int attempts = 0; next.hasRemaining() && attempts < 4; attempts++) {
            processor.queueInput(next);
            take(processor, actual);
        }
        processor.queueEndOfStream();
        for (int attempts = 0; !processor.isEnded() && attempts < 4; attempts++) take(processor, actual);
        byte[] expected = new byte[cached.length + dry.length];
        System.arraycopy(cached, 0, expected, 0, cached.length);
        System.arraycopy(dry, 0, expected, cached.length, dry.length);
        System.out.println("Live A9 disable: expected=" + expected.length + " bytes, actual=" + actual.size()
                + ", drains=" + KugouIsolateNativeBridge.drainCalls + ", closed=" + KugouIsolateNativeBridge.closed);
        processor.reset();
        if (!Arrays.equals(expected, actual.toByteArray())) {
            throw new AssertionError("Live effect change discarded previously consumed buffered PCM");
        }
        System.out.println("PASS live effect change preserves buffered PCM before new dry input");
    }
}
