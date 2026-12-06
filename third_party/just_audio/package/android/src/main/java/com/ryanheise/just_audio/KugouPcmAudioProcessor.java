package com.ryanheise.just_audio;

import android.os.Build;
import androidx.media3.common.C;
import androidx.media3.common.audio.BaseAudioProcessor;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.HashMap;
import java.util.Map;
import java.util.function.LongSupplier;

/**
 * Applies the verified official effect configuration to this decoder's PCM.
 *
 * The renderer owns the native handle and its buffers. Control requests only
 * publish immutable state, so selecting an effect cannot release a handle
 * while Media3 is using it. A flush creates a fresh filter history for seeking
 * or format changes. Unsupported configurations retain ordinary audio.
 */
public final class KugouPcmAudioProcessor extends BaseAudioProcessor {
    private static final class Configuration {
        final long generation;
        final String id;
        final int route;
        final byte[] profile;
        final String[] nativePaths;
        final long expiresAt;

        Configuration(long generation, String id, int route) {
            this(generation, id, route, null, null, 0);
        }

        Configuration(long generation, String id, int route, byte[] profile,
                String[] nativePaths, long expiresAt) {
            this.generation = generation;
            this.id = id;
            this.route = route;
            this.profile = profile;
            this.nativePaths = nativePaths;
            this.expiresAt = expiresAt;
        }
    }

    private volatile Configuration requested = new Configuration(0, null, 0);
    private volatile String failure = "";
    private volatile String appliedId;
    private volatile long processedFrames;
    private long generation = -1;
    private KugouBassNativeBridge effect;
    private KugouLityNativeBridge lity;
    private KugouBufferedPcm buffered;
    private ByteBuffer tail = EMPTY_BUFFER;
    private boolean panoramaExtra;
    private volatile float spaceAngle;
    private final LongSupplier clock;

    public KugouPcmAudioProcessor() { this(android.os.SystemClock::elapsedRealtime); }
    KugouPcmAudioProcessor(LongSupplier clock) { this.clock = clock; }

    public Map<String, Object> select(String id) { return select(id, null, 0); }

    public synchronized Map<String, Object> select(String id, byte[] profile, long validForMs) {
        return select(id, profile, null, validForMs);
    }

    public synchronized Map<String, Object> select(String id, byte[] profile,
            String[] nativePaths, long validForMs) {
        final boolean creative = "A16".equals(id) || "A17".equals(id);
        final boolean blackDiamond = "A14".equals(id);
        final boolean plus = "A18".equals(id);
        final boolean licensed = creative || blackDiamond || plus || "A5".equals(id);
        if (id != null && !"A1".equals(id) && !"A2".equals(id) && !"A3".equals(id) && !"A4".equals(id) &&
                !"A6".equals(id) && !"A7".equals(id) && !"A9".equals(id) &&
                !"A11".equals(id) && !"A12".equals(id) && !licensed) {
            Map<String, Object> rejected = status();
            rejected.put("failure", "unsupported_effect");
            return rejected;
        }
        if ((licensed && validForMs <= 0) || (creative && profile == null) ||
                (blackDiamond && (nativePaths == null || nativePaths.length != 2)) ||
                (plus && (nativePaths == null || nativePaths.length != 3))) {
            Map<String, Object> rejected = status();
            rejected.put("failure", validForMs <= 0 ? "effect_access_expired" : "native_unavailable");
            return rejected;
        }
        requested = new Configuration(requested.generation + 1, id, requested.route,
                creative ? profile : null, nativePaths == null ? null : nativePaths.clone(),
                licensed ? clock.getAsLong() + Math.min(validForMs, 86_400_000L) : 0);
        processedFrames = 0;
        failure = "";
        return status();
    }

    /** Only actual AudioTrack routing callbacks select speaker/headphone DSP.
     * Recreate route-dependent processors on the audio thread at a PCM boundary. */
    public synchronized void routeChanged(int kind) {
        if (kind < 0 || kind > 2 || kind == requested.route) return;
        final boolean dependent = "A1".equals(requested.id) || "A6".equals(requested.id) ||
                "A14".equals(requested.id);
        requested = new Configuration(requested.generation + (dependent ? 1 : 0),
                requested.id, kind, requested.profile, requested.nativePaths, requested.expiresAt);
        if (dependent) { failure = ""; processedFrames = 0; }
    }

    /** Set once before decoding, matching the official low-RAM default. */
    public void configurePanoramaExtra(boolean enabled) { panoramaExtra = enabled; }

    /** Publish pose only; the native AR scene is updated by its audio thread. */
    public void spaceAngleChanged(float angle) {
        if (Float.isFinite(angle)) spaceAngle = angle;
    }

    public Map<String, Object> status() {
        Map<String, Object> result = new HashMap<>();
        result.put("configured", requested.id != null);
        result.put("effectId", requested.id == null ? "" : requested.id);
        result.put("appliedId", appliedId == null ? "" : appliedId);
        result.put("processedFrames", processedFrames);
        result.put("failure", expired(requested) ? "effect_access_expired" : failure);
        return result;
    }

    private boolean expired(Configuration configuration) {
        return configuration.expiresAt > 0 && clock.getAsLong() >= configuration.expiresAt;
    }

    @Override
    protected AudioFormat onConfigure(AudioFormat format) {
        if (format.channelCount < 1 || format.channelCount > 2 ||
                (format.encoding != C.ENCODING_PCM_16BIT &&
                 format.encoding != C.ENCODING_PCM_FLOAT)) {
            if (requested.id != null) failure = "unsupported_pcm";
            return AudioFormat.NOT_SET;
        }
        return format;
    }

    private void releaseEffect() {
        if (effect != null) {
            try {
                effect.close();
            } catch (LinkageError | RuntimeException error) {
                failure = "release_failed";
            }
            effect = null;
        }
        if (buffered != null) {
            try { buffered.close(); }
            catch (LinkageError | RuntimeException error) { failure = "release_failed"; }
            buffered = null;
        }
        if (lity != null) {
            try { lity.close(); }
            catch (LinkageError | RuntimeException error) { failure = "release_failed"; }
            lity = null;
        }
        appliedId = null;
    }

    private void apply(Configuration next) {
        releaseEffect();
        // A new format/seek may recover from an earlier unsupported stream.
        // Keep the failure scoped to the processor being created now.
        failure = "";
        generation = next.generation;
        if (next.id == null) return;
        if (expired(next)) { failure = "effect_access_expired"; return; }
        if ("A1".equals(next.id) || "A6".equals(next.id) || "A14".equals(next.id)) {
            if (next.route == 0) {
                failure = "unknown_output_route";
                return;
            }
            if (inputAudioFormat.channelCount != 2 ||
                    ("A1".equals(next.id) && !KugouLityNativeBridge.supportsFormat(inputAudioFormat.sampleRate,
                    inputAudioFormat.channelCount,
                    inputAudioFormat.encoding == C.ENCODING_PCM_FLOAT ? 4 : 2,
                    next.route == 1))) {
                failure = "unsupported_pcm";
                return;
            }
        }
        // VinylEngine's official owner expands mono and upsamples low rates.
        // Until that conversion is present, keep such PCM unchanged and
        // expose the format limitation instead of claiming it was processed.
        if (("A4".equals(next.id) && (inputAudioFormat.sampleRate != 44100 ||
                inputAudioFormat.channelCount != 2)) ||
                (("A5".equals(next.id) || "A14".equals(next.id) || "A18".equals(next.id)) &&
                (inputAudioFormat.channelCount != 2 ||
                (inputAudioFormat.sampleRate != 44100 && inputAudioFormat.sampleRate != 48000))) ||
                ("A7".equals(next.id) && (inputAudioFormat.sampleRate < 44100 ||
                inputAudioFormat.channelCount != 2)) ||
                (("A9".equals(next.id) || "A11".equals(next.id) || "A12".equals(next.id) || next.profile != null) &&
                inputAudioFormat.channelCount != 2)) {
            failure = "unsupported_pcm";
            return;
        }
        try {
            final int encoding = inputAudioFormat.encoding == C.ENCODING_PCM_FLOAT
                    ? KugouBassNativeBridge.PCM_FLOAT_32
                    : KugouBassNativeBridge.PCM_SIGNED_16;
            if (next.profile != null) {
                buffered = new KugouCreativeNativeBridge(inputAudioFormat.sampleRate,
                        inputAudioFormat.channelCount, encoding, next.profile);
                appliedId = next.id;
                return;
            }
            if ("A4".equals(next.id)) {
                buffered = new KugouRotateNativeBridge(inputAudioFormat.sampleRate,
                        inputAudioFormat.channelCount, encoding);
                appliedId = next.id;
                return;
            }
            if ("A5".equals(next.id)) {
                buffered = new KugouVirtualizerNativeBridge(inputAudioFormat.sampleRate,
                        inputAudioFormat.channelCount, encoding);
                appliedId = next.id;
                return;
            }
            if ("A14".equals(next.id)) {
                final boolean speaker = next.route == 1;
                lity = KugouLityNativeBridge.blackDiamond(inputAudioFormat.sampleRate, encoding,
                        speaker, next.nativePaths[speaker ? 0 : 1]);
                effect = KugouBassNativeBridge.blackDiamondVinyl(inputAudioFormat.sampleRate,
                        inputAudioFormat.channelCount, encoding, speaker);
                appliedId = next.id;
                return;
            }
            if ("A18".equals(next.id)) {
                buffered = new KugouPlusNativeBridge(inputAudioFormat.sampleRate, encoding, next.nativePaths);
                appliedId = next.id;
                return;
            }
            if ("A11".equals(next.id) || "A12".equals(next.id)) {
                buffered = new KugouArNativeBridge(inputAudioFormat.sampleRate,
                        inputAudioFormat.channelCount, encoding, "A12".equals(next.id), () -> spaceAngle);
                appliedId = next.id;
                return;
            }
            if ("A6".equals(next.id)) {
                buffered = new KugouPanoramaNativeBridge(inputAudioFormat.sampleRate,
                        inputAudioFormat.channelCount, encoding, next.route,
                        panoramaExtra, Build.VERSION.SDK_INT >= 29 ? 31 : 0);
                appliedId = next.id;
                return;
            }
            if ("A1".equals(next.id)) {
                lity = new KugouLityNativeBridge(inputAudioFormat.sampleRate,
                        inputAudioFormat.channelCount, encoding, next.route == 1,
                        Build.VERSION.SDK_INT >= 29 ? 31 : 0);
                appliedId = next.id;
                return;
            }
            if ("A9".equals(next.id)) {
                buffered = new KugouIsolateNativeBridge(inputAudioFormat.sampleRate,
                        inputAudioFormat.channelCount, encoding);
                appliedId = next.id;
                return;
            }
            effect = "A7".equals(next.id) ? KugouBassNativeBridge.vinyl(
                    inputAudioFormat.sampleRate, inputAudioFormat.channelCount, encoding)
                    : new KugouBassNativeBridge(
                    inputAudioFormat.sampleRate,
                    inputAudioFormat.channelCount,
                    encoding,
                    "A2".equals(next.id), "A3".equals(next.id),
                    Build.VERSION.SDK_INT >= 29 ? 31 : 0);
            appliedId = next.id;
        } catch (LinkageError | RuntimeException error) {
            failure = "native_unavailable";
            releaseEffect();
        }
    }

    @Override
    public void queueInput(ByteBuffer input) {
        if (!input.hasRemaining() || hasPendingOutput() || tail.hasRemaining()) return;
        Configuration next = requested;
        if (generation != next.generation || (appliedId != null && expired(next))) {
            // A selection change keeps the same song timeline. Release the
            // previous isolator only after outputting its cached frames; a
            // seek/format flush intentionally discards the old timeline.
            if (buffered != null && failure.isEmpty()) {
                try { tail = drainBuffered(); }
                catch (LinkageError | RuntimeException error) {
                    failure = "process_failed";
                    tail = EMPTY_BUFFER;
                }
            }
            apply(next);
            if (tail.hasRemaining()) return; // leave input for the next call
        }
        final int start = input.position();
        final int bytes = input.remaining();
        final int capacity = buffered == null ? bytes : Math.max(bytes, buffered.outputCapacity(bytes));
        ByteBuffer output = replaceOutputBuffer(capacity).order(ByteOrder.LITTLE_ENDIAN);
        try {
            if (buffered != null && failure.isEmpty()) {
                // The official isolator consumes all input, but its analysis
                // window can produce fewer frames. Preserve that latency.
                int written = buffered.process(input, output);
                input.position(input.limit());
                output.position(0).limit(written);
                processedFrames += written / inputAudioFormat.bytesPerFrame;
            } else {
                output.put(input).flip();
                if (!failure.isEmpty() || (effect == null && lity == null)) return;
                if (lity != null) lity.processInPlace(output);
                // The official playback chain lists V4A before VinylEngine.
                if (effect != null) effect.processInPlace(output);
                processedFrames += bytes / inputAudioFormat.bytesPerFrame;
            }
        } catch (LinkageError | RuntimeException error) {
            // The input remains untouched. If a Java-level processor failure
            // occurs after an incomplete operation, restore its original PCM.
            failure = "process_failed";
            releaseEffect();
            ByteBuffer original = input.duplicate();
            original.position(start);
            original.limit(start + bytes);
            output.clear();
            output.put(original).flip();
            // A failed variable-length processor may not have advanced input.
            // The dry fallback is already output, so consume that range once.
            input.position(start + bytes);
        }
    }

    @Override
    protected void onQueueEndOfStream() {
        if (buffered == null || !failure.isEmpty()) return;
        try {
            // Keep tail separate from BaseAudioProcessor's pending output:
            // queueEndOfStream may arrive before the last output was read.
            ByteBuffer ending = drainBuffered();
            if (ending.hasRemaining()) {
                processedFrames += ending.remaining() / inputAudioFormat.bytesPerFrame;
                tail = ending;
            }
        } catch (LinkageError | RuntimeException error) {
            failure = "process_failed";
            tail = EMPTY_BUFFER;
            releaseEffect();
        }
    }

    private ByteBuffer drainBuffered() {
        int bytes = buffered.pendingBytes();
        if (bytes == 0) return EMPTY_BUFFER;
        ByteBuffer result = ByteBuffer.allocateDirect(bytes).order(ByteOrder.LITTLE_ENDIAN);
        int written = buffered.drain(result);
        result.position(0).limit(written);
        return result;
    }

    @Override
    public ByteBuffer getOutput() {
        ByteBuffer output = super.getOutput();
        if (output.hasRemaining()) return output;
        ByteBuffer result = tail;
        tail = EMPTY_BUFFER;
        return result;
    }

    @Override
    public boolean isEnded() { return !tail.hasRemaining() && super.isEnded(); }

    @Override
    @SuppressWarnings("deprecation")
    protected void onFlush() {
        releaseEffect();
        generation = -1;
        processedFrames = 0;
        tail = EMPTY_BUFFER;
    }

    @Override
    protected void onReset() {
        onFlush();
    }
}
