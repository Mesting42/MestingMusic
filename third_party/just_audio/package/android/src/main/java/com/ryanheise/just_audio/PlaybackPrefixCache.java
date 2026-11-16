package com.ryanheise.just_audio;

import android.content.Context;
import android.net.Uri;
import androidx.media3.common.C;
import androidx.media3.database.StandaloneDatabaseProvider;
import androidx.media3.datasource.DataSink;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.DataSpec;
import androidx.media3.datasource.TransferListener;
import androidx.media3.datasource.cache.CacheDataSink;
import androidx.media3.datasource.cache.CacheDataSource;
import androidx.media3.datasource.cache.CacheWriter;
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor;
import androidx.media3.datasource.cache.SimpleCache;
import java.io.File;
import java.io.IOException;
import java.util.List;
import java.util.Map;

/** Only the first half MiB per progressive recording is written. ExoPlayer
 * reads cached spans directly and opens the original transport at a cache miss. */
final class PlaybackPrefixCache {
    static final String HEADER = "X-Mesting-Playback-Prefix";
    private static final long PREFIX_LIMIT = 512 * 1024;
    private static final long TOTAL_LIMIT = 12 * 1024 * 1024;
    private static SimpleCache instance;

    private PlaybackPrefixCache() {}

    static boolean validKey(String key) {
        return key != null && key.matches("[0-9a-f]{64}");
    }

    private static synchronized SimpleCache cache(Context context) {
        if (instance == null) {
            instance = new SimpleCache(new File(context.getCacheDir(), "music-prefix-v1"),
                    new LeastRecentlyUsedCacheEvictor(TOTAL_LIMIT),
                    new StandaloneDatabaseProvider(context));
        }
        return instance;
    }

    static DataSource.Factory playback(Context context, DataSource.Factory upstream, String key) {
        return () -> {
            try {
                return factory(context, upstream, key).createDataSource();
            } catch (RuntimeException ignored) {
                return upstream.createDataSource();
            }
        };
    }

    static CacheWriter writer(Context context, DataSource.Factory upstream,
            String key, Uri uri, int bytes) {
        DataSpec range = new DataSpec.Builder().setUri(uri)
                .setLength(Math.max(1, Math.min(bytes, PREFIX_LIMIT))).setKey(key).build();
        return new CacheWriter(factory(context, upstream, key).createDataSourceForDownloading(),
                range, null, null);
    }

    private static CacheDataSource.Factory factory(Context context,
            DataSource.Factory upstream, String key) {
        SimpleCache cache = cache(context);
        CacheDataSink.Factory sink = new CacheDataSink.Factory().setCache(cache);
        return new CacheDataSource.Factory().setCache(cache)
                .setCacheKeyFactory(spec -> key)
                .setUpstreamDataSourceFactory(() -> new PrivateUpstream(upstream.createDataSource()))
                .setCacheWriteDataSinkFactory(() -> new PrefixSink(sink.createDataSink()))
                .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR);
    }

    /** The transport still follows redirects. Hide the resulting signed URL
     * from SimpleCache so its persistent metadata contains no playback URLs. */
    private static final class PrivateUpstream implements DataSource {
        private final DataSource upstream;
        private Uri requestedUri;

        PrivateUpstream(DataSource upstream) { this.upstream = upstream; }

        @Override public long open(DataSpec spec) throws IOException {
            requestedUri = spec.uri;
            return upstream.open(spec);
        }
        @Override public int read(byte[] data, int offset, int length) throws IOException {
            return upstream.read(data, offset, length);
        }
        @Override public Uri getUri() { return requestedUri; }
        @Override public Map<String, List<String>> getResponseHeaders() {
            return upstream.getResponseHeaders();
        }
        @Override public void addTransferListener(TransferListener listener) {
            upstream.addTransferListener(listener);
        }
        @Override public void close() throws IOException {
            requestedUri = null;
            upstream.close();
        }
    }

    private static final class PrefixSink implements DataSink {
        private final DataSink sink;
        private long remaining;
        private boolean opened;

        PrefixSink(DataSink sink) { this.sink = sink; }

        @Override public void open(DataSpec spec) throws IOException {
            remaining = Math.max(0, PREFIX_LIMIT - spec.position);
            if (spec.length != C.LENGTH_UNSET) remaining = Math.min(remaining, spec.length);
            if (remaining == 0) return;
            opened = true;
            sink.open(spec.subrange(0, remaining));
        }

        @Override public void write(byte[] data, int offset, int length) throws IOException {
            int count = (int) Math.min(remaining, length);
            if (count == 0) return;
            sink.write(data, offset, count);
            remaining -= count;
            if (remaining == 0) close(); // Commit the prefix before the song finishes.
        }

        @Override public void close() throws IOException {
            if (!opened) return;
            opened = false;
            remaining = 0;
            sink.close();
        }
    }
}
