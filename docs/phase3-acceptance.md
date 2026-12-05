# Phase 3 acceptance

Phase 3's application baseline was accepted on 2026-12-04; Phase 4 is current.
A successful bundle/controller diagnostic is distinct
from a real installed-source run. Record each application and interaction
separately; do not infer compatibility from another app or from a compiled probe.

## Application ledger

Results below were observed on 2026-12-04. Versions are read from the installed
application bundles; an available application is not a passed test.

| Application | Local version | Composition and Chinese commit | Cocoa/app/Cocoa switching | Editing, physical selection and other cases |
| --- | --- | --- | --- | --- |
| TextEdit | 1.21 | Manually Verified: external `中国` in the fixed round trip | Test Verified + Manually Verified: all 3 checkpoints, expected text, automatic closure | Manually Verified: baseline 1–4; additional cases Pending |
| Notes | 4.13 | Manually Verified: external `中国` in the fixed round trip | Test Verified + Manually Verified: all 3 checkpoints, expected text, automatic closure | Manually Verified: baseline 1–4; additional cases Pending |
| Safari | 27.2 | Manually Verified: external `中国` in the fixed round trip | Test Verified + Manually Verified: all 3 checkpoints, expected text, automatic closure | Manually Verified: baseline 1–4; additional cases Pending |
| Terminal | 2.15 | Manually Verified: external `中国` in the disposable reader | Test Verified + Manually Verified: all 3 checkpoints, expected text, automatic closure | Manually Verified: baseline 1–4; additional cases Pending |
| Zed | 1.31.0 | Manually Verified: candidate display, `你好` commit and external `中国` in the round trip | Test Verified + Manually Verified: all 3 checkpoints, expected text, automatic closure | Manually Verified: baseline 1–4 and geometry correction; additional cases Pending |
| VS Code | 1.148.0 | Manually Verified: external `中国` in the fixed round trip | Test Verified + Manually Verified: all 3 checkpoints, expected text, automatic closure | Manually Verified: baseline 1–4; additional cases Pending |

All six cross-application round trips passed their three automated checkpoints
and operator confirmation. The user separately reported that all six apps passed
all four editing/selection baseline checks. These **24 cases are operator-verified**,
not additional automated assertions. Each intermediate/final expected result was
included in the instructions. No external document text was read by a diagnostic.

The disposable Cocoa client separately passed physical first-candidate selection
with continued typing, independent A/B/A clients, protected-field recovery, and
17 keyboard checkpoints. These remain distinct from the external-app baseline.

## Repeatable app-switch protocol

Build the real client and offline page:

```sh
zig build imk-client-probe-files
zig build imk-client-probe -- --switch-apps --target-app safari --timeout 600
```

Supported targets are `textedit` (default), `notes`, `safari`, `terminal`, `zed`
and `vscode`. Prepare the destination before starting the probe:

| Target | Disposable destination |
| --- | --- |
| TextEdit | A new empty `Inkora-App-Switch.txt`, as described in [development](development.md#cross-application-switching) |
| Notes | A new note created by the operator in their chosen account; the probe does not create, read or remove notes |
| Safari | Open `zig-out/ime-client.html` with Safari; use empty field A |
| Terminal | A new window running the text-reading command below |
| Zed / VS Code | A new empty, unsaved text buffer |

For Terminal, run this disposable reader before typing test text:

```sh
python3 -c 'while True: input("Inkora test (Ctrl+C to stop)> ")'
```

It reads and discards each line without executing or printing its value. Keep
the unsubmitted `中国` line visible for the app-switch check. Ctrl+C ends the
reader. The probe does not start it, type into a shell, or change Terminal settings.

1. In the Apps window, select Inkora manually and type `nihao` without committing.
   Pause until the title advances.
2. Switch to the prepared target, wait two seconds, and select Inkora if needed.
   Type `zhongguo`, pause with the candidate window visible, then Space. Confirm
   `中国` in the target and wait two seconds.
3. Return to the end of the Apps window, type `shijie` and Space. Expect
   `你好世界`, automatic probe closure, and all three logged checkpoints.

The probe checks only its own fixed text, the known target bundle identifier and
Inkora-owned candidate metadata. It samples every 200 ms. Target text, exact
external caret placement and physical input remain operator-confirmed. No
application documents, keystrokes, clipboard contents or screenshots are read.
The target argument is valid only with `--switch-apps`; the tool never launches
the target or changes the selected source.

## Editing and selection protocol

The Phase 3 application baseline follows the project brief: Chinese composition
and commit, candidate selection, pinyin deletion and cancellation in each of the
six listed applications. Checks 1–4 below cover that baseline; app-switch results
alone do not establish it. Checks 5–6 and the environment matrix remain additional
coverage and must keep their separate status.

Use fresh disposable text for each application. In Terminal, use the reader
above and a fresh line for each case; do not send the test strings to a shell.

1. Type `nihaox`, Backspace, Space. Expect `你好` and a hidden candidate window.
2. Type another `nihao`, then Escape. Existing committed text must stay intact.
3. Type `nihao`, then 1. Expect the actual first candidate from the bootstrap
   dictionary; record the observed result rather than assuming every schema order.
4. Type `nihao`, physically click the first candidate, then type `zhongguo` and
   Space without clicking back into the editor. Expect continued Chinese input
   and the same application/text focus.
5. Type `shi`; observe Down/Up highlight changes and PageDown/PageUp page changes,
   then Escape. Record visual observations explicitly.
6. Repeat `n`, `i`, Backspace, `i`. The panel should follow the caret, preserve
   legible text and avoid clipping. Repeat near the available display edges.

For a compact baseline run, perform checks 1–4 consecutively from empty test
text. Check 1 should leave `你好`; check 2 must leave that unchanged; check 3
should append the bootstrap schema's first `nihao` candidate; check 4 should
append another first candidate followed by `中国`, without refocusing after the
physical click. With the expected first candidate `你好`, the final text is
`你好你好你好中国`. Report each application and any differing intermediate result.
In Terminal, press Return before starting to obtain a fresh reader prompt; the
four checks use Space/1/mouse commits and require no line submission.

The Safari page provides two native textarea elements for independent-field
checks. It contains no scripts or submission mechanism; it cannot automatically
declare an IME pass. No browser automation result is a native Safari input result.

## Remaining environment coverage

Protected-field behavior outside the native Cocoa probe, additional keyboard
layouts, full-screen windows, Spaces and multiple physical displays remain
separate pending cases. Document the actual hardware and observed behavior.
Do not label unperformed cases as passed or blocked. The accepted application
baseline permits Phase 4 to proceed; the additional matrix and broader release
stress testing retain their pending status toward Phase 6.
