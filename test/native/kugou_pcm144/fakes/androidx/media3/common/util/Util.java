package androidx.media3.common.util;

/** Replaces only Android-dependent utility initialization. AudioProcessor,
 * AudioFormat, BaseAudioProcessor and EMPTY_BUFFER come from Media3 1.9.2. */
public final class Util {
    public static boolean isEncodingLinearPcm(int encoding) {
        return encoding == 2 || encoding == 4;
    }

    public static int getPcmFrameSize(int encoding, int channels) {
        return channels * (encoding == 2 ? 2 : 4);
    }
}
