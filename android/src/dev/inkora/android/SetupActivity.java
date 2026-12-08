package dev.inkora.android;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;
import android.provider.Settings;
import android.text.InputType;
import android.view.inputmethod.InputMethodManager;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.io.IOException;

/** Explicit setup only. It never enables/selects a keyboard or types fixtures. */
public final class SetupActivity extends Activity {
    private TextView status;
    private Button prepare;

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        ScrollView scroll = new ScrollView(this);
        LinearLayout content = new LinearLayout(this);
        content.setOrientation(LinearLayout.VERTICAL);
        int padding = Math.round(24 * getResources().getDisplayMetrics().density);
        content.setPadding(padding, padding, padding, padding);
        scroll.addView(content);
        TextView title = new TextView(this);
        title.setText("Inkora");
        title.setTextSize(30);
        content.addView(title);
        TextView description = new TextView(this);
        description.setText("Offline full and nine-key pinyin. Prepare the private dictionary first, then enable Inkora in Android settings. "
                + "Use 九宫 / 26键 to switch layouts. Nine-key 2–9 spells pinyin; 分词 separates syllables. "
                + "Preedit appears in the keyboard until you choose a candidate or press space. "
                + "Password, email, number and no-learning fields use direct input without Rime.");
        content.addView(description);
        status = new TextView(this);
        content.addView(status);
        prepare = button("1 · Prepare private dictionary", this::prepare);
        content.addView(prepare);
        content.addView(button("2 · Open keyboard settings", () ->
                startActivity(new Intent(Settings.ACTION_INPUT_METHOD_SETTINGS))));
        content.addView(button("3 · Choose keyboard", () ->
                ((InputMethodManager) getSystemService(INPUT_METHOD_SERVICE)).showInputMethodPicker()));
        sample(content, "Try full or nine-key pinyin", InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_MULTI_LINE);
        sample(content, "Try password (direct input)", InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD);
        sample(content, "Try numbers (direct input)", InputType.TYPE_CLASS_NUMBER);
        TextView notices = new TextView(this);
        notices.setText("Local prototype · no network permission · no telemetry. "
                + "Bootstrap pinyin-simp data: Apache-2.0. Dependency notices are bundled in assets/notices. "
                + "Device compatibility and release review remain pending.");
        content.addView(notices);
        setContentView(scroll);
        updateStatus();
    }

    private void updateStatus() {
        try { status.setText(new ProfileStore(this).ready() ? "Private dictionary ready" : "Private dictionary not prepared"); }
        catch (IOException failure) { status.setText("Bootstrap assets unavailable"); }
    }

    private void prepare() {
        prepare.setEnabled(false);
        status.setText("Preparing offline… Keep another keyboard selected during preparation.");
        new Thread(() -> {
            boolean success = false;
            try { NativeEngine.load(); new ProfileStore(this).prepare(); success = true; }
            catch (IOException | RuntimeException | LinkageError failure) {
                // Fixed status only: native errors, paths and input are never logged.
            }
            final boolean ready = success;
            runOnUiThread(() -> {
                if (isFinishing() || isDestroyed()) return;
                prepare.setEnabled(true);
                status.setText(ready ? "Private dictionary ready" :
                        "Preparation failed. Select another keyboard, return here and retry. Existing files are preserved.");
            });
        }, "inkora-prepare").start();
    }

    private Button button(String label, Runnable action) {
        Button button = new Button(this);
        button.setText(label);
        button.setAllCaps(false);
        button.setOnClickListener(view -> action.run());
        return button;
    }

    private void sample(LinearLayout content, String hint, int type) {
        EditText field = new EditText(this);
        field.setHint(hint);
        field.setInputType(type);
        field.setSaveEnabled(false);
        field.setImportantForAutofill(android.view.View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS);
        content.addView(field);
    }
}
