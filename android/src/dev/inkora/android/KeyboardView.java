package dev.inkora.android;

import android.content.Context;
import android.content.res.Configuration;
import android.graphics.Color;
import android.graphics.Typeface;
import android.view.Gravity;
import android.widget.Button;
import android.widget.HorizontalScrollView;
import android.widget.LinearLayout;
import android.widget.TextView;

/** Native IME view; candidates and preedit never leave this keyboard until commit. */
final class KeyboardView extends LinearLayout {
    interface Actions {
        void key(int code);
        void literal(int code);
        void select(int index);
        void page(int direction);
        void toggleAscii();
        void toggleLayout();
        void cancel();
        void nextKeyboard();
        void setup();
    }

    private final Actions actions;
    private final TextView preedit;
    private final LinearLayout candidates, keys;
    private final Button mode, previous, next, layout, symbol;
    private final int foreground;
    private boolean shift, symbols;
    private boolean numeric;
    private boolean nineKey;

    KeyboardView(Context context, Actions actions) {
        super(context);
        this.actions = actions;
        setOrientation(VERTICAL);
        boolean dark = (getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK)
                == Configuration.UI_MODE_NIGHT_YES;
        foreground = dark ? Color.WHITE : Color.rgb(24, 36, 29);
        setBackgroundColor(dark ? Color.rgb(29, 38, 33) : Color.rgb(237, 245, 239));
        setPadding(dp(3), dp(4), dp(3), dp(4));
        preedit = new TextView(context);
        preedit.setTextColor(foreground);
        preedit.setTextSize(17);
        preedit.setSingleLine(true);
        preedit.setPadding(dp(10), 0, dp(10), 0);
        addView(preedit, new LayoutParams(-1, dp(30)));
        LinearLayout bar = row();
        previous = button("‹", () -> actions.page(-1));
        next = button("›", () -> actions.page(1));
        bar.addView(previous, new LayoutParams(dp(42), dp(48)));
        HorizontalScrollView scroll = new HorizontalScrollView(context);
        scroll.setHorizontalScrollBarEnabled(false);
        candidates = row();
        scroll.addView(candidates, new LayoutParams(-2, -1));
        bar.addView(scroll, new LayoutParams(0, dp(48), 1));
        bar.addView(next, new LayoutParams(dp(42), dp(48)));
        addView(bar);
        keys = new LinearLayout(context);
        keys.setOrientation(VERTICAL);
        addView(keys);
        LinearLayout bottom = row();
        symbol = button("123", () -> {
            symbols = !symbols;
            if (symbols) actions.cancel();
            rebuild();
        });
        bottom.addView(symbol, weighted(1.2f));
        mode = button("中文", actions::toggleAscii);
        bottom.addView(mode, weighted(1.2f));
        bottom.addView(button("🌐", actions::nextKeyboard), weighted(1));
        bottom.addView(button("空格", () -> actions.key(' ')), weighted(3));
        bottom.addView(button("↵", () -> actions.key(KeyboardController.ENTER)), weighted(1.2f));
        addView(bottom);
        LinearLayout tools = row();
        tools.addView(button("Cancel", actions::cancel), new LayoutParams(0, dp(40), 1));
        layout = button("九宫", actions::toggleLayout);
        tools.addView(layout, new LayoutParams(0, dp(40), 1));
        tools.addView(button("Inkora · Settings", actions::setup), new LayoutParams(0, dp(40), 2));
        addView(tools);
        rebuild();
    }

    void field(boolean numeric) {
        this.numeric = numeric;
        shift = false;
        symbols = numeric;
        rebuild();
    }

    void render(Frame frame, boolean canCompose, int preferredLayout, String status) {
        boolean useNineKey = canCompose && !frame.ascii && preferredLayout == KeyboardController.NINE_KEY;
        if (nineKey != useNineKey) {
            nineKey = useNineKey;
            shift = false;
            symbols = numeric;
            rebuild();
        }
        preedit.setText(frame.preedit.isEmpty() ? status : frame.preedit);
        mode.setText(frame.ascii ? "ABC" : "中文");
        mode.setEnabled(canCompose);
        layout.setText(preferredLayout == KeyboardController.NINE_KEY ? "26键" : "九宫");
        layout.setEnabled(canCompose);
        previous.setEnabled(canCompose && frame.page > 0);
        next.setEnabled(canCompose && frame.candidates.length > 0 && !frame.lastPage);
        candidates.removeAllViews();
        for (int i = 0; i < frame.candidates.length; i++) {
            final int index = i;
            Frame.Candidate candidate = frame.candidates[i];
            String label = candidate.text;
            if (!candidate.comment.isEmpty()) label += " " + candidate.comment;
            Button view = button(label, () -> actions.select(index));
            if (i == frame.highlighted) view.setTypeface(null, Typeface.BOLD);
            candidates.addView(view, new LayoutParams(-2, dp(48)));
        }
    }

    private void rebuild() {
        keys.removeAllViews();
        symbol.setText(symbols ? "返回" : "123");
        if (nineKey && !symbols) {
            rebuildNineKey();
            return;
        }
        String[] rows = symbols
                ? new String[] {"1234567890", "-/:;()$&@\"", ".,?!'#+=*%"}
                : new String[] {"qwertyuiop", "asdfghjkl", "zxcvbnm"};
        for (int r = 0; r < rows.length; r++) {
            LinearLayout line = row();
            if (r == 2) line.addView(button(shift ? "⇧●" : "⇧", () -> {
                shift = !shift; rebuild();
            }), weighted(1.3f));
            for (int i = 0; i < rows[r].length(); i++) {
                final char code = rows[r].charAt(i);
                line.addView(button(Character.toString(shift ? Character.toUpperCase(code) : code), () -> {
                    int value = shift ? Character.toUpperCase(code) : code;
                    if (symbols) actions.literal(value);
                    else actions.key(value);
                    if (shift) { shift = false; rebuild(); }
                }), weighted(1));
            }
            if (r == 2) line.addView(button("⌫", () -> actions.key(KeyboardController.BACKSPACE)), weighted(1.3f));
            keys.addView(line);
        }
    }

    private void rebuildNineKey() {
        LinearLayout body = row();
        LinearLayout grid = new LinearLayout(getContext());
        grid.setOrientation(VERTICAL);
        String[] labels = {"分词\n'", "2\nABC", "3\nDEF", "4\nGHI", "5\nJKL", "6\nMNO", "7\nPQRS", "8\nTUV", "9\nWXYZ"};
        for (int r = 0; r < 3; r++) {
            LinearLayout line = row();
            for (int c = 0; c < 3; c++) {
                int index = r * 3 + c;
                final int code = index == 0 ? '\'' : '1' + index;
                Button key = button(labels[index], () -> actions.key(code));
                key.setTextSize(18);
                key.setContentDescription(index == 0 ? "拼音分词" : labels[index].replace('\n', ' '));
                line.addView(key, new LayoutParams(0, dp(56), 1));
            }
            grid.addView(line);
        }
        body.addView(grid, new LayoutParams(0, -2, 3));
        LinearLayout edits = new LinearLayout(getContext());
        edits.setOrientation(VERTICAL);
        edits.addView(button("⌫", () -> actions.key(KeyboardController.BACKSPACE)), new LayoutParams(-1, dp(56)));
        edits.addView(button("，", () -> actions.key(',')), new LayoutParams(-1, dp(56)));
        edits.addView(button("。", () -> actions.key('.')), new LayoutParams(-1, dp(56)));
        body.addView(edits, new LayoutParams(0, -2, 0.8f));
        keys.addView(body);
    }

    private LinearLayout row() {
        LinearLayout row = new LinearLayout(getContext());
        row.setOrientation(HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        return row;
    }

    private Button button(String label, Runnable action) {
        Button button = new Button(getContext());
        button.setText(label);
        button.setAllCaps(false);
        button.setTextColor(foreground);
        button.setTextSize(17);
        button.setMinWidth(0);
        button.setMinimumWidth(0);
        button.setPadding(0, 0, 0, 0);
        button.setContentDescription(label);
        button.setOnClickListener(view -> action.run());
        return button;
    }

    private LayoutParams weighted(float weight) { return new LayoutParams(0, dp(50), weight); }
    private int dp(int value) { return Math.round(value * getResources().getDisplayMetrics().density); }
}
