# Third-party notices

Inkora's original source is MIT licensed. This does not relicense upstream data.

The v3 preparation adds Inkora-authored Lua math/Unicode adapters and separate
schema patches. The calculator wrapper loads the retained, unchanged upstream
calculator; it does not relicense that file. Upstream data/notices remain
hash-pinned. The requested local developer bundle now retains the prepared Ice
data and notices; this does not complete the outstanding redistribution audit.

| Component | Version/revision | License | Use |
|---|---|---|---|
| librime | 1.18.0 | BSD-3-Clause | Linked through the public C ABI |
| rime-pinyin-simp | `0c6861ef7420ee780270ca6d993d18d4101049d0` | Apache-2.0 | Unmodified `pinyin_simp.dict.yaml`, derived from Android Pinyin IME |
| nanoui | 0.14.13 | MIT | Pinned native candidate UI and IMK integration dependency |
| Squirrel color presets | `5304e300cf5c57eb25b0541440aaf3c9921168b6` | GPL-3.0 upstream data, retained on adapted color table | Eight color palettes; original selected values, authors and license included in the developer bundle |
| Rime Ice | `927e1cf1d3eeb9bf4be85e3f684dba4dd485b6f6` | GPL-3.0 root plus per-file/source notices | Explicit local preparation, included in the requested developer bundle |
| White Frost vocabulary | `28f189bfb922fc8d9d6a1ab7d43a6f97d1311fab` | GPL-3.0 root plus retained source/table notices | Optional explicit downloads, with original table, LICENSE and provenance retained beside the selected Inkora configuration |
| Wanxiang character/base vocabulary | `amzxyz/rime-wanxiang` at `22fe0a7ce1cd2aba7bccb465149eb7d295b36c13` | CC-BY-4.0 | Explicit download of `dicts/zi.dict.yaml` and `dicts/jichu.dict.yaml`; original amzxyz/community data, headers, full LICENSE and source hashes are retained. Inkora adds a private composite and tone-normalizing spelling configuration, without modifying source entries or weights. No Wanxiang model or Lua implementation is bundled. |
| librime-lua | `40a921789af817afbd8691a2f2a08b63812f1cc0` | BSD-3-Clause | Installed Homebrew plugin; required by the Ice profile |
| OpenCC | 1.4.2, `025f371dc76b598d77384fbdab90c937471844d8` | Apache-2.0 | System librime transitive dependency; Emoji configuration compatibility reviewed |

The dictionary's upstream AUTHORS and full license are retained in
`third_party/licenses/`. The bootstrap schema is original Inkora configuration;
it avoids the upstream schema's separate stroke, symbols, and default-preset
dependencies. librime's license is also reproduced there. The dictionary is a
real upstream lexicon, not a hard-coded candidate response.

Development uses system-installed librime, with transitive dynamic dependencies
including yaml-cpp, leveldb, Snappy, marisa, OpenCC, spdlog, and fmt. The optional
local portable bootstrap packager copies the eight observed static-rooted
libraries into a separate test artifact. Their exact versions, binary and notice
hashes, source archive pins and retained license/AUTHORS files are recorded in
[the portable materials inventory](third_party/portable/README.md). Eight source
archives were independently downloaded and matched to the installed recipes'
checksums; the packager can retain them as offline sidecars. These binaries and
source archives are not checked into this repository. Complete static/header and
compiler-runtime provenance, build reconstruction, data-license compatibility
and redistribution review remain Pending.
The observed 2026-12-04 binary inventory is recorded in
[release-inventory.json](docs/release-inventory.json), including adjacent Rime
plugin candidates and their additional native dependencies. It is a development
inventory, not a complete license/source audit or redistribution approval.

Squirrel palette adaptations retain their upstream data license, independent of
Inkora's original MIT code. Source colors/credits are in
`resources/themes/squirrel-presets.json`, modifications in its `NOTICE.txt`, and
the GPL text in `third_party/licenses/squirrel-GPL-3.0.txt`. Only selected color
data is adapted; no Squirrel renderer or personal input-method data is imported.
Release redistribution/license review now also includes these embedded GPL data;
this development feature does not establish release-license compatibility.

Rime Ice's schemas contain Lua processors, translators and filters. The explicit
preparation tool retains upstream LICENSE, Credits and per-file headers in its
local cache, and checks all selected bytes against a pinned manifest. This
repository does not vendor Ice data or plugin binaries. Its root GPL-3.0 text and
librime-lua's BSD-3-Clause text are retained for review in `third_party/licenses/`.
The bundle copies the explicitly prepared data, and optional vocabulary downloads
remain in a separate private store. See [dictionary packages](docs/dictionaries.md).
The English source notice and mixed dictionary provenance still need release
redistribution review. See [the Phase 4 inventory](docs/phase4-data.md) for source
evidence and the exact distribution boundary. Original Inkora code remains MIT.

Upstream sources:

- [librime license](https://github.com/rime/librime/blob/1.18.0/LICENSE)
- [Dictionary license](https://github.com/rime/rime-pinyin-simp/blob/0c6861ef7420ee780270ca6d993d18d4101049d0/LICENSE)
- [Dictionary authors](https://github.com/rime/rime-pinyin-simp/blob/0c6861ef7420ee780270ca6d993d18d4101049d0/AUTHORS)
- [nanoui license](https://github.com/justrach/nanoui/blob/v0.14.13/LICENSE)
- [Rime Ice license](https://github.com/iDvel/rime-ice/blob/927e1cf1d3eeb9bf4be85e3f684dba4dd485b6f6/LICENSE)
- [White Frost license](https://github.com/gaboolic/rime-frost/blob/28f189bfb922fc8d9d6a1ab7d43a6f97d1311fab/LICENSE)
- [librime-lua license](https://github.com/hchunhui/librime-lua/blob/40a921789af817afbd8691a2f2a08b63812f1cc0/LICENSE)
- [OpenCC license](https://github.com/BYVoid/OpenCC/blob/025f371dc76b598d77384fbdab90c937471844d8/LICENSE)
