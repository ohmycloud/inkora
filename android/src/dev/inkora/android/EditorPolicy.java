package dev.inkora.android;

/** Public InputType/EditorInfo masks from the pinned Android 16 framework source. */
public final class EditorPolicy {
    private EditorPolicy() {}
    public static final int NO_PERSONALIZED_LEARNING = 0x01000000;

    public static boolean direct(int inputType, int imeOptions) {
        if ((imeOptions & NO_PERSONALIZED_LEARNING) != 0) return true;
        int kind = inputType & 0x0f;
        if (kind != 1) return true; // Numeric, telephone, datetime and unknown editors.
        int variation = inputType & 0x0ff0;
        // URI, email, password, visible password, web email and web password.
        return variation == 0x10 || variation == 0x20 || variation == 0x80
                || variation == 0x90 || variation == 0xd0 || variation == 0xe0;
    }

    public static boolean numeric(int inputType) {
        int kind = inputType & 0x0f;
        return kind == 2 || kind == 3 || kind == 4;
    }
}
