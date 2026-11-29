# 11 — Known gaps and risks

Honest list. Nothing here is a known bug; these are things that have not been proven, plus real
hazards with the trigger.

## Not verified (and cannot be, on this machine)

| Area | What is missing | How to close it |
|---|---|---|
| WebView2 window | The page was reviewed in a browser preview host and the native side by CLI; the actual window inside `Shield_Launcher.exe` was never driven | Run the built exe on a machine with WebView2 and click through Play/Repair/Mods |
| Real Play session | No BO4 / Battle.net install here | Launch a game install and check `--online`/`--offline`/`--vanilla` |
| Live content sync | Needs the real content manifest and a game install | `--check` then `--sync` against upstream's `content` release |
| Release `gh release create` step | Publishing was intentionally left to the user; the flags were checked against gh 2.105 and the gate/manifest were exercised for real | The first tag push |
| Channels layout in the exe | `Channels` structure and `riicon` | As above |

## Risks with real triggers

1. **Manifest/exe version drift.** If a release's `manifest.version` disagrees with what the exe
   prints, the installer will keep offering the same update. Prevented by generating the manifest from
   `version.hpp` after the build and gating the tag against it. If it ever happens: publish the next
   build; do not hand-edit the asset.
2. **Minimum raised without shipping the setup utility.** `Required` installs even with Auto-update
   off. Raise `CODHQ_LAUNCHER_MINIMUM` and `-LauncherMinimum` together, and publish the utility first.
3. **A launcher running during an update.** `Install-ShieldLauncherBinary` refuses
   ("Shield Launcher is running. Close it, then update again."). Do not "fix" this by killing the
   process: a half-written exe is worse than a deferred update.
4. ~~**Numbering vs CB.**~~ Closed: `Compare-ClientVersion` now ranks a CodHQ build above every
   other build of the same base, so `1.1.4-cb.26` and `1.1.4.26` are offered `1.1.4-codhq.1`. The
   counter convention for future tags — continue above CB's, the next 1.1.4 build is
   `v1.1.4-codhq.27` — is in [07](07-release-pipeline.md).
5. **Upstream page merges.** `-X ours` on the page means upstream's new UI text and new message types
   never arrive automatically. A native `type` the page does not handle is a silent no-op. After each
   sync, diff the native `postWebMessageAsJson` calls against `app.js`.
6. **Premake in-tree binary.** `tools/premake5.exe` is 5.0.0-beta8. If GitHub's VS2026 image changes
   something premake does not know, `generate.bat` is the first step to fail. Fallback: `vs2022` with
   `build/Shield_launcher.sln`, or update the premake binary deliberately.
7. **Tracked binaries in the release tree.** A Release build rewrites `Latest-Release-Files/*.exe`.
   Accidentally committing a Debug build there would ship a Debug launcher through `package.ps1`.
8. **Partial clone + promisor remote.** The local clone lazily fetches from `cb`. Deleting that remote
   before `git repack -a` can break pushes and merges of older history.
9. **Sparse checkout.** New top-level directories can be silently un-addable until
   `git sparse-checkout disable`.
10. **`install.ps1` encoding.** Pure ASCII, no BOM. A stray em-dash from a documentation edit copied
    into a string literal can break parsing under PowerShell 5.1.
11. **`releases/latest` is a moving target.** Anything that unpublishes or un-latests the newest
    release changes what every installed setup utility sees. Publish forward, do not shuffle.
12. **Windows only.** No Linux/Proton path (upstream PR #3 unmerged, and it carries a competing
    `zip_archive.cpp`). Nothing in our changes assumes Windows beyond the existing launcher.

## Out of scope on purpose

- Client internals (crashes, progression, `sv_cheats`, offsets) — GPL-3.0 upstream's.
- Re-hosting game content.
- Anti-cheat, DRM, or anything that would alter the game's trust boundary.
- Renaming the executable in v1.

## Definition of "done" for future work

A change is done when: it builds Release x64; the installer suite is 258/258; the harness for the
touched contract passes; the four surfaces (native, page, CLI, log) agree; `docs/shield-fork/` and
this record are updated; and anything not actually exercised is listed above rather than implied to
work.
