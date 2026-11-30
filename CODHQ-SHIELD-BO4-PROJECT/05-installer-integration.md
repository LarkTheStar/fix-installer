# 05 — Installer ↔ launcher integration

The setup utility (`install.ps1`, the product) installs the launcher binary, and since
`1.1.4-codhq.4` the launcher also offers its own update when it opens: it reads the same
`launcher-manifest.json`, shows **Update available — Update now / Later**, downloads to
`Shield_Launcher.exe.new`, refuses a SHA-256 mismatch, swaps the running exe to `.old` and restarts.
Upstream's self-updater stays disabled, so those two are the only paths that replace
`Shield_Launcher.exe`, and they never race: the prompt appears when the launcher is open, the
utility runs with it closed.

## The contract

| Piece | Where |
|---|---|
| Manifest URL | `https://github.com/LarkTheStar/codhq-shield-launcher/releases/latest/download/launcher-manifest.json` |
| Catalog entry | `New-CatalogClient -Id 'shield' … -LauncherManifest '<url>' -LauncherMinimum '1.1.4'` |
| Installed version | `Shield_Launcher.exe --version` → `codhq v1.1.4-codhq.2` |
| Install location | `<game>/project-bo4/launcher/Shield_Launcher.exe` (`Get-ShieldLauncherPath`) |
| Backup | `<same>.previous` |
| Override for testing | `$env:CODHQ_SHIELD_LAUNCHER_MANIFEST` (an address, or `none` to switch the check off) |

Manifest fields: `version` (compared with the installed exe), `url` (http(s) only), `sha256`
(required whenever `url` is present), `minimum` (oldest build the utility accepts). `notes` is
tolerated but unused.

## The functions (around `install.ps1` lines 4900–5020)

| Function | Behaviour |
|---|---|
| `Get-ShieldLauncherRelease` | Resolves the URL (`CODHQ_SHIELD_LAUNCHER_MANIFEST` → `Client.LauncherManifest` → the built-in default), rejects a non-http(s) address, fetches with a 30 s timeout and UA `CallOfDutyHQ-SetupUtility/1.1`, and validates: `version` present, `url` http(s), `sha256` 64 hex when `url` is set. Returns `Version/Url/Sha256/Minimum/Notes`, or `$null` for `none` |
| `Compare-ClientVersion` | Upstream base first, then whose build it is (a CodHQ build outranks CB's and an unlabelled one of the same base), then the counter: `1.1.4-codhq.2` > `1.1.4-cb.26` > `1.1.4`. Returns −1/0/1 |
| `Get-ShieldLauncherVersion` | Runs `<exe> --version` hidden with a 10 s timeout and reads one line (`^\s*codhq\s+(\S+)`); falls back to the exe's `VersionInfo.ProductVersion`. In sandbox mode it goes straight to the fallback |
| `Get-ShieldLauncherUpdateState` | Builds `Installed`, `Latest`, `Minimum`, `Known`, `Available`, `Required`, `Url`, `Sha256`, `Error`. The exe's presence decides whether a launcher is installed; `Known` says its version could be read. `Available` = a url exists and the installed version is unknown or `release.Version > installed`; `Required` = `Known` and `installed < minimum` |
| `Install-ShieldLauncherBinary` | Refuses while a `Shield_Launcher` process runs; downloads with progress to a temp file; verifies SHA-256; copies the current exe to `.previous`; replaces it; re-reads the version and rolls back if the new one reports lower; deletes the temp file in `finally` |

## Where they are used

- **`Update-GameClient`** (the `shield` branch): checks state → warns when `Required` → if
  `Available` or `Required`, installs the binary (and throws a clear message when it is required but
  no url is published) → then runs `Invoke-ShieldContentSync`. Binary first, content second, so the
  content updater always runs with the newest launcher.
- **`Get-GameClientUpdateCount`** (the `shield` branch): an update is pending when either the binary
  state says so **or** the headless `--check` reports `download > 0`. If the headless check throws but
  a binary update is pending, it still returns 1 (the binary alone is a valid reason to offer an
  update). This is what keeps "Project BO4 update available" honest now that `launcher_update` is
  always `0`.
- **`Invoke-ClientAutoUpdate`**: the Auto-update setting (off by default) decides whether the update
  runs without a prompt; the Update button runs the same path. Either way it ends in
  `Update-GameClient`.
- **`Invoke-ShieldContentSync` / `Set-ShieldContentManifest`**: write `content-url.txt` beside the
  launcher (default: upstream's `content/manifest.json`) unless a deliberate value is already there.
  Content updates are independent of the binary version.

## Failure behaviour (all intentional)

| Situation | Result |
|---|---|
| Offline / manifest 404 | `state.Error` set, a verbose note is logged, nothing blocks: the content check still runs and `download > 0` still offers an update |
| Installed < minimum, no url published | throws `Shield Launcher <v> is older than the minimum <m>, and no update could be downloaded. Get the newest setup utility.` |
| SHA-256 mismatch | refuses, deletes the temp file, leaves the old exe in place |
| Launcher running | refuses, asks the user to close it — never kills the process |
| New exe reports a lower version | restores `.previous` and reports it |
| Manifest version equals installed | no update offered (idempotent) |
| Manifest version lower than installed | no update offered (no downgrades) |

## Rules for changing this area

1. `version`, `url`, `sha256`, `minimum` are the contract — adding fields is fine, renaming is not,
   without changing both sides in one release.
2. Never install a binary whose version you have not read back from the file itself; the manifest can
   lie and the SHA check only proves the file matches the manifest.
3. Keep `.previous`; it is the only local rollback.
4. Never kill a running launcher.
5. Keep `download > 0` from the content check meaningful: it is the only signal that still works if the
   release manifest is unreachable.
6. `install.ps1` must stay pure ASCII with no BOM, and parse under Windows PowerShell 5.1.
7. After a change here, run the suite (258) and the update harness (17), which drives the real
   functions against a locally served release.
