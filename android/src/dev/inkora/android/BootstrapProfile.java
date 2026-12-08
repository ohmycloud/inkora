package dev.inkora.android;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.RandomAccessFile;
import java.nio.channels.FileLock;
import java.nio.channels.OverlappingFileLockException;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;

/** App-private, versioned bootstrap only. Never touches other keyboards' data. */
class BootstrapProfile {
    interface Assets { InputStream open(String name) throws IOException; }
    private static final String[] FILES = {
        "default.yaml", "inkora_pinyin.schema.yaml", "inkora_t9.schema.yaml", "pinyin_simp.dict.yaml"
    };
    private final Assets assets;
    private final String manifest;
    private final String[] hashes;
    final File root, shared, user;

    BootstrapProfile(File privateRoot, Assets assets) throws IOException {
        this.assets = assets;
        byte[] bytes;
        try (InputStream input = assets.open("bootstrap.sha256")) {
            bytes = read(input, 1024);
        }
        manifest = new String(bytes, StandardCharsets.US_ASCII);
        String[] lines = manifest.split("\n");
        if (lines.length != FILES.length) throw new IOException("Invalid bootstrap manifest");
        hashes = new String[FILES.length];
        for (int i = 0; i < FILES.length; i++) {
            if (!lines[i].matches("[0-9a-f]{64}  " + java.util.regex.Pattern.quote(FILES[i]))) {
                throw new IOException("Invalid bootstrap manifest");
            }
            hashes[i] = lines[i].substring(0, 64);
        }
        root = new File(privateRoot, "bootstrap-" + hex(digest().digest(bytes)));
        shared = new File(root, "shared");
        user = new File(root, "user");
    }

    boolean ready() throws IOException {
        File marker = new File(root, "ready");
        if (!marker.isFile()) return false;
        try (InputStream input = new FileInputStream(marker)) {
            return manifest.equals(new String(read(input, 1024), StandardCharsets.US_ASCII));
        }
    }

    /** Called only by the explicit setup action, before an IME runtime exists. */
    void prepare() throws IOException {
        if (!root.isDirectory() && !root.mkdirs()) throw new IOException("Cannot create private profile directory");
        try (RandomAccessFile file = new RandomAccessFile(new File(root, "prepare.lock"), "rw")) {
            try (FileLock lock = file.getChannel().tryLock()) {
                if (lock == null) throw new IOException("Preparation already running");
                prepareLocked();
            } catch (OverlappingFileLockException failure) {
                throw new IOException("Preparation already running");
            }
        }
    }

    private void prepareLocked() throws IOException {
        if (!shared.isDirectory() && !shared.mkdirs()) throw new IOException("Cannot create private schema directory");
        if (!user.isDirectory() && !user.mkdirs()) throw new IOException("Cannot create private user directory");
        for (int i = 0; i < FILES.length; i++) {
            byte[] bytes;
            try (InputStream input = assets.open("bootstrap/" + FILES[i])) {
                bytes = read(input, 16 * 1024 * 1024);
            }
            if (!hashes[i].equals(hex(digest().digest(bytes)))) throw new IOException("Bootstrap asset hash mismatch");
            File output = new File(shared, FILES[i]);
            if (output.exists()) {
                try (InputStream input = new FileInputStream(output)) {
                    if (!hashes[i].equals(hex(digest().digest(read(input, 16 * 1024 * 1024))))) {
                        throw new IOException("Existing private schema differs; preserved for inspection");
                    }
                }
            } else {
                writeNew(output, bytes);
            }
        }
        try (NativeEngine engine = new NativeEngine(shared, user, true)) {
            // Validate both schemas without entering fixture keys or editor text.
            long client = engine.openClient();
            try { engine.apply(client, KeyboardController.SCHEMA, KeyboardController.NINE_KEY); }
            finally { engine.closeClient(client); }
        }
        File marker = new File(root, "ready");
        if (!marker.exists()) writeNew(marker, manifest.getBytes(StandardCharsets.US_ASCII));
        if (!ready()) throw new IOException("Private readiness marker differs; preserved for inspection");
    }

    private static void writeNew(File output, byte[] bytes) throws IOException {
        // Never replace previous bytes, including interrupted preparation evidence.
        File staged = File.createTempFile("inkora-", ".pending", output.getParentFile());
        try (FileOutputStream stream = new FileOutputStream(staged)) {
            stream.write(bytes);
            stream.getFD().sync();
        }
        if (output.exists() || !staged.renameTo(output)) throw new IOException("Cannot publish private schema");
    }

    private static byte[] read(InputStream input, int limit) throws IOException {
        ByteArrayOutputStream output = new ByteArrayOutputStream();
        byte[] chunk = new byte[8192];
        int count;
        while ((count = input.read(chunk)) != -1) {
            if (count > limit - output.size()) throw new IOException("Bootstrap asset exceeds limit");
            output.write(chunk, 0, count);
        }
        return output.toByteArray();
    }

    private static MessageDigest digest() {
        try { return MessageDigest.getInstance("SHA-256"); }
        catch (NoSuchAlgorithmException exception) { throw new AssertionError(exception); }
    }

    private static String hex(byte[] bytes) {
        StringBuilder text = new StringBuilder(bytes.length * 2);
        for (byte value : bytes) text.append(String.format(java.util.Locale.ROOT, "%02x", value & 255));
        return text.toString();
    }
}
