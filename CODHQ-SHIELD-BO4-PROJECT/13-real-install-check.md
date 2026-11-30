# 13 — Real install check: `v1.1.4-codhq.2` through the GUI

This is the run to do once on a machine with Black Ops 4 installed. It exercises the product the way
a player uses it — the setup utility's own **Update** and **Auto-update** paths — and nothing else.
Every value below is the live release as published on 2026-11-29; re-check the manifest before the
run (step 0.4) in case a newer tag exists by the time you read this.

| Thing | Value to expect |
|---|---|
| Release tag | `v1.1.4-codhq.2` |
| `Shield_Launcher.exe` | 747,520 bytes, `sha256:2f229684f1ffdbafb419cccd7c4b2efcb65c20618f2b08e8321446d6666592c2` |
| Asset URL | `https://github.com/LarkTheStar/codhq-shield-launcher/releases/download/v1.1.4-codhq.2/Shield_Launcher.exe` |
| Manifest | `https://github.com/LarkTheStar/codhq-shield-launcher/releases/latest/download/launcher-manifest.json` |
| Manifest contents | `version 1.1.4-codhq.2`, `minimum 1.1.4`, the sha256 above |
| Version the exe prints | `codhq v1.1.4-codhq.2` |
| Previous release | `v1.1.4-codhq.1`, prints `codhq 1.1.4-codhq.1` (no `v`; older format) |
| Installer label | `Update Project BO4 (Shield)` / `Install Project BO4 (Shield)` |
| Auto-update button | `Auto-update: off` / `Auto-update: on` (Games page header) |
| Content sync | Shield's launcher downloads the client, support mod and Target Range (about 2.2 GB) |

## 0. Before anything

1. **Close Black Ops 4 and Shield's launcher.** The update refuses while `Shield_Launcher` runs
   ("Shield Launcher is running. Close it, then update again."). Check in Task Manager or:
   `Get-Process Shield_Launcher, BlackOps4 -ErrorAction SilentlyContinue`
2. **Know your game folder** (the one holding `BlackOps4.exe`, e.g.
   `C:\Program Files (x86)\Call of Duty Black Ops 4`). Set it once in every shell below:
   ```powershell
   $Game = 'C:\Program Files (x86)\Call of Duty Black Ops 4'   # your folder
   $Exe  = Join-Path $Game 'project-bo4\launcher\Shield_Launcher.exe'
   ```
3. **Record the starting state** (paste the output into the results table at the end):
   ```powershell
   $out = Join-Path $env:TEMP 'codhq-version.txt'
   Start-Process -FilePath $Exe -ArgumentList '--version' -WindowStyle Hidden -Wait -RedirectStandardOutput $out
   'version:  ' + (Get-Content -LiteralPath $out -TotalCount 1)
   'sha256:   ' + (Get-FileHash -LiteralPath $Exe -Algorithm SHA256).Hash.ToLower()
   'size:     ' + (Get-Item -LiteralPath $Exe).Length
   'previous: ' + (Test-Path -LiteralPath ($Exe + '.previous'))
   'auto-update setting: ' + ((Get-Content -LiteralPath "$env:LOCALAPPDATA\CallOfDutyHQ-SetupUtility\settings.json" -Raw | ConvertFrom-Json).AutoUpdateClients)
   Get-Content -LiteralPath (Join-Path $Game 'project-bo4\launcher\content-sync.log') -TotalCount 3 -ErrorAction SilentlyContinue
   ```
   `auto-update setting: False` is the shipped default and what Scenario A needs.
4. **Confirm the live manifest** (the installer reads this URL; if it names a newer tag, that tag is
   what the run will install — note it and use its hash instead):
   ```powershell
   Invoke-RestMethod 'https://github.com/LarkTheStar/codhq-shield-launcher/releases/latest/download/launcher-manifest.json' | Format-List
   ```
5. **Prime the test** if the game already runs `codhq.2` (nothing would be offered otherwise). Keep a
   copy first; this is the installer's own previously published asset:
   ```powershell
   $out = Join-Path $env:TEMP 'codhq-version.txt'
   Copy-Item -LiteralPath $Exe -Destination ($Exe + '.before-test') -Force
   Invoke-WebRequest -UseBasicParsing `
     -Uri 'https://github.com/LarkTheStar/codhq-shield-launcher/releases/download/v1.1.4-codhq.1/Shield_Launcher.exe' `
     -OutFile $Exe
   Start-Process -FilePath $Exe -ArgumentList '--version' -WindowStyle Hidden -Wait -RedirectStandardOutput $out
   Get-Content -LiteralPath $out -TotalCount 1      # expect: codhq 1.1.4-codhq.1
   ```

## Scenario A — Auto-update **off**, manual Update (run this first)

This is the default every player has. It proves the badge, the binary swap, the `.previous` backup
and the content sync in one pass.

1. Start the setup utility (`install.ps1`). If Windows blocks the script, start it with
   `powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1`.
2. Open **Games** and find the **Black Ops 4 (2018)** card.
   - The pill at the top right should read **`Update available`**.
   - The client line should read **`Project BO4 (Shield): installed, update available`**.
   - If the pill does not appear, press **`Check all for updates`** once and look again. Record what
     it said either way (this is the one step most likely to differ from the expectation).
3. Confirm the header button reads **`Auto-update: off`**. If it says `Auto-update: on`, click it once.
4. Click **`Update Project BO4 (Shield)`**.
5. Watch the activity log at the bottom. You should see, in this order (wording is exact; numbers
   may differ):
   ```
   Downloading Shield Launcher 1.1.4-codhq.2 (the setup utility owns the launcher, so its own updater stays off) ...
   Download complete: 0.7 MB
   Shield Launcher 1.1.4-codhq.2 is installed.
   Shield's launcher is downloading the client, the support mod and Target Range (about 2.2 GB) ...
   Shield's files are downloaded and checked by its launcher.
   ```
   then one of the game-exe lines:
   - `Put the BlackOps4.exe Shield's client loads in place. Yours is backed up; Remove puts it back.`
   - `BlackOps4.exe already is the build Shield's client loads.`
   - `Black Ops 4 is running, so its exe was left alone. ...` (means the game was open — close it and
     press Update again)
   - `Shield's game exe comes with its content (project-bo4\launcher\exe.zip); press Update once the
     launcher's download has finished ...`
6. When the run finishes, record the log lines (select the text and copy, or screenshot the panel —
   the GUI keeps no log file of its own).
7. Run the **after** block from section 0.3 again, and additionally:
   ```powershell
   (Get-FileHash -LiteralPath ($Exe + '.previous') -Algorithm SHA256).Hash.ToLower()
   Get-Content -LiteralPath (Join-Path $Game 'project-bo4\launcher\content-sync.log') -TotalCount 5
   ```
8. Click **`Refresh`** (or reopen the app) and confirm the card is no longer `Update available`
   and the client line is `installed, up to date`.

**Pass criteria for A:** version after = `codhq v1.1.4-codhq.2`; new sha256 = the manifest's;
`.previous` exists and holds the pre-run build; `content-sync.log` starts `launcher v1.1.4-codhq.2`;
the card clears; no `[WARN]` or `[ERROR]` in the log about the launcher, the hash or the sync.

## Scenario B — Auto-update **on**, page open and Play

This proves the automatic path: no Update button press.

1. Click **`Auto-update: off`** so it reads **`Auto-update: on`**. The log confirms:
   `[OK]   Automatic client updates on: checked when the Games page opens and before Play.`
2. Prime again if needed (section 0.5) so a newer build is actually available.
3. **Close and reopen the setup utility**, then open **Games**. Opening the page with Auto-update on
   checks and installs without any button press; expect in the log:
   ```
   Call of Duty: Black Ops 4 - Project BO4 (Shield): an update is available; installing it.
   ...the same download/install lines as A...
   Automatic update: checked 1 client(s), updated 1.
   ```
4. Alternative trigger (keeps the app open): after priming, with Auto-update on, press
   **`Play: Online`**. The utility runs the same update *before* starting the launcher, so the
   launcher window that opens is already `codhq.2`.
5. **Pass criteria for B:** the same after-state as A without pressing Update; the log's
   `Automatic update: checked 1 client(s), updated 1.`; the game reaches Shield's launcher and
   launches.

`Play: Offline` behaves identically — the mode only writes `demonware.ipv4 = 127.0.0.1` into
`project-bo4.json`; the update path in front of it is the same.

## Scenario C — fresh install (only if you have a spare game folder)

Proves the first-install path also ends on our binary, not the launcher the package carries.

1. Point the card at a clean BO4 folder (`Change folder`).
2. Press **`Install Project BO4 (Shield)`**. Expected: the package unpacks, then the utility notices
   the launcher it carries is older than the release and replaces it (the same
   `Downloading Shield Launcher 1.1.4-codhq.2 ...` / `... is installed.` lines), then the content
   sync and the game-exe step.
3. **Pass criteria for C:** after the install, section 0.3 shows `codhq v1.1.4-codhq.2` and the
   manifest's sha256; the content sync completed; `Play: Online` reaches Shield's launcher.

## After the update: content and game

The binary is only half of it; the launcher's own content updater is the other half and runs inside
the same Update/Auto-update action.

- `project-bo4\launcher\content-sync.log` — first line `launcher v1.1.4-codhq.2`, then
  `phase ...`, the manifest it used, and a summary line beginning `ok 1 ready ... download 0 ...`
  once everything is current.
- In Shield's launcher: the client files, the support mod and **Target Range** are present, and
  **Play Client** starts Black Ops 4. Record which you actually did.
- If the sync warns (`Shield's launcher did not finish its download: ...`), note the exact message
  and whether the launcher's own **Download all** finished it.

## What to record (copy this table into the state log when done)

| Field | Value |
|---|---|
| Date / Windows build | |
| Machine (CPU/GPU, disk free) | |
| Game folder | |
| Scenario run (A / B / C) | |
| Launcher version **before** | |
| Launcher sha256 **before** | |
| Pill before (`Update available`?) | |
| `Check all for updates` result | |
| Auto-update button state | |
| Log lines (paste the block) | |
| Launcher version **after** | |
| Launcher sha256 **after** | |
| Matches live manifest? | |
| `.previous` exists / hash | |
| `content-sync.log` first line | |
| Sync summary line (`ok 1 ready ...`) | |
| Content size / time taken | |
| Game-exe log line | |
| Client + support mod + Target Range present? | |
| Play Client reaches the game? | |
| Any warning/error text | |
| Screenshots (badge, log, launcher) | |

## If something fails

| Symptom | Meaning | What to do |
|---|---|---|
| `Shield Launcher is running. Close it, then update again.` | the launcher was open | close it, press Update again — the utility does not kill it on purpose |
| No `Update available` pill and the version is already `codhq.2` | nothing newer is published | prime with `codhq.1` (section 0.5) or wait for the next tag |
| `The downloaded launcher does not match its SHA-256 (...) so it was not installed.` | the asset and manifest disagree (a release bug) | record both hashes and stop; report it, do not hand-edit the exe |
| `Shield Launcher ... older than the minimum ... and no update could be downloaded.` | the manifest was unreachable but the utility requires a newer build | check the manifest URL in a browser, then retry Update |
| `Could not check for our launcher build (...)` | manifest fetch failed | the packaged launcher stays in place; press Update when the network is back |
| Update installed but Play fails | content, not the binary | open Shield's launcher, press **Download all**, then Play Client |
| Bad new build | rollback is a file copy | copy `Shield_Launcher.exe.previous` over `Shield_Launcher.exe` (the utility also keeps it on purpose) |

## What this run does and does not prove

Already proven before this run, on this checkout:

- The release, its manifest and asset hash: live, downloaded and executed (`codhq v1.1.4-codhq.2`).
- The installer's own functions upgrading a real `codhq.1` exe to the published `codhq.2`, with
  `.previous`, hash verification and no update offered afterwards — 14/14, `dist/Check-LiveRelease.ps1`.
- The whole offline suite in both shells — 285/285, CI run `46309486472` on `main`.
- The BO4 setup panel in the real GUI — 59/59, `dist/Check-Bo4Panel.ps1`.

Only this run can prove: the GUI's Update/Auto-update buttons and badges on a real install, the
2.2 GB content sync against upstream's `content` tag, Shield's launcher window (WebView2) on this
machine, and Play Client reaching the game. Those are exactly the rows to fill in above.
