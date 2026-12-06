package android.os;

/** Host equivalent for the decoder's elapsed-time clock. */
public final class SystemClock {
    public static long now;
    public static long elapsedRealtime() { return now; }
}
