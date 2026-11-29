# 02 — Architecture

## What the launcher is

A native Windows executable that hosts a WebView2 window and renders a page that is **compiled into
the binary** (`source/launcher/ui/*` as RCDATA). There is no web server, no separate HTML file on
disk, and no network dependency for the UI itself.

```
Shield_Launcher.exe
├─ Win32 window + WebView2 host         launcher_main.cpp, ui_funcs.cpp
├─ Embedded page (HTML/CSS/JS)          ui/index.html, ui/style.css, ui/app.js  (RCDATA via ui.rc)
├─ Game folder knowledge                launcher_actions.cpp  (paths, project-bo4.json, language, play)
├─ Content updater (manifest + hashes)  content_update.cpp   (--check / --sync)
├─ Mods library                         mods.cpp + zip_archive.cpp  (page dialog, CLI flags)
├─ Dlls / LPC / start helpers           dll_loading.cpp, launcher_actions.cpp
├─ JSON settings                        json_utils.cpp  (project-bo4.json)
└─ utilities static lib                 io, nt, syncDirectory, configuration
```

`Launch Project BO4.exe` (`source/launcher_shortcut/`) is a tiny separate exe that starts the
launcher; the setup utility writes both into the game folder.

Build system: **premake5** (the repo ships `tools/premake5.exe`, 5.0.0-beta8) generating a Visual
Studio solution. `generate.bat` runs it with `vs2026` (CI); locally `tools/premake5 vs2022` is fine.
The workspace is `Shield_launcher` at `build/`, output at `build/bin/x64/<Config>/`.

Dependencies: `deps/premake` (build scripts), `deps/rapidjson`, `deps/zlib` — **committed in-tree, not
submodules** (`git submodule status` is empty and there is no `.gitmodules`). NuGet supplies
`Microsoft.Web.WebView2` 1.0.4191.47, linked with `WebView2LoaderPreference = Static` so the release
is a single exe with no `WebView2Loader.dll` beside it. ATL is not used (dropped — see
[09-issue-triage.md](09-issue-triage.md), #71).

## Page ↔ launcher protocol

The page calls `chrome.webview.postMessage({ action, ... })`; native answers with
`postWebMessageAsJson({ type, ... })`. Opening `ui/index.html` directly in a browser uses
`previewHost` in `app.js`, which fakes every answer — that is how the UI is developed and reviewed
headlessly.

Page → native:

| action | payload | effect |
|---|---|---|
| `ready` | — | native sends `init`, starts a content check, plays the startup sound |
| `play` | `mode`: client / vanilla | `start_play` |
| `openDedicated` / `launchDedicated` | `values` | dedicated dialog; writes the `dedicated` section then plays |
| `setName` | `name` | writes `identity.name` |
| `openSettings` / `saveSettings` / `resetSettings` | `entries[]` | `project-bo4.json` leaves |
| `contentCheck` | `verify` | check (or full rehash), answers `content` |
| `contentDownload` / `contentCancel` | — | download what is missing / set the cancel flag |
| `repair` | — | repairs the game folder, answers `repairDone` |
| `mods` | — | lists mods, answers `mods` |
| `modInstall` | — | file picker, installs a `.zip`, answers `mods` with `action` `installed`/`cancelled`/`failed` |
| `modToggle` | `id` | enable/disable, answers `mods` |
| `modRemove` | `id` | remove, answers `mods` |
| `update` | — | launcher self-swap — **disabled in this fork**, does nothing |
| `volume`, `closeOnPlay` | `value`, `save` | saved in `launcher-config.json` |
| `language` / `languages` | `value` | writes `LOCALE`/`LOCALE_AUDIO`, answers `languages` |
| `drag`, `resize` | `edge` | native move/size |
| `minimize`, `close` | — | window |
| `discord`, `docs`, `github` | — | external links |

Native → page: `init`, `name`, `languages`, `progress`, `window`, `playDone`, `dedicated`,
`settings`, `settingsSaved`, `content`, `contentProgress`, `contentDone`, `repairDone`, `mods`,
`update`, `error`.

`init` carries `name`, `version`, `gameFound`, `volume`, `closeOnPlay`, `language`,
`installedLanguages` (`null` when `.build.info` cannot be read), `contentChecks`.
`mods` carries `count`, `enabled`, `error`, `action` and `items[]` — `id`, `name`, `enabled`, `files`,
`size`, `source`, `installedAt`, `error` — so a broken mod shows on its own row instead of failing
silently.

## CLI contract (the installer depends on this)

| flag | behaviour |
|---|---|
| `--version` | prints `codhq <version>` on stdout, exits. `Get-ShieldLauncherVersion` reads this one line |
| `--check` | content check without a window; result to `project-bo4/launcher/content-sync.log`; exit 0 when ok |
| `--check --verify` | same, rehashing everything |
| `--sync` | check, then download what is missing |
| `--repair` | repair the game folder; result to `repair.log` |
| `--mods-list` | mod list to `mods.log` |
| `--mods-install <zip>`, `--mods-toggle <id>`, `--mods-remove <id>` | same functions the page uses; result to `mods.log` |
| `--online`, `--offline`, `--vanilla` | launch and exit |
| `--name <v>`, `--ip <v>` | write `identity.name` / `demonware.ipv4` |
| `--help` | usage dialog |

## Log formats (parsed by the installer / support)

`content-sync.log` (upstream format, parsed by `ConvertFrom-ShieldSyncLog`):

```
phase <name> total <n>
manifest <path or url>
ok <0|1> ready <0|1> download <n> launcher_update <0|1> error <text>
component <id> <installed|missing|outdated> download <n>
  <state> <path> download <n>
sync ok|failed <error>
```

`launcher_update` is always `0` in this fork (the installer owns launcher updates), while
`download > 0` keeps meaning "content needs syncing" and still counts as an update for the setup
utility.

`mods.log`:

```
mods ok|failed <error>
mod <enabled|disabled> <id> files=<n> size=<n> source=<zip>
```

`repair.log`:

```
step ok|failed <title> - <detail>
repair ok|failed
```

## Files on disk

| file | owner |
|---|---|
| `project-bo4/launcher/content-url.txt` | installer writes the content manifest URL (or `none`) |
| `project-bo4/launcher/launcher-config.json` | volume, `closeLauncherOnPlay` |
| `project-bo4/launcher/{content-sync,repair,mods,launcher}.log` | launcher, for installer and support |
| `project-bo4/launcher/mods.json` | mod metadata (id, name, source zip, install time) |
| `project-bo4/mods/`, `project-bo4/mods-disabled/` | one folder per mod; enabling is a rename |
| `project-bo4/launcher/acts_plugin_removed` | one-time marker |
| `<game>/project-bo4.json` | client settings: `demonware.ipv4`, `identity.name`, `dedicated.*` |
| `<game>/.build.info` | Battle.net build info, read for installed languages |
| `HKCU\Software\Blizzard Entertainment\Battle.net\Launch Options\VIPR` | `LOCALE`, `LOCALE_AUDIO` |

## Boundary with the installer

The launcher never installs itself, never installs the game, and never decides that the user should
update. It reports, repairs and launches. The setup utility decides, downloads, verifies and replaces
`Shield_Launcher.exe` — see [05-installer-integration.md](05-installer-integration.md).
