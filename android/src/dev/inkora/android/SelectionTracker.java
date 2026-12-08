package dev.inkora.android;

import java.util.ArrayDeque;

/** Tracks only UTF-16 offsets, never surrounding text or typed content. */
final class SelectionTracker {
    private static final int LIMIT = 64;
    private final ArrayDeque<int[]> pending = new ArrayDeque<>();
    private int start = -1, end = -1;

    void reset(int start, int end) {
        this.start = start;
        this.end = end;
        pending.clear();
    }

    void committed(int utf16Length) {
        if (start < 0 || end < 0 || pending.size() >= LIMIT) {
            reset(-1, -1);
            return;
        }
        start = end = Math.min(start, end) + utf16Length;
        pending.add(new int[] {start, end});
    }

    void deleted() {
        // A code point may occupy one or two UTF-16 units. Do not read host text
        // to predict this callback; a mismatching report conservatively cancels.
        reset(-1, -1);
    }

    boolean hasSelection() { return start >= 0 && end >= 0 && start != end; }

    boolean external(int oldStart, int oldEnd, int newStart, int newEnd) {
        if (oldStart == newStart && oldEnd == newEnd) return false;
        int consumed = 0;
        for (int[] expected : pending) {
            consumed++;
            if (expected[0] == newStart && expected[1] == newEnd) {
                while (consumed-- > 0) pending.removeFirst();
                return false;
            }
        }
        reset(newStart, newEnd);
        return true;
    }
}
