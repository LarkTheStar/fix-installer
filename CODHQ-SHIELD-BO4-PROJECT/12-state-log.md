# 12 — State log

Chronological record of what was done, in the order it was done, with the evidence.

## Before this session's record

- Part A (BO4 panel in the real app) and M0–M6 launcher work were completed and verified; a
  fresh-eyes review pass simplified `zip_archive.cpp`, `mods.cpp`, the mods dialog and the installer's
  launcher-update functions with identical behaviour (same harness results afterwards).

## 2026-11-29

**Release workflow added** (before the audit below)

- `.github/workflows/release.yml` — tag `v*-codhq.*` → gate → Release x64 → manifest →
  `gh release create … --verify-tag --latest`.
- `tools/make-launcher-manifest.ps1` — gate + manifest generation, runnable by hand.
- `docs/shield-fork/launcher-release.md` rewritten; `patch-list.md` item 8 updated;
  `launcher-manifest.json` gitignored.
- Verified: `Test-ReleaseWorkflow.ps1` 21/21, `Test-ManifestConsumed.ps1` 6/6 (manifest served over
  HTTP and read by the real `Get-ShieldLauncherRelease`), YAML parses.

**CI-constraint audit of the release workflow**

Findings and actions (detail in [07](07-release-pipeline.md)):

| Check | Result |
|---|---|
| `windows-2025-vs2026` label | real; Windows Server 2025 + VS2026, gh 2.105, NuGet 8 |
| premake `vs2026` → `.slnx` | confirmed locally (`build/Shield_launcher.slnx`) and in CI |
| `deps/` | committed in-tree, no submodules → `submodules: true` is a no-op |
| `gh release create` flags | `--verify-tag`, `--latest`, `--repo`, `--title`, `--notes` all present in 2.105 |
| Asset names | no spaces → names preserved exactly, matching the manifest URL |
| Unset `CODHQ_LAUNCHER_MINIMUM` | **bug found**: would pass `-Minimum ""`; fixed by passing the variable through the environment and falling back to `1.1.4` in the script |
| Repo context for `gh` | added `--repo "${{ github.repository }}"` for determinism |

Re-verified after the fix: `Minimum` precedence (param → variable → `1.1.4`), empty variable →
`1.1.4`, wrong tag → exit 1 with
`The tag v1.1.4-codhq.2 does not match CODHQ_VERSION 1.1.4-codhq.1 (expected v1.1.4-codhq.1).`
Harnesses 21/21 and 6/6; YAML parses with 10 named steps and no tabs.

**Repository created and configured**

`gh repo create LarkTheStar/codhq-shield-launcher --public` (empty, no README, so the existing history
could be pushed whole). Then:

| Setting | Value |
|---|---|
| Visibility | public (releases must be downloadable without a token) |
| Default branch | `main` |
| Actions → General → Workflow permissions | **Read and write** (`default_workflow_permissions=write`, PR approval allowed) |
| Repository variable | `CODHQ_LAUNCHER_MINIMUM = 1.1.4` |
| Label | `upstream-sync` (the sync workflow applies it) |
| Auto-merge | enabled (plan: merge the sync PR when green) |
| Local remotes | `origin` → our repo, `cb` → CBServers (kept as promisor), `upstream` → NotNierPea |
| Local git identity | repository-local `LarkTheStar <LarkTheStar@users.noreply.github.com>` (the first commit attempt failed with "Author identity unknown") |

**Commits and pushes**

| Commit | Contents | Notes |
|---|---|---|
| `c47eb87` | CodHQ work: 23 files, +1494/−55 | pushed to `origin/main` |
| `9ef92e9` | `docs/shield-fork/` (4 files, +349) | needed `git sparse-checkout disable`: `docs/` was outside the sparse cone, so `git add docs` silently did nothing |

**CI on the fork**

- Run `46291213348` — the empty repo's first push triggered a Build of the unmodified base
  (`5387cae`); it was superseded/cancelled by the next push.
- Run `46291275671` — Build, `main` @ `c47eb87`, **success**. Steps: generate (`Generated
  build/Shield_launcher.slnx...`), restore, build, package (`copied Shield_Launcher.exe`, `Package
  complete: D:\a\codhq-shield-launcher\...`, `Launcher zip: ...`). CB's publish steps **skipped** by
  their owner gate.
- Run `46291484148` — Build, `main` @ `9ef92e9` (docs), **success**, 1m22s.

**First release published**

`git tag v1.1.4-codhq.1 && git push origin v1.1.4-codhq.1` (authorised by the user), then:

- Release run `46292305676` — **all 10 steps green**, including *Check the tag matches the launcher's
  version* and *Attach the launcher and its manifest*.
- Release `v1.1.4-codhq.1`, latest **at the time** (`v1.1.4-codhq.2` superseded it later the same
  day), target `main`, not draft/prerelease:
  - `Shield_Launcher.exe` — 747,520 bytes, `sha256:7c84c445ff3c4f592e50e6afe6379384dd227a95247c1a739ef69e859b28be36`
  - `launcher-manifest.json` — 259 bytes, `sha256:c8936fb3f097df922f24861eb3aded5e32f14bf9a6b91a7e9f6c6940435f4e79`
- `https://github.com/LarkTheStar/codhq-shield-launcher/releases/latest/download/launcher-manifest.json`
  returns HTTP 200 unauthenticated with the four fields and the same `sha256`; `releases/latest`
  redirects to the tag's page.
- `dist/Test-LiveRelease.ps1` — **14/14** through the real `install.ps1` functions
  (`Get-ShieldLauncherRelease`, `Compare-ClientVersion`, `Get-ShieldLauncherVersion`,
  `Get-ShieldLauncherUpdateState`): manifest read, URL and hash correct, downloaded bytes match the
  published hash, the exe reports `1.1.4-codhq.1`, and an up-to-date install is **not** offered an
  update (`available=False required=False error=''`).
- `dist/Test-LiveInstall.ps1` — `Install-ShieldLauncherBinary` against the live release: old exe backed
  up to `.previous`, published asset written in its place, hash matches the manifest, version read
  back from the new file.
- The CI-built exe (747,520 bytes) differs from the local VS2022 build (739,328 bytes), as expected;
  the manifest hash is the CI asset's, which is why it is generated in the workflow and never by hand.

**Patch-list follow-up and the live upgrade test**

- `357c6ae` — *"Mark the launcher release step done in the patch list"*: item 8 loses its "pending our
  first published release asset" note (and says the manifest now resolves), and the verification
  section records the published-release checks.
- Built an older launcher from the same tree (`CODHQ_VERSION 1.1.4-codhq.0`, tree restored afterwards),
  planted it in a temp game folder, and drove the real auto-update gate
  (`if ([bool](Get-AppSettings).AutoUpdateClients) { Invoke-ClientAutoUpdate … }`, install.ps1 ~9294)
  against the published release — `dist/Test-LiveUpgrade.ps1`, **12/12**:
  - the planted `1.1.4-codhq.0` is offered `1.1.4-codhq.1` (`available=True required=False`) and the
    update counter says `1`
  - **Auto-update off** (the shipped default, read from the real settings): the exe is byte-identical
    afterwards and still reports `1.1.4-codhq.0`
  - **Auto-update on**: the published asset (`7c84c445…`) is installed, the planted build is kept as
    `.previous`, and the exe reports `1.1.4-codhq.1`
  - afterwards nothing is offered; the content sync that follows fails harmlessly in the fake folder
    (`BlackOps4.exe not found! …`), which is the expected message without a game install
  - only game-folder discovery and the settings boolean were stubbed (no BO4 install on this machine);
    the manifest read, comparison, download, hash check, swap and version read-back are the real code
    against the real release

**Launcher update checks moved into the test suite**

- Added `Describe 'Shield launcher update'` to `tests/install.Tests.ps1` — 13 tests, all offline: the
  release is a manifest plus an exe served on 127.0.0.1 (`Start-TestFileServer`, the suite's existing
  helper) and the launcher binary is a text file whose content stands for its version. Nothing touches
  the network, a real executable or WebView2, and `install.ps1` was not modified at all.
- Covered: `Compare-ClientVersion` ordering; the shipped catalogue URL and `-LauncherMinimum '1.1.4'`;
  a non-http address, a version-less manifest and a url without a usable hash are refused; `none`
  disables the check; offer/no-downgrade/minimum; a missing exe and an unreachable manifest report an
  error instead of throwing; install with `.previous` and version read-back; wrong SHA-256 refused and
  the old file left alone; a running launcher refused; rollback when the new file reports the old
  version; `Update-GameClient` installs the binary before syncing content; the update counter counts a
  pending binary even when the content check fails or throws; the auto-update gate installs only when
  `AutoUpdateClients` is on; and that setting ships off.
- One expectation had to be corrected to match real behaviour: when the published build equals the
  installed one but `minimum` is higher, `Required` is true and `Available` is false — the utility
  needs a newer launcher than is published. Both cases are now asserted.
- Full suite: **271/271** (was 258), exit 0; the new Describe alone is 13/13. `.github/workflows/tests.yml`
  runs `tests/Invoke-Tests.ps1`, so the checks now run with every build.
- PowerShell 7.7.0 (official portable build extracted to `%TEMP%\pwsh7`, no install, nothing added to
  PATH, Pester 5.7.1 as CI pins it): targeted 13/13 and the full suite **271/271**, exit 0. 5.1 and 7
  agree, so nothing needed changing for the second CI shell.

**This record**

Created `CODHQ-SHIELD-BO4-PROJECT/` beside the repository with the base, architecture, change list,
build/verify guide, installer integration, mods detail, release pipeline, playbooks, triage, decisions,
gaps and this log.

## Launcher v1.1.4-codhq.2 published; installer `main` fast-forwarded

The released exe now matches the build that reports its tag. Commit `f5bf49e` bumped
`CODHQ_VERSION` to `1.1.4-codhq.2` (the Release build's tracked copies went with it), and tag
`v1.1.4-codhq.2` was pushed: release run `46309476446` — all ten steps green, including *Check the
tag matches the launcher's version* (`Tag v1.1.4-codhq.2 matches CODHQ_VERSION 1.1.4-codhq.2.`) —
published the release marked latest (not draft/prerelease, target `main`, 2026-11-29 20:59:48Z):

- `Shield_Launcher.exe` — 747,520 bytes,
  `sha256:2f229684f1ffdbafb419cccd7c4b2efcb65c20618f2b08e8321446d6666592c2`
- `launcher-manifest.json` — 259 bytes

`https://github.com/LarkTheStar/codhq-shield-launcher/releases/latest/download/launcher-manifest.json`
returns `version 1.1.4-codhq.2`, the tag's asset URL, that same `sha256`, and `minimum 1.1.4`; the
downloaded asset's hash equals the manifest's and the exe prints `codhq v1.1.4-codhq.2`.
`dist/Check-LiveRelease.ps1` — **14/14** through the real installer functions: a real
`v1.1.4-codhq.1` exe is offered the update, `Install-ShieldLauncherBinary` downloads it, keeps
`.previous`, installs the published bytes, reads back `v1.1.4-codhq.2`, and nothing is offered
afterwards.

The same day the installer commit `038e28d` was pushed and `main` fast-forwarded `73cfd6d →
038e28d` (clean fast-forward, no merge commit). CI run `46309486472` on `main`: **285/285** under
Windows PowerShell 5.1 and PowerShell 7, with both launcher-gate tests in the log. The launcher
harnesses pass against the new build too: `dist/Check-LauncherSyncLog.ps1` **6/6**
(`launcher v1.1.4-codhq.2`) and `dist/Check-LauncherVersionGate.ps1` **10/10** (accepts
`v1.1.4-codhq.2` at minimum `1.1.4-codhq.2`, refuses `1.1.4-codhq.3`).

## Current pointers

| Thing | Value |
|---|---|
| Repository | `https://github.com/LarkTheStar/codhq-shield-launcher` |
| Fork `main` | `d3d91be` |
| Base | `5387cae` (`v1.1.4-cb.26`) |
| `CODHQ_VERSION` | `1.1.4-codhq.6` |
| Latest release | `v1.1.4-codhq.6`, marked latest, exe `sha256:eaaab825…` |
| Earlier releases | `.5` (`sha256:cca3f217…`), `.4` (`sha256:9138f799…`), `.3` (`sha256:7bc5c028…`), `.2` (`sha256:2f229684…`) and `.1` (`sha256:7c84c445…`), still published at their own tags |
| Tags | `v1.1.4-codhq.1` … `v1.1.4-codhq.6` |
| Installer `main` | code `038e28d` (fast-forwarded from `73cfd6d`), then this record's docs commits |
| Installer `dev` | the launcher record (Arya in the bot list at `0443a78`, then the `.5` release record) |
| Last green CI | release run `46510100254` (tag `v1.1.4-codhq.6`) and Build `46510057014` (`d3d91be`); installer Tests run `46508584915` on `dev`, both shells, and Build exe run `46502716764` |

## Verification numbers, all from this work

| Check | Result |
|---|---|
| Installer suite | 285/285, Windows PowerShell 5.1 and 7 (CI run `46309486472` on `main`) |
| BO4 panel harness (real GUI) | 59/59 |
| Launcher `--check` version line | 6/6 (`launcher v1.1.4-codhq.2`) |
| Installer version gate | 10/10 (`v1.1.4-codhq.2`) |
| Live release through the real installer | 14/14 (`dist/Check-LiveRelease.ps1`) |
| Mods / ZIP matrix | 18/18 |
| Release workflow harness | 21/21 |
| Manifest consumed by real installer code | 6/6 |
| Local Release x64 build + smoke | clean, `codhq v1.1.4-codhq.2` |
| GitHub Build on the fork | success (`b2474c5`, `f5bf49e`) |

## Next actions, in order

1. ~~Push `v1.1.4-codhq.1`.~~ Done, run `46292305676`.
2. ~~Confirm the two assets, the manifest fields and the exe's `--version`.~~ Done, 14/14 live.
3. ~~Publish `v1.1.4-codhq.2` so the released exe matches the build that reports its tag.~~ Done, run
   `46309476446`; `releases/latest` now serves `1.1.4-codhq.2`.
4. Test one real install on a machine with the setup utility: Auto-update off, then on.
   (A PC on CB's launcher is now offered ours: our build outranks `1.1.4-cb.26` since the ordering
   fix, and a CB exe that reports no version is offered it too. The next tag continues our counter:
   `v1.1.4-codhq.3` — see 07.)
5. Optional, later: log viewer, single-instance guard, `--play <mode>` handoff with a catalogue change,
   Linux once upstream lands it.

## Guide step 5 (replace BlackOps4.exe) — closed

The guide tells players to replace `BlackOps4.exe` with the file from pixeldrain, "alternatively also
included in latest Project-BO4 versions". It was in the package but nothing used it: Shield's launcher
downloads `project-bo4/launcher/exe.zip` (104 MB, component `game`) and never unpacks it — no
reference in the source, and the one `exe.zip` string inside the binary is the page's sample data —
while the setup utility only checked the file and pointed at Battle.net Scan and Repair (the game's
own, incompatible build).

`Install-ShieldGameExe` (install.ps1) now runs after the content sync, on install and on update: it
takes `BlackOps4.exe` out of that package and copies it into the game folder atomically, skips it
when the file already has those bytes, and refuses a running game, a package without the exe, or an
entry under 1 MB. `-Protect` already backed the player's own exe up, so Remove still restores it.
Six offline tests in `Describe 'Shield game exe'`.

A second gap found while checking that: **Install Project BO4** unpacked the upstream package, whose
`Shield_Launcher.exe` is NotNierPea's, and only *Update* ever installed ours — so a fresh install ran
the fork-less launcher. Install now checks our release and puts our binary in before the content
sync, warning (not throwing) when the manifest cannot be read or the install fails.

## Repository housekeeping

- `main` was rewritten (`05b2e6c`) so no commit carries the Codebuff co-author; trees are unchanged,
  so `v1.1.4-codhq.1` and its two assets are untouched (the tag still points at the pre-rewrite
  commit, which leaves its release workflow from firing again).
- README: the download link and the screenshot point at this repository, the Discord invite is gone,
  Shield Documentation stays.

## Launcher updates now reach a PC still on CB's launcher

The suite had encoded the bug: `Compare-ClientVersion '1.1.4-cb.26' '1.1.4-codhq.1'` was asserted
to be `1`, so a CB user compared the published `.1` as older, was never offered our build, and a CB
build reporting `1.1.4.26` read the same way. `Compare-ClientVersion` now orders by the upstream base
first, then by whose build it is — a CodHQ build outranks every other build of the same base — and
then by the counter; `Split-ClientVersion` does the parsing, so a fourth number is an unlabelled
build's counter. New tests drive the real `Get-ShieldLauncherUpdateState` and
`Install-ShieldLauncherBinary`: `1.1.4-cb.26`, `1.1.4` and `1.1.4.26` are each offered
`1.1.4-codhq.1` and the exe is replaced, `1.1.4-codhq.1`, `1.1.4-codhq.27` and `1.1.5` are left
alone, and a manifest whose `minimum` is `1.1.4-codhq.1` marks CB's build `Required`. The scheme is
unchanged (`v<upstream>-codhq.<n>`). (This entry first recorded the next 1.1.4 tag as
`v1.1.4-codhq.27`; that was superseded the same day when `v1.1.4-codhq.2` was published, and 07 now
records the counter as ours.) `v1.1.4-codhq.1` was not moved and no release was cut at that point.

Suite: **281/281** under Windows PowerShell 5.1 and PowerShell 7, exit 0 in both.

## A launcher that reports no version (a real CB install) is offered ours

`Get-ShieldLauncherUpdateState` read an empty version as "Shield_Launcher.exe is not installed.",
so a CB install — whose exe has no `--version` and no usable version resource — was offered nothing.
The exe's presence now decides whether a launcher is installed; with no version it is an older
build to replace: `Available` true, `Required` false (nothing can be proved), and a `Known` field
records which case it is. Install's failure message no longer prints an empty version either.
`Get-GameClientUpdateCount` is covered directly, since that is what the badge and Auto-update act
on: `''`, `1.1.4-cb.26`, `1.1.4.26`, `1.1.4` and `1.1.4-codhq.0` each count 1; `1.1.4-codhq.1`,
`1.1.4-codhq.27` and `1.1.5` count 0.

Suite: **283/283** under Windows PowerShell 5.1 and PowerShell 7, exit 0 in both.

## BO4 panel verified in the real GUI

`dist/Check-Bo4Panel.ps1` drives the panel with UI Automation and PrintWindow only (no synthetic
input), backs `settings.json` up byte for byte (also to `dist/settings-backup.json`, so a killed run
can be undone) and restores it at the end. 59 checks pass against
what the window shows: six rows whose badges match the product's own `Get-Bo4SetupSteps`, step 1's
"the utility is the tool" wording and its no-download/no-`.bat` promise, Battle.net detection and
the `Install Battle.net` affordance, step 4's folder line plus the 12-locale picker with
`English (US) (enUS)` selected, step 5's install row, step 6's client row, the
`Battle.net not working?` reset, and a footer that sits inside the window. Picking German wrote
`Locales.bo4 = deDE` and re-rendered the row as `Language: deDE (German)`; the required captures are
`dist/bo4-panel-default.png` and `dist/bo4-panel-after.png`.

One wording gap was found and fixed: with Battle.net running but not signed in, step 3 did not
repeat the guide's "keeping Battle.net open until it is done is the only requirement" (the other
two session states did). All three now say it. A third capture, `dist/bo4-card-game.png`, shows the
card's `Check game exe` and `Install Project BO4 (Shield)` for a game folder holding
`BlackOps4.exe`.

Battle.net is not installed on this machine, so the panel's signed-in rows cannot be photographed
here; the same function the panel renders was called with the session state injected to assert
those strings and buttons.

## Part B — launcher build, version and upstream sync

The base is `CBServers/shield-launcher` at `v1.1.4-cb.26` (all 27 CB commits) plus our five commits;
`NotNierPea/shield-launcher` main (`a98f7f9`, a `tools/master_server_ip` change) merges on top through
the new sync script. `source/launcher/version.hpp` carries `CODHQ_VERSION "1.1.4-codhq.1"`, tags are
`v1.1.4-codhq.1`, and the exe reports `codhq v1.1.4-codhq.1` from `--version` (and as the first line of
`content-sync.log` from `--check`), under the product name `CodHQ Shield Launcher`, still named
`Shield_Launcher.exe`.

A real Release x64 build was produced with MSVC 14.44 through `tools/build-launcher.ps1` — which now
picks the premake action from the installed toolset, because `vs2026` writes v145 projects that Build
Tools 2022 cannot build — and run: `tools/smoke-launcher.ps1` prints `product: CodHQ Shield Launcher`,
`version: codhq v1.1.4-codhq.1` and passes.

`tools/sync-upstream.ps1` and `.github/workflows/sync-upstream.yml` merge NotNierPea weekly or on
demand, keep this fork's page on any upstream page change (conflicted or cleanly merged), refuse a
native conflict without leaving a branch or merge behind, then build Release x64 and smoke test before
the workflow opens an auto-merging `upstream-sync` PR. Executed for real in a throwaway clone: real
upstream `a98f7f9` merged, page kept, build green, smoke green; a second run reports nothing to sync;
an upstream page edit was reverted to ours; an upstream `launcher_main.cpp` edit was refused with the
file named.

The version is now observed, not inferred. From a throwaway game folder (`project-bo4/launcher/` with
the built exe, a stand-in `BlackOps4.exe`, a local content manifest and `LOCALAPPDATA` inside the same
folder), the real Release x64 exe writes `content-sync.log` starting `launcher v1.1.4-codhq.1`, then
`phase checking`, the manifest it used, and `ok 1 ready 0 download 2358705162 launcher_update 0` — no
network, no game install, nothing outside the folder (6/6, `dist/Check-LauncherSyncLog.ps1`).

`dist/Check-LauncherVersionGate.ps1` fed that output through the installer's own code:
`Get-ShieldLauncherVersion` (which runs the exe's `--version`) returns `v1.1.4-codhq.1`, and
`Get-ShieldLauncherUpdateState` against a served manifest reports `Required` false for minimum
`1.1.4-codhq.1`, true for `1.1.4-codhq.2`, false for `1.1.4`; `Compare-ClientVersion` places the
observed string equal to `1.1.4-codhq.1`, below `1.1.4-codhq.2`, and above both `1.1.4` and
`1.1.4-cb.26` (10/10).

The same gate now runs in the repo's own suite with every build, offline: the parse was lifted out of
`Get-ShieldLauncherVersion` into `ConvertFrom-ShieldLauncherVersionLine` (behaviour unchanged), and
`Describe 'Shield launcher update'` gained `parses the version token out of the line the released exe
prints` and `gates the version the exe reports against the manifest minimum` — both pass by name
(`285/285` under PowerShell 5.1 and 7).

The tracked release tree is the fork's intended build output: a Release build copies both exes into
`project-bo4/Latest-Release-Files/`, the committed `Shield_Launcher.exe` there is byte-identical to
`build/bin/x64/Release/Shield_Launcher.exe`, and `tools/smoke-launcher.ps1` now fails when that copy
drifts from the fresh build.

## Launcher `1.1.4-codhq.3` and the installer's BO4 pass (published 2026-11-30)

The fork's tree carries `CODHQ_VERSION 1.1.4-codhq.3` with the launcher changes from the same
session that produced the installer work below. Tag `v1.1.4-codhq.3` was pushed on 2026-11-30
(commit `6ddd2b7`) and release run `46493647583` published it, so **`releases/latest` now serves
`v1.1.4-codhq.3`**: manifest `version 1.1.4-codhq.3`, `minimum 1.1.4`, exe
`sha256:7bc5c02835c2ad650daf704e3dc3450dc3eab72cec4e724d13ed3f8bfb3fd6e4` (1,457,152 bytes).
The downloaded asset's hash equals the manifest's and it prints `codhq v1.1.4-codhq.3`, so a PC
on `.2` is offered the update by the normal install/update path.

Launcher: our background art is an `UI_ART` RCDATA resource, so `Shield_Launcher.exe` run
outside a game folder shows it too (the game's `images/launcher.png` is still used when the
resource is missing); the dock's grid is `minmax(0,max-content) minmax(0,1fr) max-content` with
a compact layout under 1120px, so nothing overlaps at the 1000x620 minimum window; the three
chips never wrap (`white-space: nowrap`, tighter padding) and the Discord link reads "Project
BO4 Discord".

Installer: Shield's 2.2 GB client download keeps one activity-log line that is rewritten every
second (`Shield: downloading 1.34 GB of 2.20 GB (61%) - 9.6 MB/s - 2 minute(s) left`, then
`Shield: installing 61 file(s) ...`), fills the window's progress bar, and on a resume starts
from the parts in `project-bo4/temp/launcher_dl`; the install and every update write
`project-bo4/bots.txt` (Lark_Star, Muhi, Rafie, Sharko, Slomo, xib, melly, Arya) unless the player has
a list of their own, and set `lua.botsrandom = 1` only when `project-bo4.json` has no such key;
Black Ops 4 has one **Play** button again (one mode, the client server `78.157.42.107`), and a
single-mode game's card button is plain `Play`.

Checks on this PC: full suite 359/359 (Windows PowerShell 5.1), BO4 file 113/113, launcher
Release build + `tools/smoke-launcher.ps1` (`codhq v1.1.4-codhq.3`, product `CodHQ Shield
Launcher`, tracked release copies match), `dist/Check-Eol.ps1` clean, `dist/CodHQ-Setup.exe`
rebuilt (`sha256:fd9a18dd…`). PowerShell 7 is not installed on this PC, so the 7 run is left to
CI. The page was looked at in a browser at 1000x620: chips on one line, and the dock's boxes
measured `controls 140-449`, `play 459-963` inside `dock 6-974` - no overlap.

## The launcher's own update prompt (`1.1.4-codhq.4`, in the tree, not published)

Asked after the first real `.3` install: does the launcher itself say a new update is available?
It did not. `content_update.cpp` forced `launcher_update = false` (the content manifest is never
allowed to swap the exe), `auto_update.cpp` is still `AUTO_UPDATER_DISABLED`, and with content
checks off nothing was read at all, so a launcher that was out of date only ever said so through
the setup utility.

Now it asks itself (patch 8 in the fork's `patch-list.md`):

- `content::check_launcher_update()` reads `launcher-manifest.json` — the same document
  `install.ps1` reads — once the page is ready, beside the content check and with content checks
  off, and offers it when `compare_versions(version, CODHQ_VERSION) > 0`. A missing manifest, an
  unreachable server or a manifest without `url`/`sha256` is one debug line, never a prompt.
- The page's existing **Update available — Update now / Later** dialog opens with
  `Launcher <version> is out, you have <version>.` `Update now` downloads to
  `Shield_Launcher.exe.new`, refuses a SHA-256 mismatch, renames the running exe to `.old`, moves
  the new one in and restarts (`--updated`); `Later` asks again next launch.
- `launcher/launcher-url.txt` overrides the manifest address (URL, a local folder holding
  `launcher-manifest.json`, or `none`), like `content-url.txt` for the game files.
- `Shield_Launcher.exe --launcher-update` runs the same check and swap with no window, writing
  `launcher/launcher-update.log`; `--check`/`--sync` print a `launcher_release ...` line but never
  swap, so the setup utility's own path still decides for an install.

Checks on this PC, `codhq v1.1.4-codhq.4`:

- `tools/build-launcher.ps1` Release x64 built, `tools/smoke-launcher.ps1` passed (product
  `CodHQ Shield Launcher`, `codhq v1.1.4-codhq.4`, tracked release copies match).
- `dist/Test-LauncherUpdate.ps1` (4/4) against a copy of the built exe, a loopback release server
  (`dist/updater-server.js`) and a local manifest: same version `available 0` + `swap ok up to
  date`; `1.1.4-codhq.99` `available 1`, downloaded, hash-checked, swapped, `.old` kept and the
  swapped exe still prints its version; a wrong SHA-256 refused with the exe untouched; `none`
  refusing with `Launcher updates are off` and exit 1.
- Against the live `releases/latest` manifest the `.4` build logs
  `launcher 1.1.4-codhq.3, our build 1.1.4-codhq.4, update not needed` — no prompt for an older
  release.

Also in `.4`, asked from the same screenshots: resizing the window hid the title bar's "Shield
Launcher" subtitle, because `@media (max-width: 1120px)` in `style.css` set
`.brand-sub { display: none }`. That rule is gone; `.brand` is `flex: none` and both parts are
`white-space: nowrap`, so the name and its subtitle stay at the top left at every size and the
bar's links make room instead. Checked in the page at 1000, 1120 and 1400 px wide, and the bot
list gained `Arya` (`bots.txt` now Lark_Star, Muhi, Rafie, Sharko, Slomo, xib, melly, Arya).
Because a `.3` install already has the seven-name list, `Set-ShieldBotNames` recognises its own
earlier lists (`Compare-ShieldBotNames` -> `current` / `ours` / `player`) and refreshes those,
while a hand-edited file is still left alone; the BO4 file went 113 -> 114 tests with that case.

Not verified: the dialog on screen inside the real window (the window was not launched on the
desktop); the prompt's text and buttons are the dialog that already shipped in `.3`.

Published 2026-11-30 as `v1.1.4-codhq.4` (release run `46500368467`, green): asset
`Shield_Launcher.exe` 1,477,632 bytes `sha256:9138f7999646cd381781a082f772754c11fcfafcd384e08336c6e270e0f01384`,
manifest 259 bytes, and the downloaded asset's hash equals the manifest's and prints
`codhq v1.1.4-codhq.4`. `releases/latest` resolves to `v1.1.4-codhq.4`, so a PC on `.3` is offered
it by the setup utility once, and every release after this prompts in-app.

## Background picker, published as `1.1.4-codhq.5` and `1.1.4-codhq.6`

The two pictures the launcher has used are now a choice. `images/launcher.png` (the operator, our
own art since `.3`) and `images/launcher.jpg` (the classic three blue panels the launcher showed
before that) are both `RCDATA` resources (`UI_ART`, `UI_ART_CLASSIC`), served at `/launcher.png`
and `/launcher-classic.jpg` with the game's `images/` folder as the fallback, so the launcher still
has both pictures when it is run outside a game folder. A new dock button opens **Background**: two
tiles that repaint the backdrop as you click (`body[data-art="classic"]` switches the picture and
keeps its height, centered, because the square art has its own dark edges), and the choice is
written to `launcher-config.json` as `launcher.background` (`operator` / `classic`; anything else
falls back to `operator`) through the same helper the volume uses, `save_launcher_entry`, now
shared by the bool/int and string writers.

Checked in the page at 1000x620 (Chromium on the `ui/` files, not the real window): both tiles
render from the embedded pictures, clicking Classic repaints the backdrop to the panels art,
clicking Operator restores ours, and `aria-pressed` follows the choice. `tools/build-launcher.ps1
-Configuration Release -Platform x64` builds it, `tools/smoke-launcher.ps1` passes with
`codhq v1.1.4-codhq.5`, and the tracked release copies match the build. Screenshots:
`launcher-art-operator-1000.png`, `launcher-art-picker-1000.png`, `launcher-art-classic-1000.png`
in the project root.

Not verified: the picker inside the real WebView2 window (the window was not launched on the
desktop) and the `launcher-config.json` round trip, which uses the same write path as the volume
slider that already ships.

Published 2026-11-30 as `v1.1.4-codhq.5` (release run `46507951881`, all steps green, including the
tag check): asset `Shield_Launcher.exe` 1,664,000 bytes
`sha256:cca3f217c50967518963a44bae6a6a4af8e781ff415f73a09b7b719c061e4e65`, manifest 259 bytes; the
downloaded asset's hash equals the manifest's and prints `codhq v1.1.4-codhq.5`.

That build sized the classic picture `cover`, which in a wide window blew the square art up about
twice over. Keeping its height and centering it reads like the launcher always did, so the page was
fixed and released as **`v1.1.4-codhq.6`** (`d3d91be`, release run `46510100254`, green; published
2026-11-30 20:50:18Z; exe 1,664,000 bytes
`sha256:eaaab825b075342fef72c6ab12839889330443e19a2c5fef3d337ab8120d7993`, manifest 259 bytes). The
downloaded `.6` asset's hash equals the manifest's and prints `codhq v1.1.4-codhq.6`, and
`releases/latest` resolves to `v1.1.4-codhq.6`, so the `.4` on this PC is offered the update by the
launcher itself the next time it opens. Checked in the page at 1000x620 and in a wide window:
centered, no over-zoom, both tiles switch and mark the choice.

## The picker and the update offer, checked in the real window on this PC

`D:\bo4_game_files\project-bo4\launcher` carried `codhq v1.1.4-codhq.4` (1,477,632 bytes). The
launcher was started with `WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS=--remote-debugging-port=9222`, so
its own WebView2 window could be driven and read through the Chromium devtools protocol
(`dist/cdp.js`, gitignored scratch): real mouse events dispatched at the page's coordinates, not
synthetic OS input and not the browser preview.

Update offer, from the `.4` window at 1000x620: the update dialog was open with "Launcher
1.1.4-codhq.6 is out, you have 1.1.4-codhq.4. It restarts itself once updated.", `#version` read
`1.1.4-codhq.4` and there was no `#open-art` button, as `.4` has none. Clicking **Update now** with
a real mouse event wrote `launcher updated to 1.1.4-codhq.6` to `shield_launcher.log` at 02:32:05,
and the exe on disk became 1,664,000 bytes
`sha256:eaaab825b075342fef72c6ab12839889330443e19a2c5fef3d337ab8120d7993`, byte-identical to
`releases/latest` (`v1.1.4-codhq.6`, the same hash in its manifest). The next log line reads
`launcher 1.1.4-codhq.6, our build 1.1.4-codhq.6, update not needed`.

Picker, in the `.6` window the update installed (1000x620): `#open-art` present, the Background
dialog listing both tiles with Operator selected. Clicking Classic repainted the backdrop to
`launcher-classic.jpg` (`auto 100%`) and moved `aria-pressed` to Classic, and
`launcher-config.json` went from no `background` key to `"launcher": { "closeLauncherOnPlay":
false, "background": "classic" }`. After closing every launcher process and starting the exe
again, the window opened on `1.1.4-codhq.6` with `data-art="classic"` and the Classic tile still
pressed; clicking Operator repainted back and wrote `"background": "operator"`. Screenshots:
`launcher-real-update-offer.png`, `launcher-real-picker.png`, `launcher-real-classic.png`,
`launcher-real-restart-classic.png`, `launcher-real-operator.png`.

Could not be automated: attaching to the window the updater relaunches itself. `restart_launcher()`
starts the new exe while the old WebView2 still holds the debug port, so the relaunched instance
came up without it; the applied build was inspected by starting that same exe (hash above) with the
port. Everything above is a real WebView2 window, and the clicks are devtools input events rather
than a hand on the mouse. No source change was needed, so nothing was rebuilt or republished for
this check.

## Bot names, sized against the client's own ceiling

Fourteen names was not enough: the client only stops repeating when the file runs out, so any
lobby bigger than the list repeats again. The ceiling comes from Shield's own UI source rather
than a guess. `shield-support-mod`, `Lua/Frontend Side/Shield Options/ShieldOptions.lua` moves
`shield_com_clients` with `highValue = 126` and the comment "the engine has a team for 126
players at most", so a packed lobby is 126 clients and therefore **125 bots beside the host**.
The other paths are smaller: `DirectorPregame.lua` asks for `setlobbymaxclients 12` on the
custom-game screen (the same file also carries the old "set 18 clients/bots" comment),
`ZombiesLobbySettings.lua` locks a zombies lobby to 4, and Blackout has no bots (Shield's FAQ:
"Can I add bots to Blackout? No."). The mod's `CanAddMoreBotsToLobby` returns true without a
count, and the Shield launcher has no add-bot button at all, so nothing caps below the engine.

`bots.txt` now holds **174 names, all different case-insensitively**: our eight, the client's
own six (Not, NierPea, ATE47, Wanted, Divity, RealD4rk9), the handles its repos are built by
(ate47 is ATE47 again, plus bodnjenie14, renzopereyra115, packetverse, Praveshan0710 from the
project-bo4 and launcher contributor lists) and 156 CodHQ callsigns (26 words, six spellings
each). The originals are only ten in total, far under the ceiling, so the callsigns are ours and
are labelled as such. `Get-ShieldBotNames` adds each name through a case-insensitive
`HashSet`, so nothing can enter the file twice, and `Get-ShieldBotCeiling` returns 125 for the
tests.

The client's own log is the evidence for its assignment order: with the eight-name file it gave
`Lark_Star` to the ninth bot (03:44:00, `Assigned 'Lark_Star' to lobby bot`). Replaying that
exact order over a packed lobby (`names[i % count]`, 125 slots) against the file the installer
wrote to `D:\bo4_game_files` gives **125 distinct names**; the same replay against the previous
14-name list gives 14. The pool is 174 > 125 with 49 names (39%) of headroom, so a lobby would
have to hold more clients than the engine allows before any name could come round again.

## Random bot skins, bot names and the background picture (after a real session)

A real session's `project-bo4.log` showed two things worth fixing. First, the client hands bot
names out in `project-bo4\bots.txt` order and starts over at the end: eight names were assigned
in order (`Lark_Star`, `Muhi`, ... `Arya`) and the ninth bot got `Lark_Star` again, so a lobby
with more bots than names has two called the same. `bots.txt` now lists our eight names and then
the client's own original six (`Not`, `NierPea`, `ATE47`, `Wanted`, `Divity`, `RealD4rk9`, what
Project BO4 shipped before the file existed), fourteen in all, which is more than a full lobby;
the installer still only writes the file when it is missing or still one of ours (the seven- and
eight-name lists from earlier builds are refreshed, a hand-written list is kept).

Second, `project-bo4.json` held `lua.botsrandom: 10` and the client's own log said
`set shield_botsrandom 0;`: the setting is read as a number and only 1 turns random outfits on,
so anything else is silently off. `Set-ShieldRandomBots` now writes 1 when the key is missing,
leaves a 0 the player chose alone, and puts any other value back to 1 (with an `[OK]` line saying
what it found). The launcher's Client settings renders `lua.botsrandom` as a **Random bot skins**
switch instead of a free number field, so it can only write the 1 or 0 the client reads: clicked
off, `project-bo4.json` went to `"botsrandom": 0`; clicked on, back to `1` (read from the file
both times, in the real `.7` window).

The classic background picture (700x600) was fitted to the window's height, which left a bare
black band beside it in the 1000x620 window; both pictures now use `background-size: cover`, and
a screenshot of the real window shows the art edge to edge. The build is `1.1.4-codhq.7`
(`tools/build-launcher.ps1` + `tools/smoke-launcher.ps1` both pass) and it is copied into the
install at `D:\bo4_game_files\project-bo4\launcher`; `releases/latest` still serves `.6`, so
nothing was published. The `.6` exe is kept at `D:\Shield_Launcher-codhq.6-backup.exe`.

## The download tracker and Play Client, checked on this PC

The installer's own `Invoke-ShieldContentSync` was run against `D:\bo4_game_files` with Target
Range's two files moved out (195,989,368 + 63,635,456 bytes), so Shield's launcher really had
247.6 MB to fetch; `--check` agreed before the run (`component mp_targetrange missing download
259624824`, `ready 0`). `dist/Test-ShieldTracker.ps1` loads install.ps1 through
`tests\Import-InstallScript.ps1` and gives the download the window's own log control (a WPF
`RichTextBox` plus `$global:LogEntries`), recording every `Add-LogEntry` / `Set-LogEntryText` /
`Move-LogEntryToEnd` / `Write-Progress` call.

First run exposed a real text defect: with nothing downloaded yet the line read
`Shield: downloading 0% -  of 247.6 MB`, because `Format-BattleNetSize` returns an empty string for
0 (it means "unknown" elsewhere, but here 0 is known). `Format-ShieldProgress` now writes `0 B` for
a known zero, with a Pester case (`shows a known zero as 0 B instead of a gap`).

Second run, after the fix: one `Add-LogEntry`, 17 `Set-LogEntryText` calls on that same line (4
distinct texts: `0% - 0 B of 247.6 MB`, `75.5% - 186.9 MB of 247.6 MB - 36.5 MB/s - under a minute
left`, `36.7 MB/s`, then `installing 2 file(s) ...`), no `Move-LogEntryToEnd` (nothing else was
written in between), 17 `Write-Progress` calls moving 0 -> 75 -> 100 and one `-Completed`, and the
log held exactly one entry when the run ended. `sync ok`, 19 s, and both files came back with the
hashes they had before (`df576253...` for `mp_targetrange.ff`, `627e315d...` for
`mp_targetrange.xpak`), with `project-bo4/temp/launcher_dl` emptied afterwards.
The percentage sits at 0 for the first ~10 s because the launcher writes a part into
`launcher_dl` only when it is complete: with two files those were one 187 MB part and one 63 MB
part, so the bar moved in two steps. A full 61-file sync arrives in many smaller steps.

Play Client, in the `.6` window (`1.1.4-codhq.6`, `Play Client` enabled, `Game files up to date`):
a real click started `D:\bo4_game_files\BlackOps4.exe` (PID 32532, `03:02:49`, window
`Call of Dutyr: Black Ops 4`, 887 MB after 20 s) and `project-bo4.log` then showed the client
loading (`[pmem]` pools, `[ PLATFORM ]: language 'en_',` at 03:04:17); the launcher's toast read
`Game started.` and the dock went back to idle with every button enabled. Game and launcher were
closed again afterwards. This PC's setup utility was rebuilt with the tracker fix:
`dist/CodHQ-Setup.exe`, 735,744 bytes, `sha256:ab46be920d709304646e3f0dd0f6da146c496a00d4677f6d8ead696136d3c063`,
and the packaged script carries the new `doneSize` line.

## Why bots wear your character in the pre-game lobby

After the `lua.botsrandom` fix the setting itself is not the problem: `project-bo4.json` holds
`"botsrandom": 1` and the client's own log shows `set shield_botsrandom 1;` before the match, so
`MPChanges` registers `callback::on_spawned(&MpBotOnSpawned)` and a bot takes a random outfit when
it spawns. The lobby screenshots show the other half: in the pre-game draft bots have no look of
their own yet, and the game draws the host's character on every one of them.

The code that gives them one there is `BotPickLook` / `BotTakeLook` and
`detour draft<...>::assign_remaining_players` in `shield-support-mod`
`Scripts/Multiplayer/BotsFuncs.gsc`, added in `f6c271a` (2026-11-26: "bots take their look's
character in the draft, where the game gives them theirs"). The mod the client loads is the one
Shield's content release ships, and that release is older than the fix: its manifest
(`releases/download/content/manifest.json`) is version `2026.11.25-0503`, its
`project-bo4/launcher/packages/T8ShieldSupport.zip` lists `Scripts/SupportGSC.gsic` at 363,860
bytes — the installed file's size and sha256 `79f9da80…` — and the installed
`SupportUtils/SupportHashes.txt` (2,084 names) has neither `bottakelook` nor `botpicklook` nor
`assign_remaining_players`, while the repo's `hashes.txt` at `ca4063d` (2026-11-30, 2,255 names)
has all three. The content release therefore does not carry the lobby half of the feature.

**Fixed: the installer applies the mod's own pinned script build.** `Get-ShieldSupportBotLookPin`
pins upstream commit `f6c271aad15e5706a34a015d39c01371dad732fb` (2026-11-26) and
`Install-ShieldSupportBotLook` runs after `Invoke-ShieldContentSync` in both `Install-GameClient`
and `Update-GameClient`. It fetches the three script files to a folder beside the game first and
checks size and SHA-256 (`SupportGSC.gsic` 381,956 B
`12898d330db27aa833ccfe5eb9a4569f4fb9a01456710181b8cc0f710307ca82`; `SupportCSC.csic` 39,320 B
`90f356b4422c306ee4fdd07c38e9841e54d162b3afd23f0bbc498908866bb1e7`; `SupportHashes.txt` 69,861 B
`b9ff3f48768fd19d71947f022a8b4b301252880cad1e477ef4f4e92604be8413`) plus the three hash names,
so a failed fetch or a re-uploaded tag changes nothing. Only then does it copy the build it
displaces to `SupportUtils\codhq-backup` (with `build.txt` and a `Restore.ps1`), replace the
files, and verify the installed hash list now reads `lobby`. The mod's Lua, `Data`,
`metadata.json` and support fastfile stay the content release's, because the newer
`metadata.json` registers `Lua\Frontend\EmblemImport.luac`, which this content release does not
ship, and its Lua and characters belong to fastfiles compiled from the mod's assets — only the
script build is swapped.

The game folder on this PC now holds it: before, `SupportGSC.gsic` was
`79f9da8009510e6b36e684e238313c4713b4625ca8a5c2d1e3a7d9b02c6ce74b` and `Get-ShieldSupportBotLook`
said `spawn`; after the install it is
`12898d330db27aa833ccfe5eb9a4569f4fb9a01456710181b8cc0f710307ca82` and the state reads `lobby`, with
the installed `SupportHashes.txt` holding `bottakelook`, `botpicklook` and
`assign_remaining_players`. `bots.txt` (174 names) and `project-bo4.json` (`lua.botsrandom` 1)
were byte-identical afterwards. The restore was run for real — `gsic` went back to `79f9da80…`
and the state back to `spawn` — and the install then put the fixed build back, so the one-line
restore works:

    powershell -NoProfile -ExecutionPolicy Bypass -File "D:\bo4_game_files\project-bo4\internals\T8ShieldSupport\SupportUtils\codhq-backup\Restore.ps1"

That first attempt did not survive the launcher. Shield's launcher re-checks the support package
against its content manifest on every start (`package_state`: each file's size and CRC-32 from
the manifest's `entries`), so the replaced scripts read as `Support mod - 2.7 MB to download` and
the Play button became **DOWNLOAD FILES**. Pressing it at 11:37 put the published build back
(`project-bo4\launcher\shield_launcher.log`: "downloading 1 parts, 2872220 bytes, for 1 files",
"installed 1 files"), and the 11:37 match then ran the old scripts — the lobby showed six copies
of the same character. The manifest address is `launcher/content-url.txt` and the launcher accepts
a local folder for it, so the install now keeps `launcher/content-pinned/manifest.json`: the live
manifest with only the three support entries rewritten to the new sizes and CRC-32s, the live
address beside it in `source-url.txt`, and `content-url.txt` pointing at the folder. Verified with
the launcher itself on this PC (`--check`): "manifest 2026.11.25-0503, 61 files, 0 bytes to
download, ready 1" while the bot-look build is installed — previously the same check answered
2,872,220 bytes and ready 0. The one-line restore also deletes the copy and points the check back
at the published manifest; the round trip was run for real (restore → `79f9da80…`/`spawn`, GitHub
URL back, copy gone; install → `12898d33…`/`lobby`, copy back; launcher ready 1). `Invoke-ShieldContentSync`
drops the copy before it syncs, so CodHQ's Update still fetches new content.

What is left is not code: the lobby visuals need one match played after the fix to confirm
bots keep their own characters in the pre-game draft. `Set-ShieldRandomBots` now reads the
installed build's hash list (`Get-ShieldSupportBotLook`) and says which behaviour it found —
`spawn` for the old build, `lobby` once `bottakelook`, `botpicklook` and
`assign_remaining_players` are in it — and the installer logs the new state. Pester covers the
pinned install with its backup, a tampered build that changes nothing, an already-fixed build
that is left alone, and the detector for `spawn`, `lobby` and no-mod-installed. The `botsrandom`
logic is unchanged.

## The pinned build in the real game folder, 2026-12-01

The pinned build is installed at `D:\bo4_game_files` and the launcher keeps it. `SupportGSC.gsic`
is 381,956 bytes, `12898d33db27aa833ccfe5eb9a4569f4fb9a01456710181b8cc0f710307ca82`, written at
12:16; `shield_launcher.log` answered "manifest 2026.11.25-0503, 61 files, 0 bytes to download,
ready 1" at 12:28:48 and again after the game closed, so the content pin held through the run. The
client loaded that file at 12:29:24 (`loaded scriptparsetree
project-bo4/internals\T8ShieldSupport\Scripts\SupportGSC.gsic`). The file carries the code and not
only the names in its hash list: its compiled bytes hold the identifier hashes of `botpicklook`
(4 hits), `bottakelook` (4) and `assign_remaining_players` (2), while the build it displaced in
`SupportUtils\codhq-backup\Scripts` (363,860 bytes) holds none of the three.

That run did not reach the step the fix changes. `project-bo4.log` shows the lobby with the bots
named from the 174-name `bots.txt` (Lark_Star, Muhi, Rafie, Sharko, Slomo, xib, melly, Arya, ...)
and `set shield_botsrandom 1;`, the countdown running out at 12:32:47, `loading
.../zone/mp_seaside.ff` from 12:32:49, and the game closing at 12:33:08 while the map was still
loading. `BotTakeLook` runs from the mod's `draft::assign_remaining_players` detour, so it acts
when the match's draft assigns the players who have not picked, after the map has loaded. The
lobby screenshot from that run therefore shows the lobby preview, which draws one character for
the bots before that assignment; it is not evidence that the pinned build failed. The models also
stream in with the zone (the `[zones]` lines in the same log), which is why they took a minute to
appear.

Still unproven: whether the bots carry different characters once the draft has run. That needs a
match played past the loading screen. If they still share one character in the match, the detour
does not fire in this game build and the fix belongs upstream in `shield-support-mod`; the
installer can only put that build in place, which it does.

### Why that run ended, and whether the detour is wired

The 12:33:08 exit was the game's own clean shutdown, not a crash and not a missing or bad file.
`project-bo4.log` ends with the client's banner (`Project Bo4 Shutting Down ...`) and
`[Music Manager] shutdown..`; Windows' Application log has no event at all between 12:30 and
12:36 (no `Application Error`, no Windows Error Reporting entry); the only crash report the
client ever wrote is `minidumps/shield-crash-2026-11-30-22-37-38.zip` from 30 November, and
nothing was written for 12:33. The map had loaded: `[zones] preload memory after mp_seaside:
1732 MB, 1449 MB of it free` at 12:33:01, after the launcher had confirmed every file of its
manifest (`manifest 2026.11.25-0503, 61 files, 0 bytes to download, ready 1` at 12:28:48).
`players/config.ini` and `players/user_settings.cgp` were written at 12:33, which is what the
client does on an orderly exit. So the session ended because the game was closed, seven seconds
after the map finished loading and before the draft could run; nothing in the install caused it.

The detour is wired in this game build. The loader logged it when the mod was loaded at
12:29:24, in the 52 detours of `SupportGSC.gsic`:

    read detour 5a993bde : namespace_4c9674ab<script_b6e300c57e493fa>::function_6d7735de / offset=0x378f8+0xe6

`6d7735de` is the hash the mod's own `SupportHashes.txt` gives for `assign_remaining_players`
(`0x6D7735DE, assign_remaining_players`), so the loader resolved the mod's `detour
draft<...>::assign_remaining_players` against this build, and the same file's compiled bytes hold
`botpicklook` (4 hits) and `bottakelook` (4). The detour calls `BotTakeLook`, which runs from
`draft::assign_remaining_players` after the map is up; a session closed during loading never
reaches it. No installer change was needed for any of this.

## Current status — the last word

Everything above is a chronological entry; where an earlier entry says the exe reports
`1.1.4-codhq.1`, it describes the build at that moment. **The published launcher is
`v1.1.4-codhq.7`**: `CODHQ_VERSION 1.1.4-codhq.7` at `3b7cf89`, tagged and released on 2026-12-01
by run `46607366826` with
`sha256:85afa2872c1523e185a3995daa944d64bf3a2a45abe8baeb8c459ea2a6cc084d` (1,665,024 bytes), the exe
printing `codhq v1.1.4-codhq.7`. `releases/latest` resolves to `v1.1.4-codhq.7` and its manifest
serves version `1.1.4-codhq.7`, minimum `1.1.4`. `v1.1.4-codhq.6`
(`sha256:eaaab825…`) and `v1.1.4-codhq.5` (`sha256:cca3f217…`) stay published at their own tags
and are no longer what `releases/latest` serves. The installer's `dev` carries the BO4 pass and `Arya` in the bot list; both repos' CI is
green on the commits above. See [Current pointers](#current-pointers) for the table.

## What the fix did and did not change, and the lobby preview (2026-12-01)

The in-match variation is older than the pinned build. In the mod's sources, `SetRandomSkin()`
(`Scripts/Multiplayer/BotsFuncs.gsc` at `25f3749`, the commit before the fix) already rolled a
character per bot with `setspecialistindex`, and `MPChanges()` (`Scripts/Support.gsc`) threads it
from `callback::on_spawned` only while `shield_botsrandom` is on, which is the client's
`lua.botsrandom`. The build the content release shipped holds those names too:
`setspecialistindex` 3 hits and `setcharacteroutfit` 6 in the 363,860-byte gsic, and none of
`botpicklook`, `bottakelook` or `assign_remaining_players`. What stopped the variation here was
the setting: `project-bo4.json` held `lua.botsrandom: 10`, the client's log said
`set shield_botsrandom 0;`, so no bot was given a look at all and every one kept the default, in
the lobby and in the match. `Set-ShieldRandomBots` putting that value back to 1 is the change
that makes them differ once they spawn; the pinned build adds the half the release never had:
`BotPickLook`/`BotTakeLook` from `draft::assign_remaining_players`, so the character is taken
where the game hands one out (the draft) and kept in `pers` for the whole match instead of being
re-rolled each round.

The pre-game lobby preview is client-side and cannot be fixed from the scripts. It is drawn by
the game's frontend (`CoD.PlayerRoleUtility.UpdatePositionDraftModels`, which
`DirectorPregame.lua` calls) from each lobby client's chosen character, the same lobby data
`Engine[getcharacterindexforclientnum]` reads in the mod's own Lua, and a bot has no pick until
the match's GSC assigns one after the map loads. The uniform character in the screenshot is the
game's default for a client with no pick, the way retail custom games draw a bot before the
draft. The mod can wrap `UpdatePositionDraftModels` (`ZMForcedCharacter.lua` already does, and
`CharacterCategories.lua` wraps `GetHeroList`), but `sendcharacterdraftselection` is the only
per-client draft call the shipped Lua has and it sets the local player's own pick. An upstream
fix would need the preview and the draft to agree: one pick per bot used by both (seeded, for
example, by the bot's name) instead of `BotPickLook`'s fresh roll. That is `shield-support-mod`
and possibly the client's lobby data, not this installer.

Upstream and the content check, verified today: the pin `f6c271a` is an ancestor of `main`,
`BotsFuncs.gsc` is byte-identical between the pin and `main` (empty `git diff`), and
`hashes.txt` on `main` (2,384 lines) still names `botpicklook`, `bottakelook` and
`assign_remaining_players`. The live content manifest is still `2026.11.25-0503`, so the release
does not carry the fix yet; a semantic diff of it against
`launcher/content-pinned/manifest.json` shows exactly three entries changed (gsic 363,860 to
381,956 and its CRC-32, csic CRC-32 only, hashes 67,066 to 69,861) with nothing else of the
manifest's 2,552 JSON lines different. `Invoke-ShieldContentSync` still drops the copy before it
syncs, so new content arrives normally and the copy is only rebuilt while it is needed.

One defect turned up in that check: a second install on a folder that already had the pinned
build reset the manifest copy to the release's sizes, because the already-fixed branch ran
`Set-ShieldSupportLookManifestPin -Files @()`, which rewrites the copy from the live manifest.
Play would then turn into DOWNLOAD FILES again and the launcher would put the old script build
back. The branch now checks the installed three files against the pin and rebuilds the copy from
them, so a re-run repairs it, and drops the copy when the content release itself ships the fix;
Pester covers the second run. The `present` line also no longer says the lobby gets the looks.

## Publishing 1.1.4-codhq.7, and the .6 update offer (2026-12-01)

Tag `v1.1.4-codhq.7` on `3b7cf89` was pushed at 08:29; run `46607366826` ("Release launcher")
built it and attached `Shield_Launcher.exe` (1,665,024 bytes,
`sha256:85afa2872c1523e185a3995daa944d64bf3a2a45abe8baeb8c459ea2a6cc084d`) and
`launcher-manifest.json` to a release that is neither a draft nor a prerelease. `releases/latest`
resolves to it and its manifest serves version `1.1.4-codhq.7`, the
`.../download/v1.1.4-codhq.7/Shield_Launcher.exe` address, the same SHA-256 and minimum `1.1.4`.
The first fetch after the release still returned a cached .6 copy; a cache-busted fetch and the
release's own asset both had .7.

The .6 to .7 offer was exercised with the published .6 exe (1,664,000 bytes, `eaaab825…`) and
the published .7 bytes: against a local manifest naming .7 and its SHA-256, `--launcher-update`
logged `launcher_release 1.1.4-codhq.7 available 1`, downloaded 1,665,024 bytes, verified the hash
and swapped, ending as `codhq v1.1.4-codhq.7` with `sha256:85afa287…`. Against the real
`releases/latest` on this PC the same exe timed out four times fetching the manifest (`Download
failed: The operation timed out`) while `curl -4` fetched it in 0.37 s; WinHTTP is on direct
access here and IPv6 does not resolve, so the failure is this machine's WinHTTP path, not the
release. The in-page prompt against GitHub could therefore not be watched on this PC; the local
run is what proves the comparison, the download, the hash check and the swap.

## Publishing 1.1.4-codhq.8, and the WinHTTP stall the .6 build hit (2026-12-01)

The .6 exe on this PC sat at "Downloading…" against the .7 offer, and an earlier check had already
shown its manifest fetch timing out four times while `curl` fetched the same address in 0.37 s. The
launcher's own update was hardened rather than relying on this machine's WinHTTP: `fetch()` asks
WinHTTP and, when the connection produces no answer at all, fetches the same URL over WinINet
(`wininet.dll`, the stack `Invoke-WebRequest`/`urlmon` use, measured here at 200 in 209 ms and a full
1,665,024-byte exe in 1.87 s). A fallback download restarts at byte 0 and only a 200 may truncate, so
no bytes are duplicated, and the manifest's SHA-256 still decides what gets swapped. The release check
uses a 5/5/5/12 s session with `launcher_attempts = 2` — content downloads keep 15/15/30/60 s and
four — and the prompt reads `Content-Length`, so it shows a percentage instead of a silent label.

Tag `v1.1.4-codhq.8` on `76ee77e` was pushed at 14:33; run `46668813765` built it and attached
`Shield_Launcher.exe` (1,669,632 bytes, `sha256:42561da0…08c1`) and `launcher-manifest.json` to a
release that is neither a draft nor a prerelease, so `releases/latest` serves version `1.1.4-codhq.8`,
the `.../download/v1.1.4-codhq.8/Shield_Launcher.exe` address and minimum `1.1.4`. The published .7
bytes run in a temporary folder read its own version, reported "up to date" on the first fetch taken
in the same minute as the release, and on the next run logged `launcher 1.1.4-codhq.8, our build
1.1.4-codhq.7, update offered`, downloaded and hash-verified the published exe, and swapped to
`codhq v1.1.4-codhq.8` in 1.1 s. This PC's install (`D:\bo4_game_files\project-bo4\launcher`) now runs
the .8 build, with the .6 exe kept beside it as `Shield_Launcher.exe.codhq6-backup`; `--check` there
still reports the pinned manifest `4917ab7c…b6affd5`, 61 files and `download 0`.
