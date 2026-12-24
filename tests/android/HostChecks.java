package dev.inkora.android;

import java.io.File;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.channels.FileLock;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;
import java.nio.file.Files;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;

/** Fixed fixtures only. Never prints editor text, native frames or paths. */
public final class HostChecks {
    private static int checkpoints;
    private static void check(boolean condition) {
        checkpoints++;
        if (!condition) throw new AssertionError("Android host checkpoint " + checkpoints);
    }

    private static final class Editor implements KeyboardController.Editor {
        final StringBuilder text = new StringBuilder();
        int writes;
        boolean accept = true;
        public boolean commit(String value) {
            writes++;
            if (accept) text.append(value);
            return accept;
        }
        public boolean deleteCodePoint() {
            if (!accept) return false;
            if (text.length() > 0) text.delete(text.offsetByCodePoints(text.length(), -1), text.length());
            return true;
        }
        public boolean enter() { return commit("\n"); }
    }

    private static Frame type(KeyboardController controller, String input) {
        Frame frame = controller.frame();
        for (int i = 0; i < input.length(); i++) frame = controller.key(input.charAt(i));
        return frame;
    }

    private static Frame.Candidate choose(KeyboardController controller, String expected) {
        for (int page = 0; page < 30; page++) {
            Frame frame = controller.frame();
            for (int i = 0; i < frame.candidates.length; i++) {
                if (frame.candidates[i].text.equals(expected)) {
                    Frame.Candidate candidate = frame.candidates[i];
                    controller.select(i);
                    return candidate;
                }
            }
            if (frame.lastPage) break;
            controller.page(1);
        }
        throw new AssertionError("Nine-key candidate fixture unavailable");
    }

    private static void nineKey(NativeEngine engine, KeyboardController controller) {
        Editor editor = new Editor();
        controller.start(editor, false);
        check(controller.layout() == KeyboardController.FULL_PINYIN);
        type(controller, "nihao");
        controller.setLayout(KeyboardController.NINE_KEY);
        check(controller.layout() == KeyboardController.NINE_KEY && controller.frame().preedit.isEmpty()
                && !controller.frame().ascii && editor.writes == 0);
        controller.key('\'');
        check(editor.writes == 0 && controller.frame().preedit.isEmpty());
        KeyboardGeometry geometry = new KeyboardGeometry();
        geometry.size = -99; geometry.spacing = 99;
        check(geometry.keyHeight() == 44 && geometry.gap() == 5);
        geometry.position = 3;
        check(geometry.width(1000) == 440 && geometry.width(300) == 300);
        String[] syllables = NativeEngine.syllables();
        int ni = java.util.Arrays.asList(syllables).indexOf("ni");
        int hao = java.util.Arrays.asList(syllables).indexOf("hao");
        check(ni >= 0 && hao >= 0 && syllables.length == 415);
        type(controller, "64426");
        controller.syllable(ni);
        controller.syllable(hao);
        check(editor.writes == 0 && !controller.frame().preedit.isEmpty());
        choose(controller, "你好");
        check(editor.text.toString().equals("你好"));
        editor.text.setLength(0); editor.writes = 0;
        Frame frame = type(controller, "64426");
        check(!frame.preedit.isEmpty() && frame.candidates.length > 0 && editor.writes == 0);
        check(choose(controller, "你好").comment.contains("ni hao"));
        check(editor.text.toString().equals("你好") && controller.frame().preedit.isEmpty());
        type(controller, "94664486");
        choose(controller, "中国");
        check(editor.text.toString().equals("你好中国"));
        // The same keys must retain both readings rather than picking one letter.
        type(controller, "64");
        check(choose(controller, "你").comment.contains("ni"));
        type(controller, "64");
        check(choose(controller, "米").comment.contains("mi"));
        check(editor.text.toString().equals("你好中国你米"));
        type(controller, "64'426");
        choose(controller, "你好");
        check(editor.text.toString().equals("你好中国你米你好"));
        type(controller, "64426");
        controller.key(' ');
        check(editor.text.toString().endsWith("你好") && controller.frame().preedit.isEmpty());
        type(controller, "64426");
        controller.key(',');
        check(editor.text.toString().endsWith("你好，") && controller.frame().preedit.isEmpty());
        int writes = editor.writes;
        type(controller, "744");
        check(controller.page(1).page == 1 && controller.page(-1).page == 0);
        controller.key(KeyboardController.BACKSPACE);
        check(!controller.frame().preedit.isEmpty() && editor.writes == writes);
        controller.key(KeyboardController.ESCAPE);
        check(controller.frame().preedit.isEmpty() && editor.writes == writes);
        type(controller, "64426");
        controller.cancel();
        check(controller.frame().preedit.isEmpty() && editor.writes == writes);
        type(controller, "64426");
        controller.literal('2');
        controller.literal('@');
        check(editor.text.toString().endsWith("2@") && controller.frame().preedit.isEmpty()
                && controller.layout() == KeyboardController.NINE_KEY);
        writes = editor.writes;
        type(controller, "64426");
        try { controller.setLayout(9); throw new AssertionError("Invalid layout accepted"); }
        catch (IllegalArgumentException expected) { checkpoints++; }
        check(!controller.frame().preedit.isEmpty() && controller.layout() == KeyboardController.NINE_KEY);
        controller.setLayout(KeyboardController.FULL_PINYIN);
        check(controller.frame().preedit.isEmpty() && editor.writes == writes);
        type(controller, "nihao");
        choose(controller, "你好");
        check(editor.writes == writes + 1);
        controller.setLayout(KeyboardController.NINE_KEY);
        controller.toggleAscii();
        check(controller.frame().ascii && controller.layout() == KeyboardController.NINE_KEY);
        type(controller, "Az9");
        check(editor.text.toString().endsWith("Az9"));
        controller.toggleAscii();
        type(controller, "64426");
        Editor next = new Editor();
        controller.start(next, false);
        check(controller.frame().preedit.isEmpty() && next.writes == 0
                && controller.layout() == KeyboardController.FULL_PINYIN);
        // Schema actions are per client and invalid native values preserve text.
        long first = engine.openClient(), second = engine.openClient();
        engine.apply(first, KeyboardController.SCHEMA, KeyboardController.NINE_KEY);
        for (char key : "64426".toCharArray()) engine.apply(first, KeyboardController.KEY, key);
        String retained = engine.apply(first, KeyboardController.SNAPSHOT, 0).preedit;
        try { engine.apply(first, KeyboardController.SCHEMA, 2); throw new AssertionError("Invalid schema value accepted"); }
        catch (IllegalStateException expected) { checkpoints++; }
        check(engine.apply(first, KeyboardController.SNAPSHOT, 0).preedit.equals(retained));
        check(engine.apply(second, KeyboardController.KEY, 'n').candidates.length > 0);
        engine.closeClient(first);
        engine.closeClient(second);
        // Private fields suspend nine-key and never create another engine session.
        controller.setLayout(KeyboardController.NINE_KEY);
        type(controller, "64426");
        Editor privateEditor = new Editor();
        controller.start(privateEditor, true);
        controller.setLayout(KeyboardController.NINE_KEY);
        type(controller, "64426");
        check(privateEditor.text.toString().equals("64426") && !controller.canCompose()
                && controller.layout() == KeyboardController.FULL_PINYIN && controller.frame().preedit.isEmpty());
    }

    private static void malformedFrames() {
        byte[] empty = new byte[40];
        ByteBuffer header = ByteBuffer.wrap(empty).order(ByteOrder.LITTLE_ENDIAN);
        header.putInt(0x314b4e49).putInt(1).putInt(0).putInt(0).putInt(0).putInt(1).putInt(0).putInt(0);
        check(Frame.decode(empty).candidates.length == 0);
        for (byte[] bytes : new byte[][] {new byte[0], Arrays.copyOf(empty, 39), Arrays.copyOf(empty, 41)}) {
            try { Frame.decode(bytes); throw new AssertionError("Malformed frame accepted"); }
            catch (IllegalArgumentException expected) { checkpoints++; }
        }
        byte[] brokenUtf8 = Arrays.copyOf(empty, 41);
        ByteBuffer.wrap(brokenUtf8).order(ByteOrder.LITTLE_ENDIAN).putInt(32, 1);
        brokenUtf8[36] = (byte) 0xff;
        try { Frame.decode(brokenUtf8); throw new AssertionError("Malformed UTF-8 accepted"); }
        catch (IllegalArgumentException expected) { checkpoints++; }
    }

    private static void preparation(File shared, File privateRoot) throws Exception {
        Map<String, byte[]> assets = new HashMap<>();
        StringBuilder manifest = new StringBuilder();
        for (String name : new String[] {"default.yaml", "inkora_pinyin.schema.yaml", "inkora_t9.schema.yaml", "pinyin_simp.dict.yaml"}) {
            byte[] bytes = Files.readAllBytes(new File(shared, name).toPath());
            assets.put("bootstrap/" + name, bytes);
            for (byte value : MessageDigest.getInstance("SHA-256").digest(bytes)) {
                manifest.append(String.format(java.util.Locale.ROOT, "%02x", value & 255));
            }
            manifest.append("  ").append(name).append('\n');
        }
        assets.put("bootstrap.sha256", manifest.toString().getBytes(StandardCharsets.US_ASCII));
        BootstrapProfile.Assets source = name -> new ByteArrayInputStream(assets.get(name));
        BootstrapProfile profile = new BootstrapProfile(new File(privateRoot, "prepared"), source);
        check(!profile.ready());
        profile.prepare();
        check(profile.ready());
        File keep = new File(profile.user, "custom-fixture.txt");
        byte[] previous = {1, 9, 7, 4};
        Files.write(keep.toPath(), previous);
        profile.prepare();
        check(profile.ready() && Arrays.equals(previous, Files.readAllBytes(keep.toPath())));
        try (NativeEngine active = new NativeEngine(profile.shared, profile.user, false)) {
            long client = active.openClient();
            active.apply(client, KeyboardController.KEY, 'n');
            BootstrapProfile busy = new BootstrapProfile(new File(privateRoot, "busy"), source);
            try { busy.prepare(); throw new AssertionError("Concurrent runtime accepted"); }
            catch (IllegalStateException expected) { checkpoints++; }
            check(!busy.ready() && !active.apply(client, KeyboardController.SNAPSHOT, 0).preedit.isEmpty());
            active.closeClient(client);
        }
        BootstrapProfile damaged = new BootstrapProfile(new File(privateRoot, "damaged"), source);
        check(damaged.shared.mkdirs());
        File output = new File(damaged.shared, "default.yaml");
        Files.write(output.toPath(), previous);
        try { damaged.prepare(); throw new AssertionError("Existing bytes overwritten"); }
        catch (IOException expected) { checkpoints++; }
        check(!damaged.ready() && Arrays.equals(previous, Files.readAllBytes(output.toPath())));
        BootstrapProfile locked = new BootstrapProfile(new File(privateRoot, "locked"), source);
        check(locked.root.mkdirs());
        try (RandomAccessFile file = new RandomAccessFile(new File(locked.root, "prepare.lock"), "rw");
             FileLock lock = file.getChannel().lock()) {
            try { locked.prepare(); throw new AssertionError("Concurrent preparation accepted"); }
            catch (IOException expected) { checkpoints++; }
            check(!locked.ready());
        }
        assets.put("bootstrap/pinyin_simp.dict.yaml", new byte[] {0});
        BootstrapProfile corrupt = new BootstrapProfile(new File(privateRoot, "corrupt"), source);
        try { corrupt.prepare(); throw new AssertionError("Corrupt asset accepted"); }
        catch (IOException expected) { checkpoints++; }
        check(!corrupt.ready());
    }

    public static void main(String[] args) throws Exception {
        check(args.length == 3);
        System.load(args[0]);
        malformedFrames();
        check(!EditorPolicy.direct(1, 0));
        for (int type : new int[] {0, 2, 3, 4, 0x81, 0x91, 0xe1, 0x12, 0x21, 0xd1}) {
            check(EditorPolicy.direct(type, 0));
        }
        check(EditorPolicy.direct(1, EditorPolicy.NO_PERSONALIZED_LEARNING));
        SelectionTracker selection = new SelectionTracker();
        selection.reset(0, 0);
        selection.committed(2);
        selection.committed(1);
        check(!selection.external(0, 0, 2, 2));
        check(!selection.external(2, 2, 3, 3));
        check(selection.external(3, 3, 1, 1));
        selection.reset(1, 3);
        check(selection.hasSelection());
        selection.committed(0);
        check(!selection.hasSelection() && !selection.external(1, 3, 1, 1));
        selection.deleted();
        check(selection.external(1, 1, 0, 0));
        File shared = new File(args[1]);
        File user = new File(args[2]);
        try (NativeEngine engine = new NativeEngine(shared, user, true);
             KeyboardController controller = new KeyboardController(engine)) {
            Editor first = new Editor();
            controller.start(first, false);
            Frame frame = type(controller, "nihao");
            check(first.writes == 0 && !frame.preedit.isEmpty() && frame.candidates.length > 0);
            String candidate = frame.candidates[0].text;
            controller.select(0);
            check(first.text.toString().equals(candidate));
            check(controller.frame().preedit.isEmpty());
            type(controller, "shi");
            check(controller.page(1).page == 1);
            check(controller.page(-1).page == 0);
            controller.cancel();
            check(controller.frame().preedit.isEmpty());
            type(controller, "nihao");
            Editor second = new Editor();
            controller.start(second, false);
            check(controller.frame().preedit.isEmpty() && second.writes == 0);
            String expected = type(controller, "zhongguo").candidates[0].text;
            controller.key(' ');
            check(second.text.toString().equals(expected));
            check(first.text.toString().equals(candidate));
            controller.toggleAscii();
            check(controller.frame().ascii);
            type(controller, "Az9");
            check(second.text.toString().equals(expected + "Az9"));
            controller.toggleAscii();
            type(controller, "nihao");
            Editor privateEditor = new Editor();
            controller.start(privateEditor, true);
            type(controller, "fixed");
            check(privateEditor.text.toString().equals("fixed"));
            check(controller.frame().preedit.isEmpty() && controller.frame().candidates.length == 0);
            check(!controller.canCompose());
            controller.toggleAscii();
            check(controller.frame().ascii);
            controller.start(first, false);
            check(controller.frame().preedit.isEmpty() && !controller.frame().ascii);
            type(controller, "nihao");
            first.accept = false;
            controller.select(0);
            check(controller.frame().preedit.isEmpty() && !controller.canCompose());
            long client = engine.openClient();
            Frame retained = engine.apply(client, KeyboardController.KEY, 'n');
            engine.closeClient(client);
            check(!retained.preedit.isEmpty() && retained.candidates.length > 0);
            try { engine.apply(client, KeyboardController.SNAPSHOT, 0); throw new AssertionError("Closed client accepted"); }
            catch (IllegalStateException expectedFailure) { checkpoints++; }
            final boolean[] refused = {false};
            Thread thread = new Thread(() -> {
                try { engine.openClient(); }
                catch (IllegalStateException expectedFailure) { refused[0] = true; }
            });
            thread.start(); thread.join();
            check(refused[0]);
            final Editor reentered = new Editor();
            controller.start(new KeyboardController.Editor() {
                public boolean commit(String value) { controller.start(reentered, false); return true; }
                public boolean deleteCodePoint() { return true; }
                public boolean enter() { return true; }
            }, false);
            type(controller, "nihao");
            controller.select(0);
            check(controller.frame().preedit.isEmpty() && reentered.writes == 0);
            check(!type(controller, "shi").preedit.isEmpty());
            nineKey(engine, controller);
        }
        try (NativeEngine reopened = new NativeEngine(shared, user, false)) {
            long client = reopened.openClient();
            check(reopened.apply(client, KeyboardController.SNAPSHOT, 0).preedit.isEmpty());
            reopened.apply(client, KeyboardController.SCHEMA, KeyboardController.NINE_KEY);
            check(reopened.apply(client, KeyboardController.KEY, '6').candidates.length > 0);
            reopened.closeClient(client);
        }
        preparation(shared, new File(user.getParentFile(), "bootstrap-fixtures"));
        // A backend that must never be touched demonstrates private-input bypass.
        KeyboardController.Engine forbidden = new KeyboardController.Engine() {
            public long openClient() { throw new AssertionError("Private field reached Rime"); }
            public void closeClient(long client) { throw new AssertionError("Unexpected client"); }
            public Frame apply(long client, int action, int value) { throw new AssertionError("Private key reached Rime"); }
        };
        try (KeyboardController privateController = new KeyboardController(forbidden)) {
            Editor editor = new Editor();
            privateController.start(editor, true);
            privateController.setLayout(KeyboardController.NINE_KEY);
            type(privateController, "abc");
            check(editor.text.toString().equals("abc"));
        }
        Editor unicode = new Editor();
        unicode.text.append("A😀");
        try (KeyboardController plain = new KeyboardController(null)) {
            plain.start(unicode, true);
            plain.key(KeyboardController.BACKSPACE);
            check(unicode.text.toString().equals("A"));
        }
        System.out.println("PASS: " + checkpoints + " Android host JNI/editor/wire checkpoints; no device transport acceptance");
    }
}
