# 08 — Maintenance playbooks

Routine jobs, in the order they are usually needed.

## Publish a new launcher build

1. Change the code; build Release x64 locally and run the installer suite (258) plus any harness the
   change touches.
2. Bump `CODHQ_VERSION` in `source/launcher/version.hpp` to the next `-codhq.<n>` (or the new upstream
   version with `-codhq.1`). `LAUNCHER_VERSION` only changes when upstream's base version changes.
3. Commit, push `main`, wait for the Build run to be green.
4. `git tag v<CODHQ_VERSION>` and `git push origin v<CODHQ_VERSION>`.
5. Watch **Release launcher**; confirm the manifest and asset (checklist in
   [07-release-pipeline.md](07-release-pipeline.md)).

Never reuse a tag. If a build is bad, publish the next number.

## Raise the minimum the installer accepts

Only when the setup utility genuinely needs a newer launcher (the manifest parse, a new CLI flag it
calls, a fixed contract):

1. Repository → Settings → Secrets and variables → Actions → Variables →
   `CODHQ_LAUNCHER_MINIMUM` = the new minimum.
2. Change the catalogue entry in `install.ps1`: `-LauncherMinimum '<same value>'`.
3. Ship the setup utility and the launcher release together. A version below the minimum is installed
   even with Auto-update off, so both sides must agree.

## Follow upstream (weekly, automatic)

`.github/workflows/sync-upstream.yml` runs Mondays 05:00 UTC or on `workflow_dispatch`:

1. fetch `NotNierPea/shield-launcher main`,
2. if behind, branch `sync/upstream-YYYYMMDD` and `git merge upstream/main -X ours`,
3. build Release x64 and package (`tools/package.ps1`), which is the gate,
4. only then push the branch and open a PR labelled `upstream-sync`.

The label exists on the repository and auto-merge is enabled, so the PR can be merged once green.

After a merge, **port new upstream text by hand** into `ui/index.html`, `ui/style.css`, `ui/app.js`
(the `-X ours` keeps our page wholesale, so upstream's new strings never arrive by themselves).
`docs/shield-fork/inventory.md` has the message map; a new `type` needs a native branch, a page
handler, and — if the installer cares — a log line.

If the merge conflicts outside the page, resolve it normally: native code from upstream usually wins
unless it touches one of our contracts (`--version`, `content-sync.log`, `launcher_update = 0`,
the mods paths).

## Keep content working

Content (client dll, support mod, Target Range) is updated by the launcher's own updater against
upstream's `content` release, driven by `content-url.txt` (written by the installer, default
`https://github.com/NotNierPea/shield-launcher/releases/download/content/manifest.json`). Nothing to
do per release — this keeps working even if our binary is a version behind, and `download > 0` still
makes the installer show an update.

## Change the UI

`ui/*` are compiled in as RCDATA, so a UI change requires a rebuild and a new release. To review
without building: open `ui/index.html` in a browser — `previewHost` in `app.js` fakes every native
answer, so the whole page is exercisable.

## Update the documentation

Two places, deliberately:

- `docs/shield-fork/` in the repository — the user-facing summary (inventory, patch list, triage,
  release notes). Committed with the code.
- `CODHQ-SHIELD-BO4-PROJECT/` (this folder) — the detailed record, decisions and state log. Update it
  whenever a contract changes, a release is published, or a decision supersedes an earlier one.

## Recover from a bad release

1. Unpublish the release (or mark it not-latest) so `releases/latest` stops pointing at it — the
   installer then sees the previous release as latest again and simply does not offer the bad one.
2. Fix, bump `-codhq.<n>`, tag, publish.
3. Users who already installed the bad build: `Shield_Launcher.exe.previous` is still beside the exe
   (the installer keeps one backup), so a manual rollback is a file copy — but the clean path is a
   higher version number, because the installer only moves forward.

## Verify a build without publishing

```bash
tools/premake5 vs2022
msbuild build/Shield_launcher.sln /p:Configuration=Release /p:Platform=x64
tools/make-launcher-manifest.ps1 -Tag v1.1.4-codhq.2 -Repository LarkTheStar/codhq-shield-launcher
./Shield_Launcher.exe --version          # codhq v1.1.4-codhq.2
./Shield_Launcher.exe --check            # writes project-bo4/launcher/content-sync.log
```

Then serve the manifest + exe locally and point the installer at it:
`$env:CODHQ_SHIELD_LAUNCHER_MANIFEST = 'http://127.0.0.1:8799/launcher-manifest.json'`. That is how
the 17-check installer-update harness exercises the real code path without touching GitHub.

## Housekeeping

- `build/` and `launcher-manifest.json` are gitignored; the tracked binaries under
  `Latest-Release-Files/` are build outputs that `package.ps1` needs — commit them deliberately.
- `dist/` at the project root is scratch space for harnesses and screenshots. It is not part of the
  repository; keep it out of commits.
