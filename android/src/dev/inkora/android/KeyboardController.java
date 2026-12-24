package dev.inkora.android;

/** Platform-independent editor lifecycle. Preedit stays in the keyboard view. */
public final class KeyboardController implements AutoCloseable {
    public static final int KEY = 1, SELECT = 2, PAGE = 3, DISCARD = 4, ASCII = 5, SNAPSHOT = 6, SCHEMA = 7;
    public static final int FULL_PINYIN = 0, NINE_KEY = 1;
    public static final int BACKSPACE = 0xff08, ENTER = 0xff0d, ESCAPE = 0xff1b;

    public interface Engine {
        long openClient();
        void closeClient(long client);
        Frame apply(long client, int action, int value);
    }

    public interface Editor {
        boolean commit(String text);
        boolean deleteCodePoint();
        boolean enter();
    }

    private final Engine engine;
    private Editor editor;
    private long client;
    private boolean direct;
    private int layout = FULL_PINYIN;
    private long generation;
    private Frame frame = Frame.empty(true);

    public KeyboardController(Engine engine) { this.engine = engine; }

    /** A private/no-learning editor never creates a Rime session or sends keys. */
    public Frame start(Editor target, boolean directInput) {
        if (target == null) throw new IllegalArgumentException("Missing editor");
        finish();
        editor = target;
        direct = directInput || engine == null;
        try {
            if (!direct) client = engine.openClient();
            frame = direct ? Frame.empty(true) : engine.apply(client, SNAPSHOT, 0);
        } catch (RuntimeException exception) {
            finish();
            throw exception;
        }
        return frame;
    }

    public Frame frame() { return frame; }
    public boolean canCompose() { return editor != null && !direct; }
    public int layout() { return layout; }

    /** Explicit layout changes discard preedit through core, never insert it. */
    public Frame setLayout(int target) {
        if (target != FULL_PINYIN && target != NINE_KEY) throw new IllegalArgumentException("Unsupported layout");
        if (client != 0) {
            Frame next = engine.apply(client, SCHEMA, target);
            layout = target;
            frame = next;
        }
        return frame;
    }

    public Frame key(int key) {
        if (editor == null) return frame;
        if (key != BACKSPACE && key != ENTER && key != ESCAPE && (key < 0x20 || key > 0x7e)) {
            throw new IllegalArgumentException("Unsupported keyboard key");
        }
        // The nine-key apostrophe is a separator button, not literal text.
        if (!direct && layout == NINE_KEY && !frame.ascii && key == '\'' && frame.preedit.isEmpty()) return frame;
        if (direct) {
            sendDirect(key);
            return frame;
        }
        Frame next = engine.apply(client, KEY, key);
        if (deliver(next) && !next.handled) sendDirect(key);
        return frame;
    }

    public Frame syllable(int index) {
        if (client != 0 && layout == NINE_KEY && !frame.ascii) frame = engine.apply(client, 8, index);
        return frame;
    }

    public Frame select(int index) {
        if (client != 0) deliver(engine.apply(client, SELECT, index));
        return frame;
    }

    /** The explicit digits/symbols page emits literals, including in nine-key. */
    public Frame literal(int key) {
        if (key < 0x20 || key > 0x7e) throw new IllegalArgumentException("Unsupported literal key");
        if (editor == null) return frame;
        cancel();
        sendDirect(key);
        return frame;
    }

    public Frame page(int direction) {
        if (client != 0) deliver(engine.apply(client, PAGE, direction));
        return frame;
    }

    public Frame cancel() {
        if (client != 0) frame = engine.apply(client, DISCARD, 0);
        return frame;
    }

    public Frame toggleAscii() {
        if (client != 0) frame = engine.apply(client, ASCII, frame.ascii ? 0 : 1);
        return frame;
    }

    private boolean deliver(Frame next) {
        long before = generation;
        Editor target = editor;
        // Never retry commits after a rejected editor operation: it may have
        // partially succeeded. Discard the session before allowing more input.
        if (!next.commit.isEmpty()) {
            boolean accepted = target.commit(next.commit);
            if (before != generation) return false;
            if (!accepted) { finish(); return false; }
        }
        frame = next;
        return true;
    }

    private void sendDirect(int key) {
        long before = generation;
        Editor target = editor;
        boolean accepted = true;
        if (key == BACKSPACE) accepted = target.deleteCodePoint();
        else if (key == ENTER) accepted = target.enter();
        else if (key != ESCAPE) accepted = target.commit(Character.toString((char) key));
        if (before == generation && !accepted) finish();
    }

    /** Field/focus/selection interruption discards local preedit without insertion. */
    public void finish() {
        generation++;
        editor = null;
        frame = Frame.empty(true);
        layout = FULL_PINYIN;
        long previous = client;
        client = 0;
        if (previous != 0) engine.closeClient(previous);
    }

    @Override public void close() { finish(); }
}
