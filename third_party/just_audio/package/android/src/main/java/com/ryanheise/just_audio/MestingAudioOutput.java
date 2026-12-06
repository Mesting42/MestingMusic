package com.ryanheise.just_audio;

import android.media.AudioDeviceInfo;
import android.media.AudioRouting;
import android.media.AudioTrack;
import android.os.Handler;
import android.os.Looper;
import androidx.media3.exoplayer.ExoPlayer;
import java.util.concurrent.ConcurrentHashMap;

/** Per-owner access to Media3's actual track, without probing players or hidden APIs.
 * Native requests, confirmed routes and paused preferences remain distinct. */
public final class MestingAudioOutput {
    public interface ProcessorRouteObserver { void changed(int kind); }
    private static final Handler MAIN = new Handler(Looper.getMainLooper());
    private static final ConcurrentHashMap<String, Entry> OWNERS = new ConcurrentHashMap<>();

    private static final class Entry {
        volatile AudioTrack track;
        ExoPlayer player;
        volatile AudioDeviceInfo preferred;
        volatile Runnable observer;
        volatile ProcessorRouteObserver processorObserver;
        AudioRouting.OnRoutingChangedListener routeListener;
    }

    private static Entry entry(String owner) {
        return OWNERS.computeIfAbsent(owner, key -> new Entry());
    }

    private static void publish(Entry entry) {
        MAIN.post(() -> {
            ProcessorRouteObserver processor = entry.processorObserver;
            if (processor != null) {
                AudioDeviceInfo device = null;
                AudioTrack current = entry.track;
                try { if (current != null) device = current.getRoutedDevice(); }
                catch (IllegalStateException ignored) { /* Track released during routing. */ }
                processor.changed(processorRoute(device));
            }
            if (entry.observer != null) entry.observer.run();
        });
    }

    /** 0 is unknown, 1 is the built-in speaker, 2 is a confirmed headphone.
     * Available/paired devices and paused preferences do not establish a route. */
    private static int processorRoute(AudioDeviceInfo device) {
        if (device == null) return 0;
        switch (device.getType()) {
            case AudioDeviceInfo.TYPE_BUILTIN_SPEAKER: return 1;
            case AudioDeviceInfo.TYPE_WIRED_HEADSET:
            case AudioDeviceInfo.TYPE_WIRED_HEADPHONES:
            case AudioDeviceInfo.TYPE_BLUETOOTH_A2DP:
            case AudioDeviceInfo.TYPE_USB_HEADSET:
            case AudioDeviceInfo.TYPE_BLE_HEADSET:
                return 2;
            default: return 0;
        }
    }

    public static void observe(String owner, Runnable observer) { entry(owner).observer = observer; }
    public static void unobserve(String owner) { entry(owner).observer = null; }

    /** Main-thread binding. Tell Media3 about the preference as well as the
     * track so its sink/capabilities agree across format/source recreation. */
    /** Silent preparation and draining tails must use the selected music route,
     * rather than briefly reverting to the system default during overlap. */
    public static void inheritPreference(String from, String to) {
        if (from == null || to == null) return;
        entry(to).preferred = entry(from).preferred;
    }

    public static void attachPlayer(String owner, ExoPlayer player, ProcessorRouteObserver processor) {
        Entry value = entry(owner);
        synchronized (value) {
            value.player = player;
            value.processorObserver = processor;
            player.setPreferredAudioDevice(value.preferred);
        }
        publish(value);
    }

    public static void releasePlayer(String owner, ExoPlayer player, AudioTrack track) {
        Entry value = entry(owner);
        synchronized (value) {
            // A stale disposal cannot unbind a newer lazy native instance.
            if (value.player == player) {
                value.player = null;
                value.processorObserver = null;
            }
        }
        releaseTrack(owner, track);
    }

    /** Called by the default AudioTrack provider on ExoPlayer's playback thread. */
    public static void observeTrack(String owner, AudioTrack track) {
        // Media3 validates failed AudioTracks after the provider returns. Do
        // not retain one or attach a routing callback before it is initialized.
        if (track.getState() != AudioTrack.STATE_INITIALIZED) return;
        Entry value = entry(owner);
        synchronized (value) {
            detach(value);
            value.track = track;
            value.routeListener = routing -> {
                if (value.track == routing) publish(value);
            };
            track.addOnRoutingChangedListener(value.routeListener, MAIN);
            if (value.preferred != null) track.setPreferredDevice(value.preferred);
        }
        publish(value);
    }

    private static void detach(Entry value) {
        if (value.track != null && value.routeListener != null) {
            try { value.track.removeOnRoutingChangedListener(value.routeListener); }
            catch (IllegalStateException ignored) { /* Already released by Media3. */ }
        }
        value.routeListener = null;
        value.track = null;
    }

    public static void releaseTrack(String owner, AudioTrack track) {
        Entry value = entry(owner);
        synchronized (value) {
            // A late old-player release must not detach a newly created track.
            if (track != null && value.track == track) detach(value);
        }
        publish(value);
    }

    public static AudioDeviceInfo currentDevice(String owner) {
        AudioTrack track = entry(owner).track;
        try { return track == null ? null : track.getRoutedDevice(); }
        catch (IllegalStateException ignored) { return null; }
    }

    public static AudioDeviceInfo preferredDevice(String owner) { return entry(owner).preferred; }

    public static boolean isPlaying(String owner) {
        AudioTrack track = entry(owner).track;
        try { return track != null && track.getPlayState() == AudioTrack.PLAYSTATE_PLAYING; }
        catch (IllegalStateException ignored) { return false; }
    }

    /** False means Android rejected it. True is an accepted preference, which
     * does not become a confirmed route until getRoutedDevice/callback agrees. */
    public static boolean requestDevice(String owner, AudioDeviceInfo device) {
        Entry value = entry(owner);
        synchronized (value) {
            AudioDeviceInfo previous = value.preferred;
            try {
                if (value.track != null && value.track.getState() == AudioTrack.STATE_INITIALIZED
                        && !value.track.setPreferredDevice(device)) return false;
                if (value.player != null) value.player.setPreferredAudioDevice(device);
                value.preferred = device;
            } catch (IllegalStateException error) {
                // A lazy player can be released between the UI request and
                // the native call. Restore its track rather than leaving an
                // unreported preference behind after a failed request.
                if (value.track != null) {
                    try { value.track.setPreferredDevice(previous); }
                    catch (IllegalStateException ignored) { /* Already released. */ }
                }
                return false;
            }
        }
        publish(value);
        return true;
    }

    private MestingAudioOutput() {}
}
