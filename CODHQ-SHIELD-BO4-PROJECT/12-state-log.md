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
- Release `v1.1.4-codhq.1`, latest, target `main`, not draft/prerelease:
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

## Current pointers

| Thing | Value |
|---|---|
| Repository | `https://github.com/LarkTheStar/codhq-shield-launcher` |
| `main` | `357c6ae` |
| Base | `5387cae` (`v1.1.4-cb.26`) |
| `CODHQ_VERSION` | `1.1.4-codhq.1` |
| Last green CI | release run `46292305676` (tag `v1.1.4-codhq.1`) |
| Releases | `v1.1.4-codhq.1`, marked latest |
| Tags | `v1.1.4-codhq.1` pushed and published |

## Verification numbers, all from this work

| Check | Result |
|---|---|
| Installer suite | 277/277, Windows PowerShell 5.1 and 7 (258 + 13 launcher-update + 6 game-exe tests) |
| BO4 panel harness | 12/12 |
| Installer launcher-update harness | 17/17 |
| Mods / ZIP matrix | 18/18 |
| Release workflow harness | 21/21 |
| Manifest consumed by real installer code | 6/6 |
| Local Release x64 build | clean |
| GitHub Build on the fork | success |

## Next actions, in order

1. ~~Push `v1.1.4-codhq.1`.~~ Done, run `46292305676`.
2. ~~Confirm the two assets, the manifest fields and the exe's `--version`.~~ Done, 14/14 live.
3. Test one real install on a machine with the setup utility: Auto-update off, then on.
   (A PC on CB's launcher is now offered ours: `1.1.4-codhq.1` outranks `1.1.4-cb.26` since the
   ordering fix. The next tag on 1.1.4 should still be `v1.1.4-codhq.27` — see 07.)
4. Optional, later: log viewer, single-instance guard, `--play <mode>` handoff with a catalogue change,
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
unchanged (`v<upstream>-codhq.<n>`); only the counter convention for future tags is recorded — the
next 1.1.4 build is `v1.1.4-codhq.27`, so an older utility that compares numbers alone agrees too.
`v1.1.4-codhq.1` was not moved and no release was cut.

Suite: **281/281** under Windows PowerShell 5.1 and PowerShell 7, exit 0 in both.
