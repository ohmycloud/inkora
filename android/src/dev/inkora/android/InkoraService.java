package dev.inkora.android;

import android.content.Intent;
import android.inputmethodservice.InputMethodService;
import android.view.View;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputConnection;
import java.io.IOException;

/** Android owns the connection; core owns Rime. All runtime calls use this thread. */
public final class InkoraService extends InputMethodService implements KeyboardView.Actions {
    private NativeEngine engine;
    private KeyboardController controller = new KeyboardController(null);
    private KeyboardView keyboard;
    private final SelectionTracker selection = new SelectionTracker();
    private KeyboardController.Editor bound;
    // Only a layout choice survives bindings. Composition and sessions do not.
    private int preferredLayout = KeyboardController.FULL_PINYIN;
    private String status = "Inkora · Open Settings to prepare Chinese";

    @Override public void syllable(int index) {
        if (controller != null) { controller.syllable(index); render(); }
    }

    @Override public View onCreateInputView() {
        keyboard = new KeyboardView(this, this);
        EditorInfo info = getCurrentInputEditorInfo();
        keyboard.field(info != null && EditorPolicy.numeric(info.inputType));
        render();
        return keyboard;
    }

    @Override public boolean onEvaluateFullscreenMode() { return false; }

    @Override public void onStartInput(EditorInfo info, boolean restarting) { bind(info); }

    @Override public void onStartInputView(EditorInfo info, boolean restarting) {
        if (bound == null) bind(info);
        if (keyboard != null) keyboard.field(EditorPolicy.numeric(info.inputType));
        render();
    }

    private void bind(EditorInfo info) {
        release();
        InputConnection connection = getCurrentInputConnection();
        if (connection == null || info == null) { render(); return; }
        selection.reset(info.initialSelStart, info.initialSelEnd);
        // Capture this binding. Never resolve a later field while delivering a commit.
        bound = new KeyboardController.Editor() {
            @Override public boolean commit(String text) {
                boolean accepted = connection.commitText(text, 1);
                if (accepted) selection.committed(text.length());
                return accepted;
            }
            @Override public boolean deleteCodePoint() {
                if (selection.hasSelection()) return commit("");
                boolean accepted = connection.deleteSurroundingTextInCodePoints(1, 0);
                if (accepted) selection.deleted();
                return accepted;
            }
            @Override public boolean enter() {
                int action = info.imeOptions & EditorInfo.IME_MASK_ACTION;
                if ((info.imeOptions & EditorInfo.IME_FLAG_NO_ENTER_ACTION) == 0
                        && action != EditorInfo.IME_ACTION_NONE
                        && action != EditorInfo.IME_ACTION_UNSPECIFIED) {
                    return connection.performEditorAction(action);
                }
                return commit("\n");
            }
        };
        boolean direct = EditorPolicy.direct(info.inputType, info.imeOptions);
        status = direct ? "Inkora · Direct input · Learning off" : "Inkora · Full pinyin";
        try {
            if (!direct) {
                ProfileStore profile = new ProfileStore(this);
                if (profile.ready()) {
                    NativeEngine.load();
                    engine = new NativeEngine(profile.shared, profile.user, false);
                    controller = new KeyboardController(engine);
                } else {
                    status = "Inkora · Open Settings to prepare Chinese";
                }
            }
            controller.start(bound, direct);
            if (controller.canCompose()) controller.setLayout(preferredLayout);
        } catch (IOException | RuntimeException | LinkageError failure) {
            unavailable();
        }
        if (keyboard != null) keyboard.field(EditorPolicy.numeric(info.inputType));
        render();
    }

    // Preedit is local to the keyboard, so interruption discards without writing
    // composing/committed text to any connection. The base methods do write it.
    @Override public void onFinishInputView(boolean finishingInput) { release(); render(); }
    @Override public void onFinishInput() { release(); render(); }
    @Override public void onUnbindInput() { release(); super.onUnbindInput(); }
    @Override public void onDestroy() { release(); super.onDestroy(); }

    @Override public void onUpdateSelection(int oldStart, int oldEnd, int newStart,
            int newEnd, int candidatesStart, int candidatesEnd) {
        if (selection.external(oldStart, oldEnd, newStart, newEnd)
                && !controller.frame().preedit.isEmpty()) perform(() -> controller.cancel());
    }

    private void release() {
        bound = null;
        selection.reset(-1, -1);
        try { controller.close(); }
        catch (RuntimeException failure) { /* Runtime finalization also destroys sessions. */ }
        controller = new KeyboardController(null);
        if (engine != null) {
            try { engine.close(); }
            catch (RuntimeException failure) { /* No editor operation is retried. */ }
            engine = null;
        }
    }

    private void unavailable() {
        KeyboardController.Editor previous = bound;
        release();
        bound = previous;
        if (bound != null) controller.start(bound, true);
        status = "Inkora · Chinese unavailable · Open Settings";
    }

    private void perform(Runnable action) {
        try { action.run(); }
        catch (RuntimeException | LinkageError failure) { unavailable(); }
        render();
    }

    private void render() {
        if (keyboard != null) {
            String message = controller.canCompose()
                    ? (controller.frame().ascii ? "Inkora · Direct ABC"
                       : controller.layout() == KeyboardController.NINE_KEY ? "Inkora · Nine-key pinyin" : "Inkora · Full pinyin")
                    : status;
            keyboard.render(controller.frame(), controller.canCompose(), controller.layout(), message);
        }
    }

    @Override public void key(int code) { perform(() -> controller.key(code)); }
    @Override public void literal(int code) { perform(() -> controller.literal(code)); }
    @Override public void select(int index) { perform(() -> controller.select(index)); }
    @Override public void page(int direction) { perform(() -> controller.page(direction)); }
    @Override public void toggleAscii() { perform(() -> controller.toggleAscii()); }
    @Override public void toggleLayout() {
        perform(() -> {
            if (!controller.canCompose()) return;
            int target = controller.layout() == KeyboardController.NINE_KEY
                    ? KeyboardController.FULL_PINYIN : KeyboardController.NINE_KEY;
            controller.setLayout(target);
            preferredLayout = target;
        });
    }
    @Override public void cancel() { perform(() -> controller.cancel()); }
    @Override public void nextKeyboard() {
        if (switchToNextInputMethod(false)) release();
        else ((android.view.inputmethod.InputMethodManager) getSystemService(INPUT_METHOD_SERVICE)).showInputMethodPicker();
        render();
    }
    @Override public void setup() {
        release();
        requestHideSelf(0);
        startActivity(new Intent(this, SetupActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
    }
}
