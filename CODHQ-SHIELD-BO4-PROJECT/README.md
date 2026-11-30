# CodHQ Shield Launcher — Project BO4 — project record

This folder is the complete record of the CodHQ Shield Launcher work: what it is based on, what we
changed and why, how to build and test it, how the launcher's own update prompt and the PowerShell
setup utility share the launcher update, and how a release is published. It is written so that a future session (human or assistant)
can pick the work up without re-reading the whole history or re-deriving decisions.

It lives beside the checkout, not inside it: `shield-fork/codhq-shield-launcher` is the repository,
this folder is the notebook.

## Current state (last verified 2026-11-29)

| Thing | Value |
|---|---|
| Repository | `https://github.com/LarkTheStar/codhq-shield-launcher` (public) |
| Fork `main` | `d3d91be`; base `5387cae` (`v1.1.4-cb.26`) |
| Installer `main` | code `038e28d` (fast-forwarded from `73cfd6d`), then this record's docs commits; CI green on `038e28d`: Tests run `46309486472`, 285/285 both shells |
| Product name | CodHQ Shield Launcher |
| Binary | `Shield_Launcher.exe` (name kept on purpose, see [10-decisions.md](10-decisions.md)) |
| Version macros | `LAUNCHER_VERSION "1.1.4"`, `CODHQ_VERSION "1.1.4-codhq.6"` |
| `--version` output | `codhq v1.1.4-codhq.6` |
| CI on the fork | green: Build `46510057014` (`d3d91be`); the release run below |
| Release published | **yes** — `v1.1.4-codhq.6`, latest (published 2026-11-30 20:50:18Z); exe 1,664,000 bytes `sha256:eaaab825b075342fef72c6ab12839889330443e19a2c5fef3d337ab8120d7993`, manifest 259 bytes |
| Earlier releases | `v1.1.4-codhq.5` (the picker, `sha256:cca3f217…`), `v1.1.4-codhq.4` (`sha256:9138f799…`), `v1.1.4-codhq.3` (`sha256:7bc5c028…`), `v1.1.4-codhq.2` (`sha256:2f229684…`) and `v1.1.4-codhq.1` (`sha256:7c84c445…`), still published at their own tags |
| Release run | `46510100254` — all steps green, including the tag check |
| Manifest | `releases/latest/download/launcher-manifest.json` resolves unauthenticated: `version 1.1.4-codhq.6`, `minimum 1.1.4`, the sha256 above |
| Asset URL | `https://github.com/LarkTheStar/codhq-shield-launcher/releases/download/v1.1.4-codhq.6/Shield_Launcher.exe` |
| Live verification | 14/14 through the real `install.ps1` functions: a real `v1.1.4-codhq.1` exe is offered `1.1.4-codhq.2`, replaced (`.previous` kept) and read back as `v1.1.4-codhq.2`; the downloaded asset's hash equals the manifest's |
| Next step | the installer's own download tracker on a real 2.2 GB content sync (the launcher's game files are already up to date on this PC), then a game launch; the in-launcher update prompt and the background picker are verified in the real window (see `12-state-log.md`) |

## Read these in this order

| File | What it answers |
|---|---|
| [01-base-and-lineage.md](01-base-and-lineage.md) | What the fork is based on, the three repositories, remotes, history |
| [02-architecture.md](02-architecture.md) | How the launcher is built and how its page talks to native code |
| [03-what-we-changed.md](03-what-we-changed.md) | Every change we made, M0–M6, file by file |
| [04-build-and-verify.md](04-build-and-verify.md) | Build locally, run the harnesses, what was verified |
| [05-installer-integration.md](05-installer-integration.md) | How `install.ps1` updates and validates the launcher |
| [06-mods-and-zip-library.md](06-mods-and-zip-library.md) | The ZIP reader and the mods library in detail |
| [07-release-pipeline.md](07-release-pipeline.md) | Tags, `release.yml`, the manifest, publishing, CI constraints |
| [08-maintenance-playbooks.md](08-maintenance-playbooks.md) | Step-by-step recipes for the routine jobs |
| [09-issue-triage.md](09-issue-triage.md) | Upstream issues and where each one stands |
| [10-decisions.md](10-decisions.md) | Why the design is the way it is, and what was rejected |
| [11-known-gaps-and-risks.md](11-known-gaps-and-risks.md) | What is unverified, and the real risks |
| [12-state-log.md](12-state-log.md) | Chronological record of the work and its verification numbers |
| [13-real-install-check.md](13-real-install-check.md) | The run to do on a BO4 machine: GUI update with Auto-update off, then on, content sync, what to record |

## Ground rules for whoever continues this

1. **Nothing is published, tagged or pushed without being asked.** Committing, tagging and releasing
   are separate decisions; the release is the user's to trigger.
2. **`install.ps1` is the product.** It is a large, working installer; changes go in surgically and
   its suite (258 tests) plus the BO4 panel harness (12) have to stay green.
3. **The launcher does not update itself.** `content_update.cpp` keeps the self-swap off; the setup
   utility owns the binary. Do not re-enable it without also removing the installer's updater.
4. **`Shield_Launcher.exe` is a contract**, not just a name: `Get-ShieldLauncherPath`, `--check`,
   `--sync`, `content-url.txt`, `content-sync.log` and the mods paths all hinge on it.
5. **The page is ours.** Upstream merges take `-X ours` on `ui/index.html|style.css|app.js`; new
   upstream text is ported by hand. Everything native merges normally.
6. Docs in the repository (`docs/shield-fork/`) are the user-facing summary; this folder is the
   detailed record. When behaviour changes, update both.

## Quick commands

```powershell
# build (VS2022 Build Tools is enough)
tools/premake5 vs2022
msbuild build/Shield_launcher.sln /p:Configuration=Release /p:Platform=x64   # -> build/bin/x64/Release/Shield_Launcher.exe

# installer suite and the BO4 panel harness
powershell -NoProfile -ExecutionPolicy Bypass -File tests/Invoke-Tests.ps1 -Output Normal   # 285 tests
powershell -NoProfile -STA -ExecutionPolicy Bypass -File dist/Check-Bo4Panel.ps1            # 59 checks (repo root of the installer project)

# publish the launcher (the only publishing action; the next tag continues the counter)
git tag v1.1.4-codhq.3; git push origin v1.1.4-codhq.3
```
