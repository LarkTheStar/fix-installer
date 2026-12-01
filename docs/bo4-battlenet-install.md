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
| 2. Battle.net installed | Finds `Battle.net.exe` in its usual folders and wherever Windows records it (the uninstall entry and Battle.net's own key), so an install on another drive counts. A leftover key without the executable does not. | **Install Battle.net** downloads Battle.net's own setup (`https://downloader.battle.net/download/getInstallerForGame?os=win&gameProgram=BATTLENET_APP&version=Live`, which answers with `Battle.net-Setup.exe` itself, about 4.7 MB) and runs it - a browser only saves that file, it never runs it, which left the panel waiting on a file nobody had started. Only a file with a valid Blizzard signature is run; a copy already in Downloads is used instead when there is one, and if the download fails the download page is opened and its setup started from here as soon as it lands. Then it watches for up to 15 minutes for that setup to put Battle.net on the PC and starts the `Battle.net.exe` it found, wherever it was installed. The watch is a timer, not a wait: the window keeps painting and taking clicks, the row reads `Waiting` with no button, and the panel refreshes itself when it ends |
| 3. Battle.net updated and signed in | Asks Battle.net's Agent whether it is running, with the token Battle.net writes into its own log (`Agent.<build>\Logs\Agent-*.log`, a new one per run), trying the newest few so a token from an earlier run cannot make a signed-in client read as signed out. A running Agent is not a sign-in - it answers with its own token before anyone logs in - so the sign-in itself is read from the client's log (`%LOCALAPPDATA%\Battle.net\Logs\battle.net-*.log`): `Get-BattleNetClientLoginState` takes the last of `[BNLogin] ... Logged into Battle.net successfully` (signed in) and the log-in page coming up (`UAuth: browser state changed: Login`, `begin loading: .../login/...`), so a client left on the log-in screen reads `To do`, not `Done`. Running without that confirmation says so instead of claiming either. While the panel is open the row asks by itself every four seconds, so signing in turns it `Done` without pressing anything; the panel then closes and shows itself again, as a finished wait does. | **Open Battle.net**, **Check again** |
| 4. Where the game goes | The folder Battle.net installs into, and the language Battle.net installs in (English (US) by default; the twelve languages Battle.net serves this game in can be picked). | **Choose folder**, language list |
| 5. Start the install | Asks Battle.net where its own record has the game (`GET /game/viper`) first, and refuses twice: a record pointing at a folder that still holds a stopped attempt's files is what makes the client show `Update` and ignore a new install, so it is sent to Uninstall that game in Battle.net instead of queueing into a 0% download; a game Battle.net already has installed elsewhere is pointed at with **Change folder** instead of a second copy. Both refusals are thrown as a `New-BlockedError`, so `Run-Action` shows the sentence in one message box (`Show-ActionErrorPopup`) and writes the same line to the log instead of the `ACTION FAILED` stack trace; anything unexpected still gets the full block. Then it queues the game in Battle.net and follows the progress: while it downloads, the row reads `Waiting` with the percentage in its text, and it turns `Done` by itself when Battle.net has finished, which is also when the client is offered - closing the panel does not lose that offer: a download that finishes with no panel open is asked about the next time `Set up Black Ops 4` is opened, before the panel is shown. | **Install Black Ops 4** |
| 6. Project BO4 client | Shield's files, on top of the finished game. The row stays `Waiting` with no button while Battle.net is still downloading, even though the game's own exe is already in the folder (Battle.net writes it early); it is asked by itself once step 5 has finished downloading (the same question this button asks), and a `no` leaves the button there. The install itself asks Battle.net's own record (`GET /game/viper`, then `GET /install/viper` for how far the download got) before it touches the folder: a download still running is refused as a `New-BlockedError` with its percentage and `nothing was changed`, whichever button or card starts it, and a Battle.net that cannot be asked (closed, signed out, no record of the product) means no download is running, so the folder decides. | **Install Project BO4 (Shield)** |

The setup is fetched and started by the utility (`Save-BattleNetSetup`, `Start-BattleNetSetup`),
never downloaded by silent proxy: `Resolve-BattleNetSetup` prefers a `Battle.net-Setup.exe`
written in the last half hour in the user's Downloads folder (a browser download is skipped
while its `.crdownload`/`.part` companion is still there, and anything under a megabyte is a
stub), otherwise it downloads the installer to `%TEMP%\codhq-battle-net`. Either file is run
only when `Get-AuthenticodeSignature` says `Valid` with Blizzard in the signer, so a truncated
download or a page saved as `.exe` is never executed. While the wait runs, a setup that turns
up in Downloads later is started once by the wait itself (`SetupPath` remembers it), and a
setup that is already running is never started a second time.

While step 2 waits, `Set up Black Ops 4` stays usable: the row reads `Waiting` and has no
Install button, so a second watch cannot be started. The log says when the watch began and,
once a minute, that it is still going; the panel closes and shows itself again the moment
Battle.net is found and its setup has closed, so the sign-in in step 3 is next. If nothing
is installed within 15 minutes the watch ends with `Battle.net is not installed yet ...`,
step 2 goes back to `To do`, and **Install Battle.net** picks it up straight away if it is
there by then. Battle.net that is already open is never started a second time.

The game download in step 5 is followed the same way, because it lasts hours: the watch is
a `DispatcherTimer` whose tick only *starts* the next progress request and reads the one
that has already answered (`Start-BattleNetProgressPoll` / `Complete-BattleNetProgressPoll`,
built on `HttpWebRequest.BeginGetResponse`), so no tick waits for the Agent. The percentage
is written straight into step 5's text as it moves, and the row has no button while it
runs, so the same download cannot be queued twice. A tick that returns nothing is normal (the
answer is still on its way): the watch keeps the request and looks again next time, and an
Agent that never answers is aborted at that request's own deadline and counted as a failed
poll. Five failed polls in a row, or `401`/`403`/`404` (Battle.net took the install over),
end the watch with the install handed to Battle.net - the download itself keeps going
there. When it finishes, or when the watch runs out (6 hours), the panel shows itself again
with what is true by then: `Done` in step 5, or step 5 back at `To do` for a download that
is still going. A finished download also sets `$global:Bo4SetupOfferClient`, and the panel's
loop answers it: `Request-Bo4ClientInstall` asks "... is downloaded. Install Project BO4
(Shield) now?" - the same question step 6's button asks, with the same backup of your
`BlackOps4.exe` and `LPC` - and a `no` installs nothing and leaves the button there. The
question is asked from the loop, never from the watch's tick, so a dialog can never open
inside a timer callback. The activity log keeps a line every 10% and one every five
minutes, so a download that is slow is visibly alive.

Step 3 is checked the same way, and just as non-blocking: while the panel is open and the row
still says `To do`, a timer asks the Agent (`GET /agent`) with one candidate token per tick
(`Start-Bo4SignInWatch`, `Update-Bo4SignInWatch`). A refused token moves to the next one; when
every one is refused the Agent's own files are read again ten seconds later, and a run of
failed requests makes it look for an Agent Battle.net restarted on another port. An Agent
that answers is not a sign-in - it answers before anyone logs in - so the watch also reads
the client's log (`Get-BattleNetClientLoginState`) and keeps waiting while the client is still
on its log-in screen; only a logged-in client ends it. Then the log says the session is live
and the panel shows itself again with the row `Done` - the refresh a finished wait uses.
`Check again` is still there for a one-press check.

A one-press check is quick even on a client that has just been started: the Agent's own token
is tried first (two seconds, then it is read from Battle.net's files instead of waited for),
the other candidate tokens are only read when that one is refused with a `401`/`403`, and a
timeout means the Agent is not answering yet, so no further token is tried. That is what used
to hold the panel for 10-15 seconds right after Battle.net was installed and started.

**Battle.net not working?** in the panel runs the recovery the guide gives for its own
tool: close Battle.net, delete the files in
`C:\ProgramData\Battle.net\Agent\Agent.XXXX\Logs`, start Battle.net again.

## The installer address

**Install Battle.net** uses Battle.net's own download endpoint,
`https://downloader.battle.net/download/getInstallerForGame?os=win&gameProgram=BATTLENET_APP&version=Live`
(`Get-BattleNetInstallerUrl`). It answers with a `302` to the current live installer
(`/download/installer/win/<version>/Battle.net-Setup.exe`, served as
`application/x-msdos-program`). `Save-BattleNetSetup` downloads that file itself and
`Start-BattleNetSetup` runs it, instead of leaving a browser to save it: a browser only
saves an installer, and the panel then waited for a setup nobody had started. Nothing in the
address depends on a country, a language or an account, and `version=Live` is the channel
Battle.net keeps current, so everyone gets the latest Battle.net; the setup asks for the
language itself. The older page (`https://download.battle.net/en-us/?platform=windows`) still
works and is only the fallback, opened when the download cannot happen here.

## How the install works

Battle.net's Agent is a local HTTP service on `127.0.0.1` that its Install button talks
to. The protocol is documented on [wowdev.wiki](https://wowdev.wiki/Agent); the utility
sends the same requests a Battle.net install does, using PowerShell only, so no
third-party executable is shipped or run:

1. `GET /game/viper` - where Battle.net's own record has the game (`install_dir`), whether
   it is `installed`, and `download_complete`. A record whose folder still has files and
   that is not an installed game is a stopped attempt: Battle.net shows it as Update and
   would ignore a new install, so the utility refuses here and says to Uninstall the game
   in Battle.net first. A folder the record names that is gone does not block anything.
2. `GET /agent` - the session token (`authorization`) and the region. That request itself
   needs the token, which Battle.net writes into its own logs: the newest completion of
   `Agent.dat` and of every `Agent-*.log` (in `Agent\Logs` and inside `Agent.<build>\Logs`,
   where a current client keeps the live one) is read for it, and the newest few are tried,
   because each run of Battle.net makes a new token and an old one is refused with a `401`.
3. `POST /install` - `uid: viper`, `instructions_patch_url` for
   `<region>.patch.battle.net:1119/viper`, `instructions_product: NGDP`,
   `monitor_pid`, `priority.insert_at_head`.
4. `POST /install/viper` - `finalized`, `game_dir`, `language: ["<locale>"]`,
   `selected_locale: <locale>`, `selected_asset_locale: <locale>`, `shortcut: all`
   (`<locale>` is `enUS` until another language is picked in the panel).
5. `POST /update/viper` - starts the download.
6. `GET /install/viper` once a second - `progress`, `download_current`/`download_total`,
   `download_rate`, `estimated_time_in_sec`, `paused`, `playable`, `download_complete`,
   shown as one line in step 5's own text and in the log: `Install progress: 4.7% (6.61 GB
   of 141.6 GB - 3.93 MB/s - 9h 47m left)`. That log line is rewritten in place on every
   tick, so an hours-long download does not fill the transcript with a line a second. The
   request is started and read on a later tick (`HttpWebRequest.BeginGetResponse`), so a
   slow Agent never holds the window.

   A download Battle.net is already running - queued by an earlier run of this utility, or
   in Battle.net itself - is picked up when the panel opens: `/game/viper` says the product
   is still on its way (not installed, not complete) and `/install/viper` that data is on
   disk, and only then does the same watch take it over, so step 5 shows the live line
   without an Install press. A product that was merely queued (0% and no bytes) is left to
   the Install button, so a dead queue cannot make the row look busy for ever, and a
   product Battle.net has no record of (`404`) leaves the row exactly as it was. Nothing is
   queued, paused or changed by the check, and both requests use the same
   start-now/read-later pair as the watch. While a download is followed, step 5 reads
   `Waiting` even if Battle.net has already written the game's own exe into the folder,
   because Battle.net writes that early and keeps downloading the rest.

   That wording is the reference tool's: `BNetInstaller/download-update-repair BO4.bat` is
   one line, `bnetinstaller.exe --prod viper --lang enus --dir "C:\Games\"`, and the exe
   prints `Install progress: N%` from this same `progress` field once a second. The
   percentage here carries a decimal because a whole percent of a 152 GB download is
   several minutes apart, which is what made the old row look stuck.

Battle.net's Agent and CDN download the game. The utility never downloads a game file,
and closing its window does not stop the install: pausing and resuming happen in
Battle.net. When Battle.net takes the install over (the Agent answers `401`/`403`), that
counts as done, not as a failure.

The same language is used in all three fields and is written to Battle.net's launch
options for the product (`HKCU\Software\Blizzard Entertainment\Battle.net\Launch
Options\VIPR`, `LOCALE` and `LOCALE_AUDIO`). It is `enUS` (English (US)) until the player
picks another language in step 4.

## Shield's own download and the client's bot names

Once the game is installed, Shield's launcher downloads the client, the support mod and
Target Range (about 2.2 GB) without its window. That download is followed the way Battle.net's
is: the installer reads the `phase` and `total` lines the launcher writes to
`project-bo4\launcher\content-sync.log`, measures the parts already in
`project-bo4\temp\launcher_dl` (so a download resumed after a restart starts at what is there,
not at 0), and keeps one activity-log line that is rewritten as it moves:
`Shield: downloading 1.34 GB of 2.20 GB (61%) - 9.6 MB/s - 2 minute(s) left`, then
`Shield: installing 61 file(s) ...`, then the launcher's own OK line. The window's progress
bar follows the same percentage; a console run prints every tenth of the way. The rate is
measured over the last few seconds, so an idle or resumed download never shows a made-up
speed or time left.

The install and every update also write `project-bo4\bots.txt`, the file the client itself
reads (`[ BOTS ]: Loaded %zu custom bot name(s) from ...`): 174 names, one per line, every
spelling different. The client hands the names out in file order and starts over at the end —
its log gives Lark_Star to the ninth bot out of the eight-name file earlier builds wrote — so
the pool is built past the biggest lobby the client can hold. That ceiling comes from Shield's
own options: `shield_com_clients` runs up to 126 clients (`shield-support-mod`,
`Lua/Frontend Side/Shield Options/ShieldOptions.lua`: "the engine has a team for 126 players at
most", `highValue = 126`), so a packed lobby holds 125 bots beside the host. The custom-game
screen asks the engine for 12 clients (`DirectorPregame.lua`, `setlobbymaxclients 12`), a
locked zombies lobby is 4 (`ZombiesLobbySettings.lua`) and Blackout has no bots at all
(Shield's FAQ), so 125 is the number the list has to beat. It is Lark_Star, Muhi, Rafie,
Sharko, Slomo, xib, melly and Arya, then the client's own Not, NierPea, ATE47, Wanted, Divity
and RealD4rk9 with the handles its repos are built by (bodnjenie14, renzopereyra115,
packetverse, Praveshan0710), then 156 CodHQ callsigns in the same style, deduplicated without
regard to case so our own writing can never repeat one. The file is written only when it is
missing or still one of our own lists (a folder with the seven, eight or fourteen names an
older install wrote is refreshed), so a player's own names are never overwritten. Random bot skins and camos are not a file of ours: they are the client's
`lua.botsrandom` setting in `project-bo4.json` (Shield Settings > Misc, or the launcher's
**Random bot skins** switch under Client settings), which the install sets to 1 only when the
key is absent and never flips a 0 back on. The client reads only 1 as on (a 10 logs
`set shield_botsrandom 0`), so a value that is neither 0 nor 1 is put back to 1.

The setting only turns the mod's bot looks on. The rest is Shield's Support mod, and the build
its content release serves today (manifest `2026.11.25-0503`, `SupportGSC.gsic` 363,860 bytes,
sha256 `79f9da80…`) is older than the mod's 26 November fix: its
`SupportUtils\SupportHashes.txt` has no `bottakelook`, `botpicklook` or
`assign_remaining_players`, the names of the code that gives a bot its look in the pre-game
draft. On that build a bot takes a random outfit when it spawns in a match, but the pre-game
lobby keeps drawing the same default character for every bot: the lobby preview has one character
to draw for bots until the match's draft hands each of them one, and that hand-over is the step
the fix changes. So in a match bots already looked different before the fix wherever
`lua.botsrandom` was 1; with the setting off (a value of 10, as the client's log showed) the mod's
spawn look never ran and every bot kept the default.

So the install and every update apply the fixed script build, pinned to upstream commit
`f6c271aad15e5706a34a015d39c01371dad732fb` (2026-11-26, the commit that added `BotPickLook`,
`BotTakeLook` and the `draft::assign_remaining_players` detour). The three files come from
`raw.githubusercontent.com/NotNierPea/shield-support-mod/f6c271a…` and are checked before the
first one replaces anything, so a failed or interrupted fetch leaves the install as it was:

| File | Size | SHA-256 |
| --- | --- | --- |
| `Scripts\SupportGSC.gsic` | 381,956 | `12898d330db27aa833ccfe5eb9a4569f4fb9a01456710181b8cc0f710307ca82` |
| `Scripts\SupportCSC.csic` | 39,320 | `90f356b4422c306ee4fdd07c38e9841e54d162b3afd23f0bbc498908866bb1e7` |
| `SupportUtils\SupportHashes.txt` | 69,861 | `b9ff3f48768fd19d71947f022a8b4b301252880cad1e477ef4f4e92604be8413` |

Shield's launcher checks every file inside that package against its content manifest on each
start. The manifest carries each file's size and CRC-32, so a replaced script shows up as
`Support mod - 2.7 MB to download`, the Play button turns into **DOWNLOAD FILES**, and pressing it
puts the published build back (that is what happens without the next paragraph). The launcher
takes its manifest from `project-bo4\launcher\content-url.txt`, and a local folder is a location
it supports, so the install keeps a copy of the live manifest in
`project-bo4\launcher\content-pinned\manifest.json` with only those three entries rewritten to the
sizes and CRC-32s of the files it just wrote, writes the live address beside it in
`source-url.txt`, and points `content-url.txt` at the folder. Every other entry - including the
file that is not touched - stays exactly as published. CodHQ's own Update removes the copy
before it syncs, so new content still arrives, and writes it again after the pinned build is in
place; the launcher then reports `0 bytes to download, ready 1` with the bot-look build
installed.

The build that is displaced is copied first to
`project-bo4\internals\T8ShieldSupport\SupportUtils\codhq-backup` (its own `build.txt` records
what was there) with a `Restore.ps1` beside it, which puts the previous three files back and drops
the manifest copy (pointing the check back at the published manifest) in one command:

    powershell -NoProfile -ExecutionPolicy Bypass -File "D:\bo4_game_files\project-bo4\internals\T8ShieldSupport\SupportUtils\codhq-backup\Restore.ps1"

The mod's Lua, `Data`, `metadata.json` and support fastfile stay the content release's: the
newer build's `metadata.json` registers `Lua\Frontend\EmblemImport.luac`, which this content
release does not ship, and its Lua and characters belong to fastfiles compiled from the mod's
assets, so only the script build is swapped and the two are never mixed. The installer reads
the installed hash list (there is no version string) and says which build it found — `spawn`
for the old one, `lobby` once `bottakelook`, `botpicklook` and `assign_remaining_players` are
in it — so a later content release that carries the fix is reported as it is.

`BotTakeLook` is called from the mod's `draft::assign_remaining_players` detour, so the new code
acts when the match's draft assigns the players who have not picked, after the map has loaded. A
lobby that is closed while the map is still loading never reaches that step, and its preview
still draws one character on every bot; the fix shows in the characters the bots carry once the
draft has run, not in the lobby before it.

That lobby preview is client-side, and no script runs for it. The game's own
`CoD.PlayerRoleUtility.UpdatePositionDraftModels` (the frontend Lua that `DirectorPregame.lua`
calls) positions each lobby client's character model from the character that client has chosen,
the same lobby data `Engine["getcharacterindexforclientnum"]` exposes; a bot has chosen nothing
until the match's GSC gives it a role, which is why the mod's fix acts at the draft. The one
character every bot shows in the lobby is therefore the game's default, not a model the mod
picked. Showing each bot's own character there would take an upstream client-side change: the mod
can wrap `UpdatePositionDraftModels` (its `ZMForcedCharacter.lua` already does, to send the
player's own pick), but the per-client draft calls this Lua exposes are the read above and
`Engine["sendcharacterdraftselection"]`, which is a player's own pick, and the model is built
from lobby client data rather than from a list the frontend Lua fills. The workable design is a
lobby preview that agrees with the draft (one pick per bot, seeded for example by its name,
instead of a fresh roll in `BotPickLook`), which belongs in `shield-support-mod` and possibly the
client's lobby data, not in this installer.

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
- The reference material kept in the working folder (`BNetInstaller/` with
  `download-update-repair BO4.bat` and `bnetinstaller.exe`, `BNetInstaller.7z`, and the
  pre-update `BlackOps4.exe` archive) is ignored by Git. The batch and the tool's own
  strings were read to match its progress line; the utility neither runs nor ships any of
  it.
- The Agent API is Battle.net's own and is not an official, stable contract: an update
  that changes it fails with Battle.net's own message, and the guide's log reset is one
  click away.

## Tests

`tests/bo4-battlenet.Tests.ps1` (alongside `tests/install.Tests.ps1` in
`tests\Invoke-Tests.ps1`) runs the whole flow against a stand-in Agent on `127.0.0.1`:
the exact bodies (`viper`, the picked language in all three fields, `monitor_pid`), the token from
`/agent` and from `Agent.dat`/`Agent-*.log` - including one only a numbered `Agent.<build>\Logs`
holds, which is what a current client writes, and a session that only confirms with it - the port
from a listener and from a log, a client whose file is `Battle.net Launcher.exe`, Battle.net
taking the install over, an Agent error code, an occupied folder, Battle.net missing, the
card's greyed-out client, and the panel's step states. The setup download is covered without the network (`Invoke-ResumableDownload` mocked):
the newest complete `Battle.net-Setup.exe` is found (partials, stubs and old copies are not),
`Get-AuthenticodeSignature` must say `Valid` with Blizzard in the signer before anything runs,
an unsigned file is refused, and the wait starts a setup that lands in Downloads once. A
finished download keeps its client offer even when no panel was open, and opening the panel
asks before it is shown. Both watches are timed in the tests:
the call that starts one returns in well under two seconds while its state is still
`Waiting`/`Watching`, and a tick against an Agent that never answers still returns at once.
Nothing in the suite touches Battle.net or the registry.
