# 07 — Release pipeline and publishing

## The scheme

Tags are `v<CODHQ_VERSION>`, and `CODHQ_VERSION` must itself be `<upstream>-codhq.<n>`:

```
v1.1.4-codhq.1     first CodHQ release (upstream 1.1.4, our build 1)
v1.1.4-codhq.2     next build on the same upstream base
v1.1.5-codhq.1     after moving to upstream 1.1.5
```

This mirrors CB's `v1.1.4-cb.26`. The tag, `CODHQ_VERSION` and the manifest's `version` are three
views of one number; `release.yml` refuses to build unless the tag matches, and the manifest is
generated *from* `version.hpp`, so the two cannot drift.

### Version ordering (how "ours is newer" is decided)

`Compare-ClientVersion` orders by the upstream base first (its first three numbers), then by whose
build it is — a CodHQ build outranks every other build of the same base — and only then by the
counter:

- `1.1.4-codhq.1` **>** plain `1.1.4` → a normal install is offered ours as an update.
- `1.1.4-codhq.1` **>** `1.1.4-cb.26` and **>** `1.1.4.26` → a PC still on CB's launcher, whichever
  shape its version resource reports, is offered ours through Update / Auto-update. Before this
  rule it compared number by number and read CB's `.26` as newer, so such a PC was never offered
  ours; `v1.1.4-codhq.1` was already published and must not move, so the fix is in the comparison,
  not in the UI and not in a replacement tag.
- `1.1.5` **>** `1.1.4-codhq.1` → an upstream base we have not built is never replaced by ours, so
  nothing is downgraded.
- `1.1.4-codhq.1` vs `1.1.4-codhq.1` → equal, so a current install is left alone and cannot flap.
- **No version at all** — CB's launcher has no CLI to answer `--version` and no usable version
  resource. The exe's presence decides whether a launcher is installed, so this reads as an older
  build: `Available` is true and ours is offered, while `Required` stays false because nothing can be
  proved about it. Only a missing `Shield_Launcher.exe` is "not installed".

**Convention for the next tags:** continue our own counter on the same upstream — `v1.1.4-codhq.3`
after `v1.1.4-codhq.2`, and `v1.1.5-codhq.1` when the base moves. (This section first said to jump
above CB's counter to `codhq.27`; publishing `codhq.1` and then `codhq.2` settled it as our own
counter, and the tag does not mirror CB's.) A published tag is never moved: `v1.1.4-codhq.1`,
`v1.1.4-codhq.2` and their assets stay exactly as published.

## What `release.yml` does

Trigger: `push` of a tag matching `v*-codhq.*`. Permissions: `contents: write`. Runner:
`windows-2025-vs2026`. Concurrency group keyed by the tag, no cancel-in-progress (a release is never
aborted by a later push).

| # | Step | What it guarantees |
|---|---|---|
| 1 | Set Git to use LF | same as the build workflow |
| 2 | Check out files | full history, submodules (a no-op: deps are in-tree) |
| 3 | **Check the tag matches the launcher's version** | fails *before* the build if `v` + `CODHQ_VERSION` ≠ tag |
| 4 | Add msbuild to PATH | VS2026 image |
| 5 | Generate project files | `./generate.bat` → `build/Shield_launcher.slnx` |
| 6 | Restore NuGet packages | `msbuild /t:restore build/Shield_launcher.slnx` |
| 7 | Problem matching | readable build annotations |
| 8 | Build Release x64 | `build/bin/x64/Release/Shield_Launcher.exe` |
| 9 | Write `launcher-manifest.json` | `tools/make-launcher-manifest.ps1` |
| 10 | Attach the launcher and its manifest | `gh release create … --verify-tag --latest` |

It **never creates a tag**: `--verify-tag` aborts if the tag does not already exist, so the only way
to publish is to push a tag deliberately. It publishes exactly two assets — `Shield_Launcher.exe`
and `launcher-manifest.json` — and nothing else.

### The gate and the helper

The gate duplicates the version check so a mismatch costs seconds, not a build. The authoritative
logic is in `tools/make-launcher-manifest.ps1`:

```
-Tag v1.1.4-codhq.2 -Repository LarkTheStar/codhq-shield-launcher [-Minimum 1.1.4]
  -> reads CODHQ_VERSION from source/launcher/version.hpp
  -> rejects a version without a -codhq.<n> suffix
  -> rejects a tag that is not "v<version>"
  -> rejects a minimum that is not a version number
  -> rejects a missing exe ("Build Release x64 first.")
  -> writes { version, url, sha256, minimum } as ASCII JSON
```

`minimum` comes from `-Minimum`, else the environment variable `CODHQ_LAUNCHER_MINIMUM`, else
`1.1.4`. The workflow passes the variable through the **environment**, never as `-Minimum "…"`,
because an unset repository variable would otherwise become an empty argument (which `pwsh -File` may
drop, producing "Missing an argument for parameter 'Minimum'").

## The manifest

The live document, exactly as `releases/latest/download` serves it for `v1.1.4-codhq.2`
(2026-11-29):

```json
{
  "version": "1.1.4-codhq.2",
  "url": "https://github.com/LarkTheStar/codhq-shield-launcher/releases/download/v1.1.4-codhq.2/Shield_Launcher.exe",
  "sha256": "2f229684f1ffdbafb419cccd7c4b2efcb65c20618f2b08e8321446d6666592c2",
  "minimum": "1.1.4"
}
```

`install.ps1` reads it through
`https://github.com/LarkTheStar/codhq-shield-launcher/releases/latest/download/launcher-manifest.json`
(the `releases/latest` alias is why `--latest` matters). Fields and their use are in
[05-installer-integration.md](05-installer-integration.md). `notes` is accepted but unused.

## CI constraints that were checked against reality (2026-11-29)

| Constraint | Finding | Action |
|---|---|---|
| Runner label | `windows-2025-vs2026` is a real GitHub-hosted label (Windows Server 2025 + VS2026, gh 2.105 and NuGet 8 preinstalled) | none |
| `.slnx` generation | repo ships premake 5.0.0-beta8, whose `vs2026` action emits `build/Shield_launcher.slnx` — verified locally and in CI (`Generated build/Shield_launcher.slnx...`) | none |
| Submodules | none exist (`deps/` is committed), so `submodules: true` is a harmless no-op | none |
| Token permissions | `contents: write` at workflow level is required for `gh release create`; the repository's default token must also be read-write | repo set to *Read and write* workflow permissions |
| `gh` availability/flags | gh is preinstalled on the image; `--verify-tag`, `--latest`, `--repo`, `--title`, `--notes` all exist in 2.105 | added `--repo` for determinism |
| Asset naming | no spaces in either filename, so GitHub keeps `Shield_Launcher.exe` and `launcher-manifest.json` verbatim — matches the manifest URL and the installer | none |
| Empty `Minimum` | **would have failed** or silently mis-bound when the repo variable is unset | fixed: value comes from the environment, script falls back to `1.1.4` |
| CB's publish steps | guarded by `github.repository_owner == 'CBServers'`; skipped on our fork (verified in the CI run) | none |
| Workspace path | the image uses `D:\a\…`; the image notes a move to ReFS on 30 Nov 2026. All paths in the workflows are relative, so nothing assumes a drive | none (noted) |

Both fixes were re-verified: manifest `Minimum` paths (param beats variable, variable beats default,
empty variable → `1.1.4`), wrong tag → exit 1 with the expected message, harnesses 21/21 and 6/6,
YAML parses with 10 named steps and no tabs.

## Publishing a release — the exact steps

**Done on 2026-11-29:** release run `46292305676` published `v1.1.4-codhq.1`, and release run
`46309476446` (commit `f5bf49e`) published `v1.1.4-codhq.2`; both had all ten steps green. The
current release's checks are in the results table below. The commands stay here for the next
version.

```bash
cd shield-fork/codhq-shield-launcher
# bump CODHQ_VERSION in source/launcher/version.hpp, rebuild and commit first
git tag v1.1.4-codhq.3          # must equal CODHQ_VERSION in source/launcher/version.hpp
git push origin v1.1.4-codhq.3  # this is the publish action
```

Then watch **Actions → Release launcher**. A green run creates the release with both assets, marks it
latest, and `releases/latest/download/launcher-manifest.json` starts resolving.

Checks worth doing after the first release:

1. `curl -s https://github.com/LarkTheStar/codhq-shield-launcher/releases/latest/download/launcher-manifest.json`
   returns the four fields and the version you tagged.
2. The manifest's `sha256` equals the published asset's SHA-256.
3. `Shield_Launcher.exe --version` (downloaded asset) prints `codhq v1.1.4-codhq.2`.
4. A test install with Auto-update off shows the update but does not install it; with it on, the
   installer replaces the exe and keeps `Shield_Launcher.exe.previous`.

### Published releases — results

Current release, `v1.1.4-codhq.2` (published 2026-11-29 20:59:48Z, target `main`, not
draft/prerelease):

| Check | Result |
|---|---|
| Release state | `v1.1.4-codhq.2`, marked latest, target `main`, not draft/prerelease |
| Assets | `Shield_Launcher.exe` 747,520 B `sha256:2f229684f1ffdbafb419cccd7c4b2efcb65c20618f2b08e8321446d6666592c2`, `launcher-manifest.json` 259 B |
| `releases/latest/download/launcher-manifest.json` | HTTP 200 unauthenticated, four fields, version `1.1.4-codhq.2`, minimum `1.1.4` |
| `releases/latest` | redirects to the tag's release page |
| Downloaded exe vs manifest | hashes equal (`2f229684…`) |
| `--version` of the published exe | `codhq v1.1.4-codhq.2` |
| Live update state on that exe | `available=False required=False`, no error (correctly offers nothing) |
| `Install-ShieldLauncherBinary` against the live release | a real `v1.1.4-codhq.1` exe is offered `1.1.4-codhq.2`, backed up as `.previous`, replaced by the published asset (hash equal) and read back as `v1.1.4-codhq.2`; nothing is offered afterwards — `dist/Check-LiveRelease.ps1`, 14/14 |

The first release, `v1.1.4-codhq.1` (run `46292305676`), had the same shape with
`sha256:7c84c445…` and an exe that answered `1.1.4-codhq.1` — it predates the `--version` line
carrying the tag's `v`. It stays published at its own tag; `codhq.2` is newer and is what
`releases/latest` resolves to.

The CI exe is 747,520 bytes while the local VS2022 build is 739,328 — different compilers produce
different bytes, which is exactly why the manifest is generated inside the workflow.

## If something goes wrong

| Symptom | Cause | Fix |
|---|---|---|
| Gate step fails "does not match CODHQ_VERSION" | tag ≠ `version.hpp` | delete the tag (`git tag -d`, `git push --delete origin <tag>`), bump the version, retag |
| `generate project files` fails | premake action / VS image change | compare with `build.yml`, which uses the same steps |
| `gh release create` fails "release already exists" | rerunning for an existing tag | delete the release in the UI, or publish a new version |
| Manifest 404 | release not marked latest, or a draft | check `--latest` and the release state |
| Installer offers an update but keeps reinstalling | manifest `version` ≠ the exe's report | regenerate the manifest from the same build |

Do not "fix" a failed release by editing the tag's commit or force-pushing `main`; publish the next
`-codhq.<n>` instead.
