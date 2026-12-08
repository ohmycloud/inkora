package dev.inkora.android;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;

/** Owned copies of one native snapshot; no native pointers escape JNI. */
public final class Frame {
    public static final int MAX_BYTES = 1024 * 1024;
    public final boolean handled;
    public final boolean ascii;
    public final int page;
    public final boolean lastPage;
    public final int highlighted;
    public final String preedit;
    public final String commit;
    public final Candidate[] candidates;

    public static final class Candidate {
        public final String text;
        public final String comment;
        Candidate(String text, String comment) { this.text = text; this.comment = comment; }
    }

    private Frame(boolean handled, boolean ascii, int page, boolean lastPage,
                  int highlighted, String preedit, String commit, Candidate[] candidates) {
        this.handled = handled;
        this.ascii = ascii;
        this.page = page;
        this.lastPage = lastPage;
        this.highlighted = highlighted;
        this.preedit = preedit;
        this.commit = commit;
        this.candidates = candidates;
    }

    public static Frame empty(boolean ascii) {
        return new Frame(false, ascii, 0, true, 0, "", "", new Candidate[0]);
    }

    public static Frame decode(byte[] bytes) {
        if (bytes == null || bytes.length < 40 || bytes.length > MAX_BYTES) throw invalid();
        ByteBuffer buffer = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN);
        try {
            if (buffer.getInt() != 0x314b4e49 || buffer.getInt() != 1) throw invalid();
            boolean handled = flag(buffer);
            boolean ascii = flag(buffer);
            int page = positive(buffer);
            boolean last = flag(buffer);
            int highlighted = positive(buffer);
            int count = positive(buffer);
            if (count > 100 || (count > 0 && highlighted >= count)) throw invalid();
            String preedit = text(buffer);
            String commit = text(buffer);
            Candidate[] candidates = new Candidate[count];
            for (int i = 0; i < count; i++) candidates[i] = new Candidate(text(buffer), text(buffer));
            if (buffer.hasRemaining()) throw invalid();
            return new Frame(handled, ascii, page, last, highlighted, preedit, commit, candidates);
        } catch (java.nio.BufferUnderflowException | CharacterCodingException exception) {
            throw invalid();
        }
    }

    private static boolean flag(ByteBuffer buffer) {
        int value = buffer.getInt();
        if (value != 0 && value != 1) throw invalid();
        return value == 1;
    }

    private static int positive(ByteBuffer buffer) {
        int value = buffer.getInt();
        if (value < 0) throw invalid();
        return value;
    }

    private static String text(ByteBuffer buffer) throws CharacterCodingException {
        int size = positive(buffer);
        if (size > buffer.remaining()) throw invalid();
        ByteBuffer slice = buffer.slice();
        slice.limit(size);
        String result = StandardCharsets.UTF_8.newDecoder()
                .onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT).decode(slice).toString();
        buffer.position(buffer.position() + size);
        return result;
    }

    private static IllegalArgumentException invalid() {
        return new IllegalArgumentException("Invalid Inkora snapshot");
    }
}
