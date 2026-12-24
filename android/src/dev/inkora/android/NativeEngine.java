package dev.inkora.android;

import java.io.File;
import java.nio.charset.StandardCharsets;

/** JNI owns no Java/native snapshot references after a call returns. */
public final class NativeEngine implements KeyboardController.Engine, AutoCloseable {
    private final Thread owner = Thread.currentThread();
    private long runtime;

    public static native String[] syllables();

    public static void load() { System.loadLibrary("inkora_mobile"); }

    public NativeEngine(File shared, File user, boolean prepare) {
        runtime = open(shared.getAbsolutePath().getBytes(StandardCharsets.UTF_8),
                user.getAbsolutePath().getBytes(StandardCharsets.UTF_8), prepare);
    }

    private void check() {
        if (Thread.currentThread() != owner || runtime == 0) {
            throw new IllegalStateException("Inkora runtime is closed or on a different thread");
        }
    }

    @Override public long openClient() { check(); return clientOpen(runtime); }
    @Override public void closeClient(long client) { check(); clientClose(runtime, client); }
    @Override public Frame apply(long client, int action, int value) {
        check();
        return Frame.decode(apply(runtime, client, action, value));
    }

    @Override public void close() {
        if (runtime != 0) {
            check();
            long previous = runtime;
            runtime = 0;
            close(previous);
        }
    }

    private static native long open(byte[] shared, byte[] user, boolean prepare);
    private static native void close(long runtime);
    private static native long clientOpen(long runtime);
    private static native void clientClose(long runtime, long client);
    private static native byte[] apply(long runtime, long client, int action, int value);
}
