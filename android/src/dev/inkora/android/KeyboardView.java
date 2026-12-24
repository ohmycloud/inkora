package dev.inkora.android;

import android.content.Context;
import android.content.SharedPreferences;
import android.app.AlertDialog;
import android.widget.ScrollView;
import android.content.res.Configuration;
import android.graphics.Color;
import android.graphics.Typeface;
import android.view.Gravity;
import android.view.View;
import android.view.MotionEvent;
import android.view.WindowManager;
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
        void syllable(int index);
        void page(int direction);
        void toggleAscii();
        void toggleLayout();
        void cancel();
        void nextKeyboard();
        void setup();
    }

    private final Actions actions;
    private final LinearLayout content;
    private final LinearLayout choices, expanded;
    private final ScrollView expandedScroll;
    private final KeyboardGeometry geometry = new KeyboardGeometry();
    private final SharedPreferences preferences;
    private float floatX = 0.5f, floatY, dragX, dragY;
    private Frame rendered;
    private boolean expand;
    private String[] syllables;
    private final TextView preedit;
    private final LinearLayout candidates, keys;
    private final Button mode, previous, next, layout, symbol, expandButton;
    private final int foreground;
    private boolean shift, symbols;
    private boolean numeric;
    private boolean nineKey;

    KeyboardView(Context context, Actions actions) {
        super(context);
        this.actions = actions;
        preferences = context.getSharedPreferences("inkora-keyboard-layout", Context.MODE_PRIVATE);
        geometry.size = Math.max(0, Math.min(2, preferences.getInt("height", 1)));
        geometry.spacing = Math.max(0, Math.min(2, preferences.getInt("spacing", 1)));
        geometry.position = Math.max(0, Math.min(3, preferences.getInt("position", 0)));
        floatX = preferences.getFloat("floatX", 0.5f); floatY = preferences.getFloat("floatY", 0);
        if (!Float.isFinite(floatX)) floatX = 0.5f; if (!Float.isFinite(floatY)) floatY = 0;
        floatX = Math.max(0, Math.min(1, floatX)); floatY = Math.max(0, Math.min(40, floatY));
        content = new LinearLayout(context);
        content.setOrientation(VERTICAL);
        addView(content, new LayoutParams(-1, -2));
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
        content.addView(preedit, new LayoutParams(-1, dp(30)));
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
        content.addView(bar);
        HorizontalScrollView syllableScroll = new HorizontalScrollView(context);
        choices = row(); syllableScroll.addView(choices);
        content.addView(syllableScroll, new LayoutParams(-1, dp(40)));
        expanded = new LinearLayout(context); expanded.setOrientation(VERTICAL);
        expandedScroll = new ScrollView(context); expandedScroll.addView(expanded);
        expandedScroll.setVisibility(GONE);
        content.addView(expandedScroll, new LayoutParams(-1, dp(150)));
        keys = new LinearLayout(context);
        keys.setOrientation(VERTICAL);
        content.addView(keys);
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
        content.addView(bottom);
        LinearLayout tools = row();
        tools.addView(button("Cancel", actions::cancel), new LayoutParams(0, dp(40), 1));
        layout = button("九宫", actions::toggleLayout);
        tools.addView(layout, new LayoutParams(0, dp(40), 1));
        expandButton = button("展开", () -> {
            expand = !expand;
            expandedScroll.setVisibility(expand ? VISIBLE : GONE);
            if (rendered != null) render(rendered, mode.isEnabled(), nineKey ? KeyboardController.NINE_KEY : KeyboardController.FULL_PINYIN, "Inkora");
        });
        tools.addView(expandButton, new LayoutParams(0, dp(40), 1));
        tools.addView(button("布局", this::layoutOptions), new LayoutParams(0, dp(40), 1));
        Button handle = button("↔", () -> {});
        handle.setContentDescription("拖动悬浮键盘");
        handle.setOnTouchListener((view, event) -> {
            if (geometry.position != 3) return false;
            if (event.getActionMasked() == MotionEvent.ACTION_DOWN) { dragX = event.getRawX(); dragY = event.getRawY(); return true; }
            if (event.getActionMasked() == MotionEvent.ACTION_MOVE) {
                floatX = Math.max(0, Math.min(1, floatX + (event.getRawX() - dragX) / Math.max(1, getWidth() - content.getWidth())));
                floatY = Math.max(0, Math.min(40, floatY + (event.getRawY() - dragY) / getResources().getDisplayMetrics().density));
                dragX = event.getRawX(); dragY = event.getRawY(); applyGeometry(); return true;
            }
            if (event.getActionMasked() == MotionEvent.ACTION_UP || event.getActionMasked() == MotionEvent.ACTION_CANCEL) {
                preferences.edit().putFloat("floatX", floatX).putFloat("floatY", floatY).apply(); return true;
            }
            return false;
        });
        tools.addView(handle, new LayoutParams(0, dp(40), 1));
        tools.addView(button("设置", actions::setup), new LayoutParams(0, dp(40), 1));
        content.addView(tools);
        rebuild();
    }

    void field(boolean numeric) {
        this.numeric = numeric;
        expand = false; expandedScroll.setVisibility(GONE);
        shift = false;
        symbols = numeric;
        rebuild();
    }

    void render(Frame frame, boolean canCompose, int preferredLayout, String status) {
        rendered = frame;
        if (!canCompose || frame.candidates.length == 0) expand = false;
        expandedScroll.setVisibility(expand ? VISIBLE : GONE);
        expandButton.setText(expand ? "收起" : "展开");
        expandButton.setEnabled(canCompose && frame.candidates.length > 0);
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
        expanded.removeAllViews(); choices.removeAllViews();
        if (useNineKey && !frame.preedit.isEmpty()) {
            if (syllables == null) syllables = NativeEngine.syllables();
            String digits = frame.preedit.replace(" ", "");
            int first = 0; while (first < digits.length() && (Character.isLetter(digits.charAt(first)) || digits.charAt(first) == '\'')) first++;
            digits = digits.substring(first);
            int visible = 0;
            for (int i = 0; i < syllables.length && visible < 48; i++) {
                String word = syllables[i]; StringBuilder code = new StringBuilder();
                for (int k = 0; k < word.length(); k++) code.append("22233344455566677778889999".charAt(word.charAt(k) - 'a'));
                if (!digits.startsWith(code.toString())) continue;
                final int id = i;
                choices.addView(button(word, () -> { if (rendered == frame) actions.syllable(id); }), new LayoutParams(-2, dp(40)));
                visible++;
            }
        }
        ((View)choices.getParent()).setVisibility(choices.getChildCount() > 0 ? VISIBLE : GONE);
        for (int i = 0; i < frame.candidates.length; i++) {
            final int index = i;
            Frame.Candidate candidate = frame.candidates[i];
            String label = candidate.text;
            if (!candidate.comment.isEmpty()) label += " " + candidate.comment;
            Button view = button(label, () -> { if (rendered == frame) actions.select(index); });
            if (i == frame.highlighted) view.setTypeface(null, Typeface.BOLD);
            candidates.addView(view, new LayoutParams(-2, dp(48)));
            if (expand) {
                if (i % 2 == 0) expanded.addView(row());
                LinearLayout line = (LinearLayout) expanded.getChildAt(expanded.getChildCount() - 1);
                line.addView(button(label, () -> { if (rendered == frame) actions.select(index); }), new LayoutParams(0, dp(54), 1));
            }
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
                line.addView(key, weighted(1));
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
        button.setPadding(dp(geometry.gap()), 0, dp(geometry.gap()), 0);
        button.setContentDescription(label);
        button.setOnClickListener(view -> action.run());
        return button;
    }

    @Override protected void onSizeChanged(int w, int h, int oldw, int oldh) {
        super.onSizeChanged(w, h, oldw, oldh); applyGeometry();
    }
    private void applyGeometry() {
        int available = Math.round(getWidth() / getResources().getDisplayMetrics().density);
        LayoutParams params = (LayoutParams) content.getLayoutParams();
        params.width = available == 0 ? -1 : dp(geometry.width(available));
        params.gravity = geometry.position == 1 ? Gravity.LEFT : geometry.position == 2 ? Gravity.RIGHT : Gravity.CENTER_HORIZONTAL;
        content.setLayoutParams(params);
        content.setTranslationX(geometry.position == 3 ? (getWidth() - params.width) * (floatX - 0.5f) : 0);
        setPadding(dp(3), dp(4 + (geometry.position == 3 ? Math.round(floatY) : 0)), dp(3), dp(4));
    }
    private void showLayoutDialog(AlertDialog dialog) {
        WindowManager.LayoutParams window = dialog.getWindow().getAttributes();
        window.token = getWindowToken();
        dialog.getWindow().setAttributes(window);
        dialog.getWindow().setType(WindowManager.LayoutParams.TYPE_APPLICATION_ATTACHED_DIALOG);
        dialog.getWindow().addFlags(WindowManager.LayoutParams.FLAG_ALT_FOCUSABLE_IM);
        dialog.show();
    }
    private void layoutOptions() {
        String[] groups = {"键盘高度", "按键间距", "布局方式"};
        showLayoutDialog(new AlertDialog.Builder(getContext()).setTitle("键盘布局")
                .setItems(groups, (groupDialog, group) -> {
            String[][] labels = {{"紧凑 · 44", "标准 · 50", "加高 · 58"}, {"紧凑", "标准", "宽松"}, {"全宽", "左手", "右手", "悬浮（键盘区域内）"}};
            int selected = group == 0 ? geometry.size : group == 1 ? geometry.spacing : geometry.position;
            showLayoutDialog(new AlertDialog.Builder(getContext()).setTitle(groups[group])
                    .setSingleChoiceItems(labels[group], selected, (choiceDialog, choice) -> {
                if (group == 0) geometry.size = choice;
                if (group == 1) geometry.spacing = choice;
                if (group == 2) geometry.position = choice;
                preferences.edit().putInt("height", geometry.size).putInt("spacing", geometry.spacing).putInt("position", geometry.position).apply();
                applyGeometry(); rebuild(); choiceDialog.dismiss();
            }).create());
        }).create());
    }
    private LayoutParams weighted(float weight) {
        LayoutParams params = new LayoutParams(0, dp(geometry.keyHeight()), weight);
        params.setMargins(dp(geometry.gap()), dp(geometry.gap()), dp(geometry.gap()), dp(geometry.gap()));
        return params;
    }
    private int dp(int value) { return Math.round(value * getResources().getDisplayMetrics().density); }
}
