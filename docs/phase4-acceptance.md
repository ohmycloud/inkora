# Phase 4 installed Ice acceptance

This ledger covers the Ice profile installed on 2026-12-04. The accepted
[Phase 3 bootstrap baseline](phase3-acceptance.md) remains separate evidence;
its application results are not automatically attributed to Ice.

## Installed configuration

The authorized safe build uses `rime_ice`, simplified output, Emoji enabled and
ASCII disabled. Prepared data retains Ice revision
`927e1cf1d3eeb9bf4be85e3f684dba4dd485b6f6` with Inkora's separate v3 OpenCC,
private math and Unicode scalar adapters. Shared data and user learning have
independent Inkora-owned paths. The latest update changes only that prepared-data
path in configuration and preserves the previous app/configuration and v2 data.
The previous app and startup evidence remain in the backup/update directories
listed in [the installed checkpoint](phase4-data.md#installed-development-checkpoint).

## Real-client ledger

| Client | Ice composition and commit | Cocoa/client/Cocoa switching | Additional editing/selection |
| --- | --- | --- | --- |
| Cocoa probe | Test Verified + Manually Verified: basic candidate window and exact commit; automatic closure | Pending for the Ice profile | Pending for the Ice profile |
| Zed 1.31.0 | Pending | Skipped by operator on 2026-12-04; no pass asserted | Pending |
| TextEdit | Pending | Pending | Pending |
| Notes | Pending | Pending | Pending |
| Safari | Pending | Pending | Pending |
| Terminal | Pending | Pending | Pending |
| VS Code | Pending | Pending | Pending |

The basic Cocoa probe exited with code 0. The user confirmed success and automatic
window closure. A previously observed macOS `IMKCFRunLoopWakeUpReliable`
diagnostic accompanied that successful run; it was not suppressed.
That manual acceptance belongs to the earlier v2 build. The later v3 update has
automated startup/controller/plugin evidence, without a new external-client
manual pass.

The later Zed round trip was skipped at the user's request. The probe had timed
out at its first stage without observing composition or a candidate window and
has exited. The disposable Zed file is retained; its contents were not read.
This run adds no successful checkpoint and does not invalidate the earlier
bootstrap baseline or the separate basic Ice Cocoa result.

## Repeatable full-pinyin app switch

Use a new empty disposable destination, then run:

```sh
zig build imk-client-probe -- --switch-apps --target-app zed --timeout 600
```

1. In the Apps window, manually choose Inkora. Type `nihao` without committing
   and pause for two seconds with candidates visible.
2. Switch to the empty target, pause for two seconds, then type `zhongguo`.
   Pause with candidates visible, press Space and pause again. Confirm `中国`.
3. Return to the end of the Apps text. Type `shijie`, pause with candidates
   visible, then Space. Confirm `你好世界` and automatic window closure.

Record the three automated checkpoints and operator confirmation separately.
The probe observes only its own fixed text, the target's bundle identifier and
Inkora-owned candidate-window metadata. It never reads the external document.
Each application needs its own result. Display placement, mouse behavior and
the four editing/selection checks remain separate from an app-switch pass.

## Schema and option coverage

| Case | Automated evidence | Installed manual acceptance |
| --- | --- | --- |
| Full pinyin | Real engine, bundle and configured native-controller checks | Basic Cocoa path accepted |
| Flypy | Real engine and configured native-controller schema-menu selection | Pending |
| Traditional output | Exact conversions, Control+Shift+4 and per-client option isolation | Pending |
| Emoji on/off | Real full/Flypy candidates and configured controller checks | Visual confirmation Pending |
| ASCII defaults | Engine and configured controller bypass/recovery | Pending |
| Learning/custom phrases | Persistence, offline archive/restore, validated phrase import with exact backups, schema isolation and reload without deployment | Not inferred from the basic Cocoa run |

Schema-menu automation observes production controller callbacks with isolated
native fixture clients. It does not synthesize global keys or establish physical
F4 delivery by macOS, external-client transport, or physical menu clicks.

The schema-menu correction passes six configured native runs: full pinyin,
Flypy and ASCII defaults in debug and safe. Tests cover keyboard/candidate-action
selection, no menu-label commit, traditional toggles, ASCII-mode access,
Escape restoration, protected-input interruption and deactivation cleanup.
The correction is installed with the previous app/configuration preserved and
the active full-pinyin configuration unchanged. This adds automated evidence;
the manual columns above remain unchanged.

Offline phrase imports pass unit, real-engine and process-level fixture checks:
live runtimes refuse maintenance, invalid imports preserve existing files,
previous canonical tables can be reimported, and full/Flypy load their separate
tables after restart without deployment. All checks use isolated Inkora fixtures;
they do not change the installed service or add an external-client manual pass.

The v3 plugin matrix passes 60/60 checks in debug and safe, covering both schemas'
English/mixed/radical paths, character selection, Unicode, number/money, calendar,
UUID and calculator functionality. All six configured native runs pass again;
the signed installed v3 service owns its endpoint/workspace lock, starts without
stderr and deploys both adapters. These add automated evidence only. Phase 5
development can proceed after the Phase 4 engine/data gate; the manual table
and distribution audit remain pending.

Schema/default changes require a validated configuration, preservation of the
current configuration and a controlled service restart. Do not enable/select an
input source programmatically. No manual result above completes all of Phase 4;
broader schema/plugin compatibility and redistribution review remain separate.
