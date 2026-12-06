package com.ryanheise.just_audio;

import android.content.Context;
import android.os.Process;
import android.system.Os;
import android.system.OsConstants;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.security.DigestInputStream;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;

/** Provides verified, app-private paths to the official model and its ELF files. */
final class KugouPlusResources {
    private static String[] loaded;

    private KugouPlusResources() {}

    static boolean supportsRuntime() {
        return Os.sysconf(OsConstants._SC_PAGESIZE) == 4096;
    }

    static synchronized String[] prepare(Context context) throws IOException {
        if (!supportsRuntime()) throw new IOException("Official inference library requires 4 KiB pages");
        if (loaded != null) return loaded.clone();
        File directory = new File(context.getNoBackupFilesDir(), "kugou-plus-v2");
        if (!directory.isDirectory() && !directory.mkdirs()) {
            throw new IOException("Could not create effect resource directory");
        }
        boolean arm64 = Process.is64Bit();
        String abi = arm64 ? "arm64-v8a" : "armeabi-v7a";
        loaded = new String[]{
            materialize(context, directory, "plus-v2.mnn", "plus-v2.mnn",
                    "995909ad0597f26c58a64260684c0453891a7c0223fb8b0fc841a236a17192f8"),
            materialize(context, directory, "libMNN_dl.so", "plus-MNN_dl-" + abi + ".bin",
                    arm64 ? "488de6b5117af740618081120c66c54da06b759e35bd84aaa3edf4d5009d0eef"
                            : "c00874694d959518e5564694a3e8e58eaf61228f72a83f3e699e3c6dbb7d46f2"),
            materialize(context, directory, "libSAudio.so", "plus-SAudio-" + abi + ".bin",
                    arm64 ? "4e9dce869fa3591d8998469132e303e5f3867a706f82b053c62ba3db947b5d92"
                            : "2bf39995bf225c6ab519d7a8b5cf70da65d389d63afcd2807e8772304e731a4e")
        };
        return loaded.clone();
    }

    private static String materialize(Context context, File directory, String name, String asset,
            String expectedHash) throws IOException {
        File file = new File(directory, name);
        byte[] buffer = new byte[32 * 1024];
        try (DigestInputStream existing = new DigestInputStream(new FileInputStream(file), sha256())) {
            while (existing.read(buffer) != -1) { /* Verify prior app-private copy. */ }
            if (!file.canWrite() && hasHash(existing, expectedHash)) return file.getAbsolutePath();
        } catch (IOException ignored) {
            // A missing or incomplete copy is rebuilt from the signed APK.
        }
        File staging = File.createTempFile(name, ".tmp", directory);
        try {
            try (DigestInputStream source = new DigestInputStream(
                    context.getAssets().open("kugou_effect_runtime/" + asset), sha256());
                    FileOutputStream output = new FileOutputStream(staging)) {
                // Keep loadable code read-only before writing through the
                // already-open descriptor, following Android's code-load rule.
                if (!staging.setReadOnly()) {
                    throw new IOException("Effect resource could not be made read-only");
                }
                int count;
                while ((count = source.read(buffer)) != -1) output.write(buffer, 0, count);
                if (!hasHash(source, expectedHash)) throw new IOException("Effect resource hash mismatch");
                output.getFD().sync();
            }
            if (!staging.renameTo(file)) throw new IOException("Effect resource could not be activated");
        } finally {
            // Rename and cleanup are confined to the app-private directory.
            staging.delete();
        }
        return file.getAbsolutePath();
    }

    private static MessageDigest sha256() {
        try { return MessageDigest.getInstance("SHA-256"); }
        catch (NoSuchAlgorithmException error) { throw new IllegalStateException(error); }
    }

    private static boolean hasHash(DigestInputStream input, String expected) {
        byte[] digest = input.getMessageDigest().digest();
        for (int i = 0; i < digest.length; i++) {
            int value = (Character.digit(expected.charAt(2 * i), 16) << 4) |
                    Character.digit(expected.charAt(2 * i + 1), 16);
            if ((digest[i] & 255) != value) return false;
        }
        return true;
    }
}
