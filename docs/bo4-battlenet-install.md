# Black Ops 4 and Battle.net

Call of Duty: Black Ops 4 is not sold on Steam. Battle.net owns the install, and the
setup utility drives Battle.net's own Agent to queue it, so nobody has to download a
batch file, edit a path in it, or run a command-line tool.

This page is about installing the game. The client (Project BO4 / Shield) is covered by
`README.md` and `docs/testing.md`.

## What the card shows

- A folder that holds `BlackOps4.exe` is the game: **Change folder** if it is somewhere
  unusual, then **Install Project BO4 (Shield)**.
- A folder without it shows **Set up Black Ops 4** (the panel below), and Project BO4's
  install button stays greyed out: a client is never run into a folder the game is not
  in yet.
- Black Ops 4 is never looked for in Steam.

## The panel

**Set up Black Ops 4** is the install guide as six rows, each with its state (`Done`,
`To do`, `Waiting`) and its own action. It re-reads the state after every action, so a
step turns `Done` as soon as it is true.

| Step | What it does | Its button |
| --- | --- | --- |
| 1. Get the tool | Nothing to download: this utility is the tool. | - |
| 2. Battle.net installed | Finds `Battle.net.exe` in its usual folders and wherever Windows records it (the uninstall entry and Battle.net's own key), so an install on another drive counts. A leftover key without the executable does not. | **Install Battle.net** opens `https://download.battle.net/en-us/?platform=windows` |
| 3. Battle.net updated and signed in | Asks Battle.net's Agent for the session. | **Open Battle.net**, **Check again** |
| 4. Where the game goes | The folder Battle.net installs into, and the language Battle.net installs in (English (US) by default; the twelve languages Battle.net serves this game in can be picked). | **Choose folder**, language list |
| 5. Start the install | Queues the game in Battle.net and follows the progress. | **Install Black Ops 4** |
| 6. Project BO4 client | Shield's files, on top of the finished game. | **Install Project BO4 (Shield)** |

**Battle.net not working?** in the panel runs the recovery the guide gives for its own
tool: close Battle.net, delete the files in
`C:\ProgramData\Battle.net\Agent\Agent.XXXX\Logs`, start Battle.net again.

## How the install works

Battle.net's Agent is a local HTTP service on `127.0.0.1` that its Install button talks
to. The protocol is documented on [wowdev.wiki](https://wowdev.wiki/Agent); the utility
sends the same requests a Battle.net install does, using PowerShell only, so no
third-party executable is shipped or run:

1. `GET /agent` - the session token (`authorization`) and the region. When that fails,
   the newest `Agent.dat` and `Agent-*.log` are read for the same token, the way the
   guide's tool does it.
2. `POST /install` - `uid: viper`, `instructions_patch_url` for
   `<region>.patch.battle.net:1119/viper`, `instructions_product: NGDP`,
   `monitor_pid`, `priority.insert_at_head`.
3. `POST /install/viper` - `finalized`, `game_dir`, `language: ["<locale>"]`,
   `selected_locale: <locale>`, `selected_asset_locale: <locale>`, `shortcut: all`
   (`<locale>` is `enUS` until another language is picked in the panel).
4. `POST /update/viper` - starts the download.
5. `GET /install/viper` in a loop - `progress`, `playable`, `download_complete`, shown
   on the utility's own progress bar and in the log.

Battle.net's Agent and CDN download the game. The utility never downloads a game file,
and closing its window does not stop the install: pausing and resuming happen in
Battle.net. When Battle.net takes the install over (the Agent answers `401`/`403`), that
counts as done, not as a failure.

The same language is used in all three fields and is written to Battle.net's launch
options for the product (`HKCU\Software\Blizzard Entertainment\Battle.net\Launch
Options\VIPR`, `LOCALE` and `LOCALE_AUDIO`). It is `enUS` (English (US)) until the player
picks another language in step 4.

## The languages in step 4

The list is the game's own, taken from Battle.net's product config for `viper` (its
`display_locales`), not from the generic TACT locale table the guide prints. Battle.net
serves Black Ops 4 in exactly these twelve:

| Code | Language |
| --- | --- |
| `enUS` | English (US) |
| `zhTW` | Chinese (Traditional) |
| `frFR` | French |
| `deDE` | German |
| `itIT` | Italian |
| `jaJP` | Japanese |
| `koKR` | Korean |
| `plPL` | Polish |
| `ptBR` | Portuguese (Brazil) |
| `ruRU` | Russian |
| `esES` | Spanish (Spain) |
| `esMX` | Spanish (Latin America) |

English (UK) (`enGB`) is not one of them, so the panel never offers it. Battle.net also
serves English (Middle East) (`enSA`), but only by geolocation, so it is not something the
player picks. Codes are written the way Battle.net writes them, so the lowercase `enus`
the guide warns about is never offered, saved or sent.

## The compatible BlackOps4.exe (guide step 5)

The game update from 28 July 2026 replaced the executable the client can load. Shield's
content package carries `project-bo4/launcher/exe.zip` ("Black Ops 4 exe, Shield client
and LPC files"), but Shield's launcher only downloads it and never unpacks it, so the
guide still tells players to replace `BlackOps4.exe` by hand. **Install Project BO4** and
**Update** do it instead: `Install-ShieldGameExe` takes the `BlackOps4.exe` out of that
package after the content sync and copies it into the game folder atomically, skipping it
when the file already has the package's bytes, refusing a running game, a package without
the exe, or an entry under 1 MB. The player's own `BlackOps4.exe` and `LPC` are backed up
by `-Protect` first and **Remove** restores them. The
expected build is named in CB's `project-bo4.json` (114,558,448 bytes, SHA-1
`CA8452F8A1C3D3CB9F6970F3796D43B9A2A871BF`); **Check game exe** reports whether the file
on disk is that build, and Battle.net's Scan and Repair puts the game's own copy back.

No game executable is part of this repository or is downloaded by the setup utility
itself.

## What is not done

- No Battle.net account credentials are handled. Only the local session token the Agent
  already uses is read, in memory; it is never logged, saved, or written into a client
  record.
- No Battle.net binary, log, or game file is redistributed.
- The two reference archives kept in the working folder (`BNetInstaller.7z`, and the
  pre-update `BlackOps4.exe` archive) are ignored by Git and are not read by the
  utility.
- The Agent API is Battle.net's own and is not an official, stable contract: an update
  that changes it fails with Battle.net's own message, and the guide's log reset is one
  click away.

## Tests

`tests/bo4-battlenet.Tests.ps1` (alongside `tests/install.Tests.ps1` in
`tests\Invoke-Tests.ps1`) runs the whole flow against a stand-in Agent on `127.0.0.1`:
the exact bodies (`viper`, the picked language in all three fields, `monitor_pid`), the token from
`/agent` and from `Agent.dat`/logs, the port from a listener and from a log, progress
reaching the progress bar, Battle.net taking the install over, an Agent error code, an
occupied folder, Battle.net missing, the card's greyed-out client, and the panel's step
states. Nothing in the suite touches Battle.net or the registry.
