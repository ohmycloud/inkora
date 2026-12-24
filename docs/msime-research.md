# MSIME comparison and adoption proposal

Research date: **2026-12-23 (UTC)**. Scope: official documentation, selected
upstream source and Inkora's existing implementation. No MSIME application was
installed or exercised, and no other input method's user data was accessed.
This records the original research deliverable. The user subsequently authorized
implementation of the ordered proposal with final manual acceptance deferred.
See [the delivery ledger](msime-delivery.md) for implementation and verification;
the original evidence and proposed scope below remain the research snapshot.

## Recommendation

Adopt MSIME's useful interaction patterns within Inkora's existing Zig,
librime C ABI, nanoui and native mobile architecture. First finish the current
Phase 6 reliability work. Then make existing Ice capabilities discoverable and
measure input quality before adding correction controls, bilingual aids or model
reranking. A new engine is not required for this proposal.

The strongest candidates are installation/version visibility, explicit English
input controls, separately configurable typo correction, offline candidate
glosses, mobile ergonomics and evidence-based evaluation. Local model reranking
deserves an experiment rather than an immediate default-on integration.

## Evidence and version boundaries

- The [feature gallery](https://msime.app/features/) describes Windows examples;
  it is not a feature guarantee for every host. The official
  [macOS](https://msime.app/docs/macos/),
  [Android](https://msime.app/docs/android/) and
  [iOS](https://msime.app/docs/ios/) guides provide separate platform contracts.
  The mobile guides describe beta products and warn about release differences.
- The macOS guide currently points to `macos-v0.52.0`. The tag ref resolved to
  `4758c648420cd198ddf5bba68d03f102092b3ac9`. This does not establish that the
  guide names the latest release. Some guides still refer to `develop`; the
  source snapshot inspected here is `main`, resolved independently below.
- MSIME source snapshot:
  [`e9dd81056bea50dd2482a973138b07ebc3e99e95`](https://github.com/metasequoiaime/msime/tree/e9dd81056bea50dd2482a973138b07ebc3e99e95).
  Reviewed the root and engine Cargo manifests, alongside the public repository
  architecture description. This was a targeted review, not a source audit.
- Model source snapshot:
  [`b51c40196a962b1242addc0744b23ff945e75e93`](https://github.com/metasequoiaime/chinese-ime-lm/tree/b51c40196a962b1242addc0744b23ff945e75e93).
  Reviewed the inference manifest, standalone FFI README and C header.
- Documentation is not fully synchronized: the macOS guide and
  [privacy policy](https://msime.app/privacy/) disagree about the default
  candidate-translation provider. The guide describes manual macOS updates,
  while the repository overview mentions Sparkle. Treat these as unresolved
  release-specific details, not behavior verified on a device.

## Comparison with Inkora

Inkora statuses below describe repository implementation and the existing
verification ledger, not newly completed installed acceptance.

| Area | MSIME evidence | Inkora today | Adoption decision |
| --- | --- | --- | --- |
| Installation and updates | macOS separates a settings/installer application from the registered IMK bundle and documents refreshing that bundle. [Guide](https://msime.app/docs/macos/) | Signed developer bundle, explicit installer and bounded restart tool exist; the macOS 27.3 incident exposed an old registered copy versus a newer Applications copy. | Highest priority: show running/installed versions and paths, detect mismatch and provide an explicit backed-up update workflow. |
| English and mixed input | Dedicated English candidate mode and bilingual controls are documented. [macOS](https://msime.app/docs/macos/) | Ice already has `melt_eng`, casing and `cn_en`; fixed checks include English and `qqhao` to `QQ号`. Dedicated English-mode UX and broad spelling recall are not established. | Improve discoverability, controls and measured coverage before replacing translators. |
| Typo correction | Separate controls for transposition, neighboring keys, missing letters and extra letters, with a visible correction marker. [Windows](https://msime.app/docs/windows/) | Eight fuzzy-sound preferences and Ice's pronunciation/error hints exist. These do not establish four independent keyboard-typo correction policies. | Add bounded opt-in policies only after a correction baseline; keep fuzzy sound matching separate. |
| Candidate glosses | Local English definitions can accompany candidates; optional translation can commit a chosen gloss. [Repository](https://github.com/metasequoiaime/msime) | Candidate comments render, but no bilingual definition package or separate translated-commit action is implemented. | Offline display-only glosses first; explicit translated commit later. |
| Sentence models | Optional local reranking; platform settings and defaults differ. [Model](https://msime.app/model/) | Rime sentence generation exists; no neural reranker or Wanxiang grammar model is integrated. Optional vocabulary packages are not sentence models. | Independent experiment after metadata, latency and selection-identity gates. |
| Extra schemes and auxiliary codes | Multiple double-pinyin layouts and auxiliary-code hints/filtering are documented. [Features](https://msime.app/features/) | Desktop supports bootstrap, Ice full pinyin and Flypy; there is radical lookup, but no general six-code selector. | Add schemes only when requested; define code filtering separately from a visual hint. |
| Local utilities | Date, Unicode, temporary language and other shortcut modes. [macOS](https://msime.app/docs/macos/) | Date, lunar date, Unicode, numbers, money, UUIDs and calculator already have Ice fixtures. | Add a searchable feature/help entry; preserve existing schema triggers. |
| Vocabulary management | Query/edit/import and candidate-management interactions. [Features](https://msime.app/features/), [iOS](https://msime.app/docs/ios/) | Built-in Ice, three verified optional packages, offline phrase import and reversible learning maintenance exist on desktop. | Improve browse/validation UX; keep schema-scoped backups and offline maintenance. |
| Mobile typing | Nine-key and QWERTY, configurable geometry, one-handed/floating layouts and hardware-keyboard behavior. [Android](https://msime.app/docs/android/) | Both mobile hosts already implement nine-key and QWERTY with bootstrap data; physical-device acceptance remains pending. Ice and ergonomic layout controls are not integrated. | Validate existing devices first, then keyboard height, candidate expansion and nine-key disambiguation; larger layout modes follow. |
| Mode preferences | Android remembers a user-selected mode per app while special fields temporarily use English. [Android](https://msime.app/docs/android/) | Per-client state and protected/direct-field policies exist; they are not a persistent per-app preference system. | Consider bounded explicit app preferences; never carry composition between clients. |
| Scriptable sessions | Desktop candidate JSON and JSONL sessions, including generation-aware selection. [CLI guide](https://msime.app/docs/cli-mcp/) | CLI, native probes and a generation-checked mobile ABI exist; no general candidate-query JSON or MCP service. | Start with a fresh-workspace JSON query for regression tooling; MCP is optional later work. |
| Shared architecture | Shared engine/runtime with native system hosts. [Repository](https://github.com/metasequoiaime/msime) | Core/application state already stays outside platform APIs; hosts call core through public boundaries. | Preserve this architecture; share new policy rather than copying it into each host. |

Relevant Inkora evidence:
[Ice fixtures](../src/diagnostics/ice.zig),
[data verification](phase4-data.md), [preferences](phase5-preferences.md),
[dictionaries](dictionaries.md), [Android](android.md), [iOS](ios.md),
[development and restart](development.md), [verification ledger](roadmap.md).
The pinned Ice schema includes English, mixed-language translators and a
pronunciation-hint filter; their presence alone does not prove every completion
or typo scenario. Mobile profiles still exclude Ice.

## Proposed delivery sequence

The order below is a recommendation, not authorization to start implementation
or install an updated input source. Sizes are relative engineering scope, not
delivery commitments. Existing Phase 6 manual/release gates remain open.

### Stage 0 — reliability and an observable baseline

**Priority: first. Scope: medium. Phase: current Phase 6.**

1. Add a read-only health view: the active service path/build, installed bundle
   path/build, settings build, supported configuration versions, profile and
   endpoint readiness. Identify an old registered copy without deleting it.
   Updates retain a full previous package, use normal termination and verify the
   new process path and endpoint. Installation remains an explicit action.
2. Expose existing feature help with scheme-specific triggers. Show users that
   English/mixed input and local utilities already exist. Do not invent new
   shortcuts that conflict with Shift chords or pinned schema bindings.
3. Add an offline JSON candidate query and a curated synthetic quality suite.
   Use a fresh private workspace, never the installed service or learned data.
   This is a proposed addition; no new command is exposed in this research pass.

Acceptance: reproduce the old/new copy mismatch without configuration loss;
verify current-version and missing-service cases; preserve drafts during errors.
Record top-1 and top-k results, candidate-pool recall, corrected regressions and
latency per category. Label all fixtures separately from physical typing and
external-client acceptance. Complete installed settings/Shift verification for
the existing macOS fix before claiming that incident resolved.

### Stage 1 — everyday input efficiency

**Priority: next. Scope: medium to large. Depends on Stage 0 measurements.**

- Add explicit English/bilingual preferences around verified Ice behavior.
  Check case preservation, partial English completion, mixed terms, literal
  identifiers and full/Flypy differences with independent fixtures.
- Introduce separate, default-off typo controls. Prefer bounded alternatives
  when the spelling is invalid, mark corrected suggestions and preserve the
  original preedit. Verify that valid spellings and intentional identifiers do
  not silently become another word. Do not label fuzzy sounds as typo repair.
- Decide whether per-app defaults are wanted. Keep any mode preference separate
  from client composition and from password/URL/email/numeric field overrides.
  An interrupted client must not inherit another client's pending Shift state.

Acceptance: report improvements and newly wrong first choices separately; exact
candidate selection must still commit once. Test disabled-feature equivalence,
composition cancellation, keyboard shortcuts, two-client isolation and protected
input. Any Ice/data change requires explicit preparation and the full existing
Ice gates; installed six-app behavior remains a separate manual matrix.

### Stage 2 — offline definitions and candidate assistance

**Priority: optional after Stage 1. Scope: medium.**

Start with a small, separately reviewed offline English-gloss package. Definition
display must not alter candidate text, ordering or normal commit. Add an explicit
translated-commit action only if requested, with a chooser for multiple meanings.
Keep these two actions distinct in core.

Reuse the current catalog, hash checks and explicit background download flow.
Missing data should leave ordinary input usable. Establish package provenance
and notices before bundling it; an MSIME dictionary download is not an Inkora
redistribution decision.

Acceptance: long definitions, mixed scripts, Emoji, narrow displays, paging,
selection and candidate geometry all pass offscreen and native checks. No
definition lookup performs network work during painting or key handling. Test
the original candidate and translated action independently.

### Stage 3 — a local sentence-reranking experiment

**Priority: exploratory. Scope: large. Dependency: metadata and selection design.**

The [model overview](https://msime.app/model/) describes 4.5 MB and 25.5 MB
models. The [model repository](https://github.com/metasequoiaime/chinese-ime-lm)
also describes newer keystroke-model artifacts and expanded evaluations.
These are different model generations. Their reported accuracy, latency and
memory figures are upstream results, not Inkora measurements or guarantees.

The standalone
[C FFI](https://github.com/metasequoiaime/chinese-ime-lm/blob/b51c40196a962b1242addc0744b23ff945e75e93/reference/ffi/README.md)
can score existing candidates without replacing the pinyin engine. It requires
per-candidate whole-input coverage and trusted-dictionary-hit flags for its
gated reranking. This API is distinct from MSIME engine's own C API.

There are two concrete blockers:

- The inspected
  [librime 1.18.0 public candidate structure](https://github.com/rime/librime/blob/1.18.0/src/rime_api.h)
  exposes text, comment and a reserved pointer. Inkora's snapshot retains text
  and comment. Neither snapshot supplies the two model flags. Candidate length
  cannot infer input coverage, and the reserved pointer is not a supported
  metadata API. Resolve an approved metadata path or keep this experiment
  blocked; do not smuggle private C++ state into the adapter.
- UI positions are page-relative engine selection positions. Reordering only
  the displayed strings could commit a different candidate. Any experiment
  needs explicit selection identity, generation invalidation and original-order
  fallback before it may reach normal input.

First evaluate fixed public/synthetic candidate pools with no host-text reading.
If a later design needs context, decide its bounded per-client in-memory policy
explicitly; clear it on focus/protected interruptions and never log it. Keep
model load/download outside key handling, retain per-client ownership and reject
stale asynchronous results. Failure must preserve ordinary Rime behavior.

Acceptance: measure gains and harms, trusted dictionary preservation, partial
versus full-input candidates, pinyin ambiguity, top-k ceiling, p50/p95 latency,
cold start and memory. Test candidate click/number/keyboard selection with edits
and client changes. Approve build/dependency and license materials separately.
Desktop success does not establish iOS extension memory or Android acceptance.

### Mobile track — after current device acceptance

**Priority: after baseline. Scope: medium, then large. Android before iOS.**

Begin with keyboard height/spacing, expanded candidates and a nine-key syllable
disambiguation panel. Follow with one-handed and floating/tablet layouts when
device evidence supports them. Keep host policy and field interrupts in core.
Do not make ordinary iOS typing depend on Full Access or copy another product's
surrounding-text or network policy.

Acceptance: normal, secure and ASCII fields; rotation and small screens;
candidate expansion/collapse; layout switching during composition; repeated
focus changes and physical editor callbacks. Validate each mobile host on real
devices; host fixtures and a successful package build are insufficient.

## Reuse and scope decisions

The inspected
[MSIME root manifest](https://github.com/metasequoiaime/msime/blob/e9dd81056bea50dd2482a973138b07ebc3e99e95/Cargo.toml)
declares `GPL-3.0-only`; its
[engine manifest](https://github.com/metasequoiaime/msime/blob/e9dd81056bea50dd2482a973138b07ebc3e99e95/crates/engine/Cargo.toml)
lists `MPL-2.0` with additional component licenses. The model repository has
directory-specific licensing: the inspected inference manifest and FFI header
declare Apache-2.0. Model weights also have their own attribution material.
These are source declarations, not a blanket permission for every file or
dictionary. Review the exact selected artifacts before any future reuse.

This proposal adopts behavior and evaluation ideas. It vendors or links no
upstream implementation, artwork, dictionary, model or UI asset and adds no
dependency. Downloaded reference materials stay in the ignored research cache.
Keep cloud candidates, telemetry, account/social features, clipboard collection,
voice/handwriting and a general plugin marketplace outside the first delivery.
They add separate product and resource requirements without addressing the
current reliability and input-efficiency priorities.

## Original research checkpoint

At the end of the research pass, implementation selection was Pending.
Recommended first decision: Stage 0, then the measured English/mixed-input and
correction work in Stage 1. Offline glosses, a reranking prototype and mobile
ergonomics are independently selectable follow-ups. No model integration,
automatic update, engine replacement or installation is authorized by this
research pass. The later authorization and completed development are recorded in
[the delivery and acceptance guide](msime-delivery.md); installed/device
acceptance remains Pending there.
