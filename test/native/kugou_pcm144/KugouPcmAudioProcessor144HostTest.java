import androidx.media3.common.C;
import androidx.media3.common.audio.AudioProcessor;
import com.ryanheise.just_audio.KugouBassNativeBridge;
import com.ryanheise.just_audio.KugouIsolateNativeBridge;
import com.ryanheise.just_audio.KugouLityNativeBridge;
import com.ryanheise.just_audio.KugouPcmAudioProcessor;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Arrays;

/** Production processor + real Media3 buffer lifecycle + scripted JNI seams. */
public final class KugouPcmAudioProcessor144HostTest {
    private interface Case { void run() throws Exception; }
    private static int passed;
    private static int failed;

    private static void test(String name, Case action) {
        KugouBassNativeBridge.reset();
        KugouIsolateNativeBridge.reset();
        KugouLityNativeBridge.reset();
        try {
            action.run();
            passed++;
            System.out.println("PASS " + name);
        } catch (Throwable error) {
            failed++;
            System.out.println("FAIL " + name + " -> " + error);
        }
    }

    private static void check(boolean value, String message) {
        if (!value) throw new AssertionError(message);
    }

    private static byte[] bytes(int count, int seed) {
        byte[] result = new byte[count];
        for (int i = 0; i < count; i++) result[i] = (byte) (i * 13 + seed);
        return result;
    }

    private static ByteBuffer input(byte[] bytes) {
        ByteBuffer input = ByteBuffer.allocateDirect(bytes.length).order(ByteOrder.LITTLE_ENDIAN);
        input.put(bytes).flip();
        return input;
    }

    private static byte[] output(KugouPcmAudioProcessor processor) {
        ByteBuffer buffer = processor.getOutput();
        byte[] result = new byte[buffer.remaining()];
        buffer.get(result);
        return result;
    }

    private static void equal(byte[] expected, byte[] actual) {
        check(Arrays.equals(expected, actual), "wrong PCM bytes, expected=" + expected.length + " actual=" + actual.length);
    }

    private static long frames(KugouPcmAudioProcessor processor) {
        return ((Number) processor.status().get("processedFrames")).longValue();
    }

    private static KugouPcmAudioProcessor processor(String id, int rate, int channels, int encoding) throws Exception {
        KugouPcmAudioProcessor processor = new KugouPcmAudioProcessor();
        processor.select(id);
        processor.configure(new AudioProcessor.AudioFormat(rate, channels, encoding));
        processor.flush();
        return processor;
    }

    public static void main(String[] args) throws Exception {
        for (int encoding : new int[] { C.ENCODING_PCM_16BIT, C.ENCODING_PCM_FLOAT }) {
            final int frameBytes = encoding == C.ENCODING_PCM_16BIT ? 4 : 8;
            test("cached zero-output consumes input without audible-frame credit encoding=" + encoding, () -> {
                KugouPcmAudioProcessor processor = processor("A9", 48000, 2, encoding);
                ByteBuffer source = input(bytes(8 * frameBytes, 9));
                processor.queueInput(source);
                check(!source.hasRemaining(), "zero-output input must be consumed");
                equal(new byte[0], output(processor));
                check(frames(processor) == 0, "cached input must not count as processed output");
                processor.queueInput(AudioProcessor.EMPTY_BUFFER);
                equal(new byte[0], output(processor));
                processor.reset();
            });
            test("partial native output keeps exact length and data encoding=" + encoding, () -> {
                KugouPcmAudioProcessor processor = processor("A9", 48000, 2, encoding);
                byte[] expected = bytes(3 * frameBytes, 23);
                KugouIsolateNativeBridge.outputs.add(expected);
                ByteBuffer source = input(bytes(12 * frameBytes, 7));
                processor.queueInput(source);
                equal(expected, output(processor));
                check(!source.hasRemaining(), "input must be fully consumed despite shorter output");
                check(frames(processor) == 3, "only produced output frames count");
                processor.reset();
            });
            test("EOS retains unread output before separately draining tail encoding=" + encoding, () -> {
                KugouPcmAudioProcessor processor = processor("A9", 48000, 2, encoding);
                byte[] first = bytes(3 * frameBytes, 43);
                byte[] tail = bytes(2 * frameBytes, 71);
                KugouIsolateNativeBridge.outputs.add(first);
                KugouIsolateNativeBridge.tail = tail;
                processor.queueInput(input(bytes(8 * frameBytes, 3)));
                processor.queueEndOfStream();
                check(!processor.isEnded(), "pending output/tail cannot end stream");
                equal(first, output(processor));
                check(!processor.isEnded(), "tail must remain after primary output");
                equal(tail, output(processor));
                check(processor.isEnded(), "EOS must finish after both outputs were taken");
                check(frames(processor) == 5, "tail output contributes only actual frames");
                check(KugouIsolateNativeBridge.drainCalls == 1, "drain called exactly once");
                equal(new byte[0], output(processor));
                processor.reset();
            });
        }
        test("queueInput does not overwrite unread output or consume the next input", () -> {
            KugouPcmAudioProcessor processor = processor("A9", 48000, 2, C.ENCODING_PCM_16BIT);
            byte[] first = bytes(8, 1);
            KugouIsolateNativeBridge.outputs.add(first);
            processor.queueInput(input(bytes(16, 2)));
            ByteBuffer next = input(bytes(20, 3));
            processor.queueInput(next);
            check(next.position() == 0, "backpressure must preserve next input position");
            check(KugouIsolateNativeBridge.processCalls == 1, "native must not process while output is pending");
            equal(first, output(processor));
            processor.reset();
        });
        test("live selection drains previous cache without crediting it to the new effect", () -> {
            KugouPcmAudioProcessor processor = processor("A9", 48000, 2, C.ENCODING_PCM_16BIT);
            byte[] first = bytes(4, 5);
            byte[] tail = bytes(8, 6);
            KugouIsolateNativeBridge.outputs.add(first);
            KugouIsolateNativeBridge.tail = tail;
            processor.queueInput(input(bytes(12, 4)));
            processor.select("A2");
            ByteBuffer next = input(bytes(12, 7));
            processor.queueInput(next);
            check(next.position() == 0, "unread primary output must block live selection input");
            equal(first, output(processor));
            processor.queueInput(next);
            check(next.position() == 0, "draining old cache cannot consume new input");
            check("A2".equals(processor.status().get("appliedId")), "new effect must be installed");
            check(frames(processor) == 0, "old A9 tail must not count toward selected A2");
            processor.queueInput(next);
            check(next.position() == 0, "unread tail must apply backpressure");
            equal(tail, output(processor));
            processor.queueInput(next);
            byte[] expected = bytes(12, 7);
            expected[0] = 0x66;
            equal(expected, output(processor));
            check(!next.hasRemaining(), "new input must be consumed after old tail is taken");
            check(frames(processor) == 3, "new effect can count only its own output");
            check(KugouIsolateNativeBridge.drainCalls == 1, "live selection must drain once");
            processor.reset();
        });
        test("live disable preserves cached output before dry input and keeps frame credit zero", () -> {
            KugouPcmAudioProcessor processor = processor("A9", 48000, 2, C.ENCODING_PCM_16BIT);
            byte[] tail = bytes(8, 31);
            KugouIsolateNativeBridge.tail = tail;
            processor.queueInput(input(bytes(16, 2)));
            equal(new byte[0], output(processor));
            processor.select(null);
            ByteBuffer next = input(bytes(12, 51));
            processor.queueInput(next);
            check(next.position() == 0, "live disable must keep new dry input pending");
            equal(tail, output(processor));
            processor.queueInput(next);
            equal(bytes(12, 51), output(processor));
            check(frames(processor) == 0, "disabled effect cannot claim old tail or dry frames");
            processor.reset();
        });
        test("flush discards old tail, closes the old engine and recreates it", () -> {
            KugouPcmAudioProcessor processor = processor("A9", 48000, 2, C.ENCODING_PCM_16BIT);
            KugouIsolateNativeBridge.outputs.add(bytes(4, 9));
            KugouIsolateNativeBridge.tail = bytes(12, 12);
            processor.queueInput(input(bytes(16, 5)));
            processor.queueEndOfStream();
            processor.flush();
            equal(new byte[0], output(processor));
            check(frames(processor) == 0, "flush must reset audible-frame counter");
            check(KugouIsolateNativeBridge.closed == 1, "old engine must close");
            KugouIsolateNativeBridge.tail = new byte[0];
            byte[] replacement = bytes(8, 81);
            KugouIsolateNativeBridge.outputs.add(replacement);
            processor.queueInput(input(bytes(16, 6)));
            equal(replacement, output(processor));
            check(KugouIsolateNativeBridge.created == 2, "new input must recreate filter state");
            processor.reset();
        });
        for (int[] format : new int[][] {{48000, 1}, {22050, 2}}) {
            test("unsupported Vinyl format retains ordinary audio rate=" + format[0] + " channels=" + format[1], () -> {
                KugouPcmAudioProcessor processor = processor("A7", format[0], format[1], C.ENCODING_PCM_16BIT);
                byte[] expected = bytes(format[1] * 2 * 8, 21);
                processor.queueInput(input(expected));
                equal(expected, output(processor));
                check(frames(processor) == 0, "unsupported PCM cannot count as processed");
                check("unsupported_pcm".equals(processor.status().get("failure")), "missing truthful format failure");
                check(KugouBassNativeBridge.created == 0, "unsupported format cannot enter vendor bridge");
                processor.reset();
            });
        }
        test("unsupported mono Isolate preserves input and recovers after stereo format change", () -> {
            KugouPcmAudioProcessor processor = processor("A9", 48000, 1, C.ENCODING_PCM_16BIT);
            byte[] expected = bytes(16, 91);
            processor.queueInput(input(expected));
            equal(expected, output(processor));
            check("unsupported_pcm".equals(processor.status().get("failure")), "mono must expose limitation");
            processor.configure(new AudioProcessor.AudioFormat(48000, 2, C.ENCODING_PCM_16BIT));
            processor.flush();
            KugouIsolateNativeBridge.outputs.add(bytes(8, 45));
            processor.queueInput(input(bytes(16, 64)));
            equal(bytes(8, 45), output(processor));
            check("".equals(processor.status().get("failure")), "valid new format must clear old failure");
            check(frames(processor) == 2, "recovered processor must count valid output");
            processor.reset();
        });
        test("native creation failure preserves and consumes ordinary input", () -> {
            KugouBassNativeBridge.failCreate = true;
            KugouPcmAudioProcessor processor = processor("A7", 48000, 2, C.ENCODING_PCM_16BIT);
            byte[] expected = bytes(16, 8);
            ByteBuffer source = input(expected);
            processor.queueInput(source);
            equal(expected, output(processor));
            check(!source.hasRemaining(), "creation failure bypass must consume input");
            check("native_unavailable".equals(processor.status().get("failure")), "creation failure status lost");
            processor.reset();
        });
        test("in-place exception restores pristine PCM and consumes source", () -> {
            KugouBassNativeBridge.failProcess = true;
            KugouPcmAudioProcessor processor = processor("A7", 48000, 2, C.ENCODING_PCM_16BIT);
            byte[] expected = bytes(16, 8);
            ByteBuffer source = input(expected);
            processor.queueInput(source);
            equal(expected, output(processor));
            check(!source.hasRemaining(), "in-place failure fallback must consume input");
            check(frames(processor) == 0, "failed processing cannot receive frame credit");
            check("process_failed".equals(processor.status().get("failure")), "processing failure status lost");
            processor.reset();
        });
        test("variable-output exception restores pristine PCM and consumes source", () -> {
            KugouIsolateNativeBridge.failProcess = true;
            KugouPcmAudioProcessor processor = processor("A9", 48000, 2, C.ENCODING_PCM_16BIT);
            byte[] expected = bytes(16, 8);
            ByteBuffer source = input(expected);
            processor.queueInput(source);
            equal(expected, output(processor));
            check(!source.hasRemaining(), "variable-output failure fallback must consume input exactly once");
            check(frames(processor) == 0, "failed variable output cannot count frames");
            check("process_failed".equals(processor.status().get("failure")), "processing failure status lost");
            processor.reset();
        });
        test("EOS drain failure retains already queued ordinary output", () -> {
            KugouPcmAudioProcessor processor = processor("A9", 48000, 2, C.ENCODING_PCM_16BIT);
            byte[] expected = bytes(12, 42);
            KugouIsolateNativeBridge.outputs.add(expected);
            KugouIsolateNativeBridge.tail = bytes(8, 5);
            KugouIsolateNativeBridge.failDrain = true;
            processor.queueInput(input(bytes(20, 6)));
            processor.queueEndOfStream();
            equal(expected, output(processor));
            equal(new byte[0], output(processor));
            check(processor.isEnded(), "failed drain must not leave EOS stuck");
            processor.reset();
        });
        test("route callback keeps route-independent isolate cache and output credit", () -> {
            KugouPcmAudioProcessor processor = processor("A9", 48000, 2, C.ENCODING_PCM_16BIT);
            KugouIsolateNativeBridge.outputs.add(bytes(8, 11));
            processor.queueInput(input(bytes(16, 32)));
            equal(bytes(8, 11), output(processor));
            processor.routeChanged(2);
            KugouIsolateNativeBridge.outputs.add(bytes(4, 19));
            processor.queueInput(input(bytes(12, 44)));
            equal(bytes(4, 19), output(processor));
            check(frames(processor) == 3, "headphone routing must not reset isolate output credit");
            processor.reset();
        });
        test("A1 waits for a confirmed route then rebuilds only on route change", () -> {
            KugouPcmAudioProcessor processor = processor("A1", 48000, 2, C.ENCODING_PCM_16BIT);
            byte[] pcm = bytes(16, 29);
            processor.queueInput(input(pcm));
            equal(pcm, output(processor));
            check("unknown_output_route".equals(processor.status().get("failure")), "unknown route not reported");
            check(frames(processor) == 0 && KugouLityNativeBridge.creates == 0, "unconfirmed route cannot process");
            processor.routeChanged(1);
            processor.queueInput(input(pcm));
            output(processor);
            check(KugouLityNativeBridge.speaker && frames(processor) == 4, "speaker route not selected");
            processor.routeChanged(1);
            processor.queueInput(input(pcm));
            output(processor);
            check(KugouLityNativeBridge.creates == 1 && frames(processor) == 8, "same route rebuilt processor");
            processor.routeChanged(2);
            processor.queueInput(input(pcm));
            output(processor);
            check(!KugouLityNativeBridge.speaker && frames(processor) == 4, "headphone route not selected");
            check(KugouLityNativeBridge.creates == 2 && KugouLityNativeBridge.closes == 1, "old route not closed");
            processor.reset();
        });
        test("A1 unsupported speaker rate recovers after confirmed headphone route", () -> {
            KugouPcmAudioProcessor processor = processor("A1", 96000, 2, C.ENCODING_PCM_FLOAT);
            processor.routeChanged(1);
            byte[] pcm = bytes(32, 14);
            processor.queueInput(input(pcm));
            equal(pcm, output(processor));
            check("unsupported_pcm".equals(processor.status().get("failure")), "speaker rate limitation lost");
            processor.routeChanged(2);
            processor.queueInput(input(pcm));
            output(processor);
            check("".equals(processor.status().get("failure")) && frames(processor) == 4, "headphone format did not recover");
            processor.reset();
        });
        test("A11 dispatches stereo float and stays stable across output routes", () -> {
            int created = com.ryanheise.just_audio.KugouArNativeBridge.creates;
            KugouPcmAudioProcessor processor = processor("A11", 48000, 2, C.ENCODING_PCM_FLOAT);
            byte[] pcm = bytes(40, 19);
            processor.queueInput(input(pcm));
            equal(pcm, output(processor));
            processor.routeChanged(2);
            processor.queueInput(input(pcm));
            equal(pcm, output(processor));
            check(frames(processor) == 10, "concert output frame accounting changed");
            check(com.ryanheise.just_audio.KugouArNativeBridge.creates == created + 1,
                    "concert must not recreate a route-independent engine");
            processor.reset();
        });
        test("A11 mono retains dry input and recovers on stereo format", () -> {
            KugouPcmAudioProcessor processor = processor("A11", 44100, 1, C.ENCODING_PCM_16BIT);
            byte[] pcm = bytes(16, 18);
            processor.queueInput(input(pcm));
            equal(pcm, output(processor));
            check(frames(processor) == 0 && "unsupported_pcm".equals(processor.status().get("failure")),
                    "unverified mono format entered the concert engine");
            processor.configure(new AudioProcessor.AudioFormat(44100, 2, C.ENCODING_PCM_16BIT));
            processor.flush();
            processor.queueInput(input(pcm));
            equal(pcm, output(processor));
            check(frames(processor) == 4 && "".equals(processor.status().get("failure")),
                    "concert did not recover on supported PCM");
            processor.reset();
        });
        test("A12 applies pose changes without recreating buffered audio", () -> {
            int created = com.ryanheise.just_audio.KugouArNativeBridge.creates;
            KugouPcmAudioProcessor processor = processor("A12", 48000, 2, C.ENCODING_PCM_16BIT);
            byte[] pcm = bytes(16, 29);
            processor.spaceAngleChanged(70);
            processor.queueInput(input(pcm));
            equal(pcm, output(processor));
            check(com.ryanheise.just_audio.KugouArNativeBridge.lastAngle == 70, "space angle did not reach renderer");
            processor.spaceAngleChanged(110);
            processor.routeChanged(2);
            processor.queueInput(input(pcm));
            equal(pcm, output(processor));
            check(com.ryanheise.just_audio.KugouArNativeBridge.lastAngle == 110 && frames(processor) == 8,
                    "pose update lost PCM or frame credit");
            check(com.ryanheise.just_audio.KugouArNativeBridge.creates == created + 1,
                    "pose changes must not reset the scene history");
            processor.reset();
        });
        test("A4 dispatches the verified rate and preserves frame accounting", () -> {
            KugouPcmAudioProcessor processor = processor("A4", 44100, 2, C.ENCODING_PCM_FLOAT);
            byte[] pcm = bytes(32, 22);
            processor.queueInput(input(pcm));
            equal(pcm, output(processor));
            check(frames(processor) == 4 && "A4".equals(processor.status().get("appliedId")),
                    "rotation was not selected");
            processor.reset();
        });
        test("A4 unconverted rate stays dry instead of rotating at the wrong speed", () -> {
            int created = com.ryanheise.just_audio.KugouRotateNativeBridge.creates;
            KugouPcmAudioProcessor processor = processor("A4", 48000, 2, C.ENCODING_PCM_16BIT);
            byte[] pcm = bytes(16, 18);
            processor.queueInput(input(pcm));
            equal(pcm, output(processor));
            check(frames(processor) == 0 && "unsupported_pcm".equals(processor.status().get("failure")),
                    "rotation used an unverified rate");
            check(com.ryanheise.just_audio.KugouRotateNativeBridge.creates == created,
                    "unsupported rate reached vendor code");
            processor.reset();
        });
        test("Black Diamond rebuilds both stages for the real output route", () -> {
            KugouPcmAudioProcessor processor = processor("A2", 48000, 2, C.ENCODING_PCM_16BIT);
            check("native_unavailable".equals(processor.select("A14", null, 1000).get("failure")),
                    "unavailable room responses were accepted");
            processor.select("A14", null, new String[]{"speaker.irs", "headset.irs"}, 1000);
            byte[] pcm = bytes(16, 24);
            processor.queueInput(input(pcm));
            equal(pcm, output(processor));
            check("unknown_output_route".equals(processor.status().get("failure")),
                    "a room response was guessed before routing completed");
            processor.routeChanged(1);
            processor.queueInput(input(pcm));
            output(processor);
            check("speaker.irs".equals(KugouLityNativeBridge.irsPath) && frames(processor) == 4,
                    "speaker route did not apply the matching profile");
            processor.routeChanged(2);
            processor.queueInput(input(pcm));
            output(processor);
            check("headset.irs".equals(KugouLityNativeBridge.irsPath) && frames(processor) == 4,
                    "changing route did not rebuild the official profile");
            processor.reset();
        });
        test("3D Liyin Plus requires all pinned resources and a current lease", () -> {
            KugouPcmAudioProcessor processor = processor("A2", 44100, 2, C.ENCODING_PCM_FLOAT);
            check("effect_access_expired".equals(processor.select("A18").get("failure")),
                    "Plus was accepted without entitlement");
            check("native_unavailable".equals(processor.select("A18", null,
                    new String[]{"model"}, 1000).get("failure")), "incomplete Plus resources");
            processor.select("A18", null, new String[]{"model", "inference", "separator"}, 1000);
            byte[] pcm = bytes(32, 25);
            processor.queueInput(input(pcm));
            equal(pcm, output(processor));
            check("A18".equals(processor.status().get("appliedId")) && frames(processor) == 4,
                    "Plus did not reach the matching renderer");
            processor.reset();
        });
        test("CreativeCore requires a profile and stops when the exact lease expires", () -> {
            android.os.SystemClock.now = 1000;
            int creates = com.ryanheise.just_audio.KugouCreativeNativeBridge.creates;
            int closes = com.ryanheise.just_audio.KugouCreativeNativeBridge.closes;
            KugouPcmAudioProcessor processor = processor("A2", 48000, 2, C.ENCODING_PCM_16BIT);
            check("effect_access_expired".equals(processor.select("A17").get("failure")),
                    "selection without an account lease reached the renderer");
            check("native_unavailable".equals(processor.select("A17", null, 100).get("failure")),
                    "a missing profile was accepted");
            check("".equals(processor.select("A17", new byte[]{1}, 100).get("failure")),
                    "the confirmed creative recipe was rejected");
            byte[] pcm = bytes(16, 27);
            processor.queueInput(input(pcm));
            equal(pcm, output(processor));
            check("A17".equals(processor.status().get("appliedId")) && frames(processor) == 4,
                    "creative processing did not reach the renderer");
            android.os.SystemClock.now = 1100;
            processor.queueInput(input(pcm));
            equal(pcm, output(processor));
            check("effect_access_expired".equals(processor.status().get("failure")),
                    "expired playback was still reported as active");
            check(com.ryanheise.just_audio.KugouCreativeNativeBridge.creates == creates + 1 &&
                    com.ryanheise.just_audio.KugouCreativeNativeBridge.closes == closes + 1,
                    "expiry reopened the vendor DSP or failed to release it");
            processor.reset();
        });
        System.out.println("Kugou PCM host regression: " + passed + " passed, " + failed +
                " failed; production processor, Media3 1.9.2 lifecycle, native boundary simulated.");
        if (failed != 0) System.exit(1);
    }
}
