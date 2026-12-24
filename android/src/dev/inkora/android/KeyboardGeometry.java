package dev.inkora.android;

/** Bounded display preferences only; never stores editor text or app identifiers. */
public final class KeyboardGeometry {
    public int size, spacing, position;
    public int keyHeight() { return new int[] {44, 50, 58}[clamp(size, 0, 2)]; }
    public int gap() { return new int[] {1, 3, 5}[clamp(spacing, 0, 2)]; }
    public int width(int available) {
        if (available < 320 || position == 0) return available;
        return Math.min(available, position == 3 ? Math.min(440, Math.max(280, (int)(available * 0.72)))
                : Math.max(280, (int)(available * 0.82)));
    }
    private static int clamp(int value, int min, int max) { return Math.max(min, Math.min(max, value)); }
}
