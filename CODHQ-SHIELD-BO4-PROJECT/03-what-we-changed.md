# 03 — What we changed (M0–M6)

Status words: **done** = in the tree and built or exercised. **deferred** = not done, with the reason.

## M0 — Base and merge

- Based on `CBServers/shield-launcher` `v1.1.4-cb.26` (`5387cae`), so all 27 CB commits are present.
- Merged `NotNierPea/shield-launcher main` (one commit newer than CB's base) to be current.
- Added `CODHQ_VERSION` beside `LAUNCHER_VERSION` in `source/launcher/version.hpp`, and made it
  visible: `--version` prints `codhq <CODHQ_VERSION>`, `init.version` carries it, and the first line
  of `content-sync.log` does too.

## Inherited from CB (in by construction — do not "re-add")

| Patch | Files |
|---|---|
| CLI mode arguments (`-online`, `-offline`, `-vanilla`, `-name`, `-ip`) | `launcher_main/cli_args.cpp/.hpp` |
| CB default server `78.157.42.107` + legacy-IP migration | `launcher_funcs/json_utils.cpp` |
| PowerShell extraction removed ("Failed to extract files!") | `launcher_funcs/dll_loading.cpp` |
| Wide paths for non-ASCII install folders | `utilities/io.cpp`, launcher funcs |
| Warnings instead of silent failures (LPC / dll / `support.ff` / json) | `launcher_main/launcher_actions.cpp` |
| LPC copied at the game root | `copy_lpc_folder()` |
| Default `project-bo4.json` on first CLI launch | `json_utils.cpp` |
| Upstream's self-updater disabled; the launcher asks first (`1.1.4-codhq.4`) | `content_update.cpp` (`check_launcher_update`, `install_launcher_update`) |
| CI build + `tools/package.ps1` | `.github/workflows/build.yml`, `tools/package.ps1` |
| Ships the matching BO4 exe | `tools/package.ps1` |
| Launch error dialog | `cli_args.cpp`, `launcher_actions.cpp` |

## M1 — CodHQ branding

`ui/index.html`, `ui/style.css`, `ui/app.js`, `images/launcher.png` and `images/launcher.jpg` (both
embedded as `UI_ART` / `UI_ART_CLASSIC`, the dock's Background picker switches between them and keeps
the choice in `launcher-config.json`), window title (`launcher_main.cpp`), `ui.rc`, `resources.rc`,
`cli_args.cpp`.

`Segoe UI Black` wordmark, warm black `#090807`, off-white `#f7f4f1`, **one** orange accent
`#f97316`, "CodHQ" white with the game name in orange, `btn-codhq` orange-outline buttons, chips for
GitHub/Docs/Discord. No "boiii" strings remain. Design source: the CodHQ BOIII page
(`dist/codhq-boiii`) so both products look like one family.

## M2 — Installer handoff / CLI surface

`launcher_main/cli_args.cpp`, `launcher_main.cpp` (`run_headless`).

- `--check`, `--check --verify`, `--sync`, `--repair` run without a window and write their logs.
- `--version` prints exactly one machine-readable line.
- `--mods-list|install|toggle|remove` added with M5.
- **Deferred:** a single `--play online|offline|vanilla|dedicated` flag. The installer already plays
  through the existing `--online/--offline/--vanilla`, and switching to `--play` needs a catalogue
  change made *together* with a release asset, so it belongs to a later release, not this one.

## M3 — Sync/verify panel and content contract

`content_update.cpp/.hpp`, `launcher_main.cpp`, `app.js` (files dialog).

The inherited panel was kept; the *contract* was verified byte-for-byte: `content-sync.log` keeps
upstream's `phase`/`manifest`/`ok`/`component`/`sync` lines, `launcher_update` is always `0`, and
`download > 0` still surfaces an update. `content-url.txt` continues to be the only switch for the
manifest address (`none` disables the check).

## M4 — Repair and language

`launcher_actions.cpp` (`repair_game_files()`, `game_language`, `installed_game_languages`),
`launcher_main.cpp` (`run_repair()`, `repair` action), `app.js` (Repair button), `--repair`.

Repair steps, each with a reason in the log: remove `d3d11.dll` / `powerprof.dll` (#59 leftovers),
re-copy `XInput9_1_0.dll`, restore every LPC file from `project-bo4/launcher/LPC`, remove stale
`BlackOps4.start`, drop `zone/support.ff` when it is a stub, re-create `project-bo4.json`. Exit code 0
only when every step passed.

Language: the picker writes `LOCALE`/`LOCALE_AUDIO`, reads `.build.info` for what Battle.net has
actually downloaded (marking the rest), and repair restores LPC mirrors, which fixes the "broken
Russian / LPC wiped" class (#51).

## M5 — Mods library and ZIP reader (new files)

`source/launcher/launcher_funcs/zip_archive.cpp/.hpp` — in-process ZIP reader: central directory,
stored (0) and deflate (8), CRC per entry, no external process, no PowerShell, no zip64. Treats an
archive as hostile: entry count, per-entry size, total size, compression ratio and name length limits;
`..`, absolute paths and drive letters refused *before* anything is written.

`source/launcher/launcher_funcs/mods.cpp/.hpp` — staging folder → one folder per mod under
`project-bo4/mods` (disabled under `project-bo4/mods-disabled`), a single wrapper folder inside the
zip normalised to the mod's own folder, `mods.json` metadata, install/toggle/remove, per-mod errors.
Toggling is a directory rename, so nothing is unpacked twice and state survives restarts.

UI: a library dialog in `app.js` (rows with name/files/size/source/date, Enable/Disable, Remove,
install a new `.zip`, summary line, toast). CLI: `--mods-list|install|toggle|remove`, `mods.log`.
Full detail: [06-mods-and-zip-library.md](06-mods-and-zip-library.md).

## M6 — Installer-owned updates (the important one)

Launcher side (`content_update.cpp`): the self-swap stays off, so `update` from the page does nothing
and the two updaters can never race. `launcher_update` is always `0`.

Installer side (`install.ps1`): `Get-ShieldLauncherRelease`, `Compare-ClientVersion`,
`Get-ShieldLauncherVersion`, `Get-ShieldLauncherUpdateState`, `Install-ShieldLauncherBinary`, plus the
catalogue entry's `-LauncherManifest` / `-LauncherMinimum`. Detail:
[05-installer-integration.md](05-installer-integration.md).

Fork side (`.github/workflows/release.yml`, `tools/make-launcher-manifest.ps1`): a `v*-codhq.*` tag
must equal `CODHQ_VERSION`, the build is Release x64, and the release carries `Shield_Launcher.exe`
plus `launcher-manifest.json`. Detail: [07-release-pipeline.md](07-release-pipeline.md).

Upstream side (`.github/workflows/sync-upstream.yml`): weekly/manual merge of `NotNierPea`, packaged
and built before a PR is opened; the page keeps ours.

## Diagnostics / polish (patch 7) — partly done

Done: version reported machine-readably in three places (`--version`, `init.version`,
`content-sync.log`), DPI awareness and aria/keyboard behaviour (inherited), repair/mod logs.
Not done: in-app log viewer with copy, and a single-instance guard. Both are additive and do not
affect the installer contract.

## Small changes worth remembering

- `std_include.hpp` no longer pulls `<atlbase.h>`; nothing used ATL and the include forced the ATL
  component on anyone building from source.
- `resource.rc` / `resources.rc` carry the CodHQ icon, product strings and version info.
- The release tree (`project-bo4/Latest-Release-Files/`) holds the built exes and the CodHQ art, and
  is updated by premake's post-build copy — those binaries are deliberately tracked, because
  `tools/package.ps1` packages from that tree.
