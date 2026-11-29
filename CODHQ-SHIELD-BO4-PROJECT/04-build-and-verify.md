# 04 — Build and verify

## Local build

Toolchain that is enough: **Visual Studio 2022 Build Tools** with the C++ workload and a Windows SDK
(ATL is no longer required). No Python, no Node, no CMake.

```bash
# from the repo root, in Git Bash on Windows
export MSYS2_ARG_CONV_EXCL='*'                     # so /p: switches are not path-converted
./tools/premake5 vs2022                            # generates build/Shield_launcher.sln
"/c/Program Files (x86)/Microsoft Visual Studio/2022/BuildTools/MSBuild/Current/Bin/MSBuild.exe" \
  /nologo /m /v:minimal /p:Configuration=Release /p:Platform=x64 build/Shield_launcher.sln
# -> build/bin/x64/Release/Shield_Launcher.exe
```

Premake's post-build copies the exe into `project-bo4/Latest-Release-Files/` (and into
`%SHIELD_BO4_DIR%` when set), which is why those binaries show as modified after every Release build.

Notes:

- `generate.bat` calls `tools/premake5 %* vs2026`; it is for CI. Locally `vs2022` is fine and produces
  `build/Shield_launcher.sln` (`vs2026` produces `build/Shield_launcher.slnx` — both work).
- The repo ships premake **5.0.0-beta8**, which does have the `vs2026` action.
- `build/` is gitignored. Do not commit it.
- The repo is CRLF. `install.ps1` must stay **pure ASCII, no BOM** (it is loaded by Windows
  PowerShell 5.1 and has to parse there).

## CI (GitHub Actions)

`.github/workflows/build.yml` — upstream's, unchanged: on every push to a branch and every PR it runs
on `windows-2025-vs2026`, generates projects with `generate.bat`, restores NuGet, builds Release x64
and packages with `tools/package.ps1`. CB-only publish steps are guarded by
`github.repository_owner == 'CBServers'`, so on our fork they are **skipped** (verified — see below).

Verified on the fork on 2026-11-29, run `46291275671` (`main` @ `c47eb87`), every step green:

```
success  Generate project files     -> "Generated build/Shield_launcher.slnx..."
success  Restore NuGet packages
success  Build Release
success  Package release tree       -> "copied Shield_Launcher.exe", "Package complete: D:\a\...", "Launcher zip: ..."
skipped  Publish launcher release   (CB owner gate)
skipped  Ask the updater to check for it
```

That single run proves the whole path the release workflow reuses.

## Verification harnesses (the numbers that matter)

| Harness | Command | Expected | What it proves |
|---|---|---|---|
| Installer suite | `powershell -NoProfile -ExecutionPolicy Bypass -File tests/Invoke-Tests.ps1 -Output Normal` | **277/277** | `install.ps1` behaves, including the launcher code, the 13 launcher-update tests and the 6 game-exe tests |
| Installer suite (PowerShell 7) | `%TEMP%\pwsh7\pwsh.exe -NoProfile -File tests/Invoke-Tests.ps1` | **277/277** | the same suite under the shell `.github/workflows/tests.yml` also runs |
| Launcher update (in the suite, offline) | `Invoke-Pester tests/install.Tests.ps1 -FullNameFilter '*Shield launcher update*'` | **13/13** | manifest, version order, offer/required, install, wrong hash, running guard, rollback, content order, auto-update gate |
| BO4 panel (real GUI) | `powershell -NoProfile -STA -ExecutionPolicy Bypass -File dist/Check-Bo4Panel.ps1` | **12/12** | the BO4 panel renders and writes `Locales.bo4` |
| Installer update path | `dist/Test-InstallerUpdate.ps1` (scratch) | **17/17** | manifest → compare → download → verify → swap → rollback |
| Mods matrix | scratch harness over `zip_archive`/`mods` | **18/18** | good/bad zips, lifecycle, persistence |
| Release workflow | `powershell -NoProfile -ExecutionPolicy Bypass -File dist/Test-ReleaseWorkflow.ps1` | **21/21** | tag gate, manifest, asset names, `--verify-tag`, latest, gitignore |
| Manifest consumed | `powershell -NoProfile -ExecutionPolicy Bypass -File dist/Test-ManifestConsumed.ps1` | **6/6** | manifest served over HTTP and read by the **real** `Get-ShieldLauncherRelease` |
| YAML sanity | `bun -e 'Bun.YAML.parse(await Bun.file(".github/workflows/release.yml").text())'` | parses | trigger, permissions, step names, no tabs |

`dist/` is gitignored scratch space at the project root (not inside the repo). The harnesses there are
throwaway but reproducible; they call the real `install.ps1` functions through
`tests/Import-InstallScript.ps1` rather than copies of the logic.

The launcher-update checks are no longer only in `dist/`: `Describe 'Shield launcher update'` in
`tests/install.Tests.ps1` runs them in the normal suite, offline — the release is a manifest and an
exe served on 127.0.0.1, and the launcher binary is a text file whose content stands for its version,
so no network, no real executable and no WebView2 are needed. `.github/workflows/tests.yml` runs `tests/Invoke-Tests.ps1`,
so they now execute with every build.

## Gotchas that cost time before — do not rediscover them

- **PowerShell splatting:** array splatting into a cmdlet fails with "A positional parameter cannot be
  found that accepts argument …". Use a hashtable (`@named`) or pass arguments explicitly.
- **`-Game` shadows `$game`** in `install.ps1` functions — renaming the parameter breaks callers.
- **`,@(...)`** is needed to keep a single-line log as an array.
- **No `python` or `actionlint`** on this machine; `bun` is available for YAML checks, and
  `powershell.exe` is Windows PowerShell 5.1. For PowerShell 7, the official portable build is
  extracted to `%TEMP%\pwsh7` (`pwsh.exe`) — that is what the CI-parity runs use, with Pester 5.7.1
  (the version CI pins).
- **`images/launcher.png` is a build input**, not just art: it is embedded, so changing it changes the
  exe and therefore its SHA-256 and the manifest.
- **A Release build rewrites tracked binaries** in `Latest-Release-Files`; commit them deliberately,
  because `package.ps1` packages that tree.

## What was *not* verified (be honest about it)

- The real WebView2 window inside the built exe: the page is reviewed in a browser preview host, and
  the native side by CLI. The window itself cannot be driven headlessly on this machine.
- A real Play session (no BO4 / Battle.net installed here).
- Live content sync (needs the real manifest and a game install).
- The release workflow's final `gh release create` step: it cannot run without publishing, which is
  the user's decision. Its flags were verified against gh 2.105 locally, and the tag gate and manifest
  generation were exercised for real.
