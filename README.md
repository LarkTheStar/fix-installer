# Call of Duty MW4 Setup Utility

A small Windows GUI that installs the fix, manages language packs and repairs the
"Invalid game version" error for **Call of Duty HQ** (Steam app `1938090`).

Made for luatools. Everything runs locally — no telemetry, no accounts, no background
services.

![Overview, dark theme](docs/overview-dark.png)

## Install

Windows PowerShell (5.1 or newer, shipped with Windows 10 and 11):

```powershell
irm https://raw.githubusercontent.com/LarkTheStar/fix-installer/main/install.ps1 | iex
```

That downloads the utility, starts it as its own process and gives your terminal its
prompt back. The window stays open after the terminal is closed.

Prefer a file? Download `install.ps1` and run it:

```powershell
powershell -NoProfile -STA -ExecutionPolicy Bypass -File .\install.ps1
```

No installation, no leftovers: the script is the program.

Or use the exe: download `CodHQ-Setup.exe` from the
[Releases](https://github.com/LarkTheStar/fix-installer/releases) page (the
`app-v<version>` pre-releases) and double-click it. It is the same utility, with the
script embedded in a small launcher. It is not code-signed yet, so Windows may show
"Windows protected your PC" the first time: **More info** > **Run anyway**. How it is
built and what comes next: [docs/exe-plan.md](docs/exe-plan.md).

## What it does

| Page | Actions |
| --- | --- |
| **Overview** | Shows the detected game folder, installs the fix, opens languages, and a green **Play** card that launches `!start_sp26.bat` |
| **Fix Installer** | Installs or restores the fix, removes it again by putting back exactly the originals its backups recorded, then deletes `og files` |
| **Languages** | Installs a language pack, switches the active preset, removes a pack |
| **Downgrade Version** | Normal or Nuclear downgrade for "Invalid game version" |
| **Games** | The older Call of Duty games you own on Steam, with their community clients: install, update, remove, play every mode, check BO3/BO4 executables, enter your own CD key (see below) |

The game folder is detected from your Steam libraries. If detection fails, **Change
folder** lets you pick it by hand; the choice is saved and used for every action, and
the utility warns you if the folder does not look like Call of Duty HQ.

Light and dark themes, five accent colours, a reduce-motion switch, and the window
size, position and last page are remembered between sessions. The activity log can be
dragged taller by the bar above it, and **Save** writes the transcript with a
diagnostics header (version, Windows build, PowerShell version, whether it ran
elevated, Steam libraries, the folder in use) so a bug report is one file.

![Every page at a glance](docs/gallery.png)

![Overview, light theme](docs/overview-light.png)

## What it changes on your PC

| Location | Why |
| --- | --- |
| Your game folder | Replaced files are backed up to a timestamped `og files` folder first, together with a small record (`.codhq-fix-backup.json`) of which files were replaced and which the fix added. Removing the fix puts back exactly those originals and deletes exactly those added files, then deletes `og files` |
| `%TEMP%` | Downloads are staged there and cleaned up afterwards |
| `<Steam>\config\stplug-in\1938090.lua` | The downgrade replaces this Lua file with a version-locked copy. The old one is moved to a temporary backup and only deleted once the new Lua file and manifests are in place; if a download fails, it is put back |
| `<Steam>\depotcache` | The downgrade replaces **this game's** manifests with the version-locked ones. The old ones are kept in the same temporary backup and restored if a download fails. Any Steam file the manifest archive would overwrite is kept in that backup too, and put back if the extraction fails |
| `%LOCALAPPDATA%\CallOfDutyHQ-SetupUtility\settings.json` | Your saved folder, theme, accent and window state |
| `%LOCALAPPDATA%\CallOfDutyHQ-SetupUtility\worker.json`, `last-run.json` | Hand-off between the normal window and the administrator window during a downgrade; the first is removed when the run hands back, the second is how the normal window reports the result. Always written to the folder of the account that started the utility, even when the administrator is a different account |
| `%LOCALAPPDATA%\CallOfDutyHQ-SetupUtility\logs` | The log of an administrator downgrade run, saved automatically before that window closes (same folder rule as above) |
| Games: the game's folder | A client's files, a record of them (`.codhq-client-<id>.json`) and copies of any of your game files it replaced (`.codhq-backups\<id>\`). **Remove** puts the folder back exactly |
| Games: `%LOCALAPPDATA%\<client>` | Files some clients keep outside the game: `CallofDuty4MW`, `boiii`, `h1-mod`, `auroramod\iw7-mod`, `h2-mod`, and Plutonium's own `Plutonium` folder (its `config.json` gets the game paths; your login is kept) |
| Games: `HKCU\...\Activision\...` | Only when you enter your own CD key for CoD4: the value the game reads, backed up first to `%LOCALAPPDATA%\CallOfDutyHQ-SetupUtility\cdkey-backups` |

Nothing else is written outside those paths. `og files` is deleted only after its
originals have been put back: by **Remove fix** once every file is restored, and at
the start of a downgrade (see below). Every original is checked before anything is
changed, and if any file fails to restore, nothing is deleted. An install that fails
half way rolls its files back and removes its own partial backup, so a broken backup
can never be mistaken for the real originals later. Backups have no size limit.
Downloaded copies of the utility in `%TEMP%` (`codhq-setup-*.ps1`) are deleted when
the window closes; any left by a crash are removed a day later.

Removing the fix also deletes the folders the fix created, once they are empty.

**Network access:** GitHub releases (fix archive, language packs and downgrade
manifests) and `ps.lua.tools` (only during the Nuclear downgrade, to install
BetterSteamTools). The Games page also uses CB Servers' public client repository (its
CDN `cdn-na.cbservers.xyz` / `cdn-eu.cbservers.dev` under `/updater/`, then GitHub
`CBServers/updater`), Plutonium's `cdn.plutonium.pw`, and the T6SP-Mod release on
GitHub, only when you install, update or check a client. Removing the fix needs no network, except for backups made by
versions from before the backup record existed: for those the fix archive is
downloaded once and compared file by file, so only files that are exactly the fix's
are deleted, each original is taken from the oldest backup that really holds one, and
anything else is left alone and listed in the log.

**Every download is checked.** Each file from this repository's releases has its
SHA-256 written into `install.ps1` (`Get-ReleaseAssetHash`); a download that does not
match is deleted and nothing is installed from it. A dropped connection is retried up
to four times, continuing from the bytes already received, so a multi-gigabyte
language pack does not start over. After replacing a release file, run
`tools\Get-ReleaseHashes.ps1` and paste its output into `Get-ReleaseAssetHash` in the
same commit; until then the utility refuses the new file.

**CodHQ BOIII is pinned the same way, and that pin has a tool.** The Black Ops III card
installs one published release of our own client, identified by the SHA-256 and size of
`codhq-boiii.zip` and by how many files its `boiii.json` lists. When the client's fork
publishes a new `v*` tag, run
`powershell -File .\tools\Update-BoiiiPin.ps1` and commit what it writes; pass `-Check`
to only compare the pin with the site, which is also what the daily
**CodHQ BOIII release check** workflow does, so a stale pin shows up there before it
reaches a user. The live release test then downloads the archive and verifies every
file, so a pin that was not updated fails the tests.

## Games

The **Games** page lists 17 older titles: Call of Duty (2003), United Offensive, Call
of Duty 2, CoD4, World at War, MW2, Black Ops, MW3, Black Ops II, Ghosts, Advanced
Warfare, Black Ops III, Infinite Warfare, Modern Warfare Remastered, MW2 Campaign
Remastered, Black Ops 4 and HorizonMW. It finds each game in your Steam libraries (or
the folder you pick)
and installs the community client that brings it back online:

| Clients | Games |
| --- | --- |
| 1.1 singleplayer and multiplayer files, then 1.1X on top of it (this project's release) | Call of Duty (2003) |
| 1.5 game files, United Offensive 1.5 over them, and its two server keys (this project's release and the client's own site) | United Offensive |
| Custom patch v2, then CoD2x on top of it (the patch's own ZIP and the CoD2x release) | Call of Duty 2 |
| Plutonium | World at War, Black Ops, Black Ops II (MP, Zombies), MW3 (MP) |
| IW4x, AlterWare | MW2 (MP; campaign and Spec Ops), MW3 (campaign, Spec Ops) |
| iw3x or CoD4x, IW3SP-Mod | CoD4 (MP; campaign) |
| T6SP-Mod | Black Ops II (campaign) |
| IW6x, S1x, IW7-Mod, H1-Mod, H2-Mod | Ghosts, AW, IW, MWR, MW2 Campaign Remastered |
| CodHQ BOIII (our own build; one ZIP from our site, pinned by its SHA-256 and verified file by file after install) | Black Ops III |
| Shield's official launcher | Black Ops 4 (Project BO4: online or offline) |
| HorizonMW's official launcher | HorizonMW (on Modern Warfare Remastered) |
| AuroraMod's H1-Mod release | MWR (as an alternative to CB's build) |

How it decides what to download comes from a file-by-file audit of the CB Servers
launcher's public client manifests (`docs/cb-launcher/`, re-run with
`tools\Invoke-CbManifestAudit.ps1`):

- a client file is downloaded only when the client project itself publishes it, and
  checked against its SHA-1 (or a pinned SHA-256);
- copies of a game's own files (executables, the Bink and Miles libraries, BO3/BO4
  executables) are never downloaded by this utility: your own are used, and where a
  client needs one under another name it is made from yours when it is the right build
  (the Black Ops III client itself can offer the official compatible executable, with
  your consent and a backup - see **Check game exe** below);
- a file added to a manifest after the audit is skipped until the catalogue is updated;
- Activision's game files are never downloaded: Shield's launcher fetches what
  Project BO4 needs itself, and Call of Duty (2003) 1.1 is the copy published in this
  project's own release, pinned by SHA-256 and installed exactly as it is;
- full game downloads, CB's copies of the BO3/BO4 executables and the CD keys built
  into the CB launcher are not used (`docs/cb-launcher/unavailable.md` explains why
  and what to do instead).

**Play** builds the exact command line the CB launcher uses for each mode and adds
your player name; it warns when your game build differs from the one the client was
installed against. **Check game exe** compares your own `BlackOps3.exe` /
`BlackOps4.exe` with the build its client expects; for Black Ops III that is the
executable released Sept 10, 2026 (PE checksum `0x6531394`). If yours does not match,
the client offers to download and install that executable, checked by SHA-1 and PE
checksum and keeping your file as `BlackOps3.exe.boiii_backup`; **Settings => Patches**
in the client does the same on demand, and declining leaves your own file untouched.
**CD key** shows your key masked,
backs it up, saves the key you type (from Steam: right-click the game > Manage > CD
Keys) and restores a backup; keys never appear in the activity log. Plutonium games
need a free Plutonium account: use **Plutonium login** once.

**Call of Duty (2003).** Install 1.1 writes the singleplayer and multiplayer files from
this project's own release into the game folder: the copy in your Steam library, or any
folder you pick or create with **Change folder** (the card says **Folder picked** until
Install has run). First it moves everything in that folder except `CoDSP.exe` and
`CoDMP.exe` into the backup, then it copies the 1.1 files in and backs up anything they
overwrite. That way no older file of the game is left next to the 1.1 ones; a folder like
that is what makes multiplayer show *User Interface is version 9, expected 7*. Play then
starts `CoDSP.exe` or `CoDMP.exe`. **Remove** takes 1.1X with it, deletes what 1.1 put
there and puts every original file back, so the folder ends up as it was before.

**Install 1.1X (Multiplayer patch)** goes on top of 1.1 and stays greyed out until 1.1 is
in place: it is the community 1.1X build the 1.1/1.1x servers use, also published in this
project's release. Its four files (`CoDMP.exe`, `cod1x.dll`, `CoDMP_old.exe` and its
uninstall script) are copied in as they are; **Remove** deletes them and puts 1.1's
`CoDMP.exe` back. Installing 1.1 again takes 1.1X away first, but only once the new
archive has downloaded and its SHA-256 has checked out: a failed download leaves the
patch in place.

**United Offensive** is not looked for in Steam, and it is never written into the Call of
Duty (2003) folder, where its files would sit next to the 1.1 ones and clash with them.
**Change folder** picks (or creates) the folder it goes in, and that folder has to be
empty: if it holds anything, Install says so and stops before downloading a byte. Install
then copies the 1.5 game files in, copies the United Offensive 1.5 files over them, and
finally sets up the two server keys these client servers ask for. Each one is a `.reg` file
the client's own site publishes that writes the key into the registry: `cod1.1_(x64).reg`
takes a key the site hands out per player, and `coduo1.51.reg` takes the key the site prints
on its own page next to `CODUO`, a new one for every request, so every player has a key of
their own (the page prints it in groups of four with dashes; the registry gets the same 20
characters without them). Install keeps both `.reg` files in `key\` exactly as they were
published, saves the keys next to them (`key\codkey.txt`, `key\coduo-key.txt`), fills in
the key, the game's path, its drive and the game version (`"Version"="1.5"` and
`"Version"="1.51"`, which the published files do not both name), and hands each file to the
registry editor. The
editor asks whether to add it and asks Windows for administrator rights itself, so click
**Yes** on both. The filled in copies stay as `key\codhq-server-key.reg` and
`key\codhq-uo-server-key.reg`, so a merge that was refused or cancelled can be finished by
double-clicking them. When the editor closes, Install reads the values back out of the registry: if they are not there (a **No**, a refused administrator prompt, or an editor that closed without asking), the log says so and the setup runs again on the next Install. **Set up server key** on the card runs that setup again on its own,
without downloading the game again. Play starts `CoDUOSP.exe` or `CoDUOMP.exe`, and
**Remove** deletes what Install put there, `key\` included, and deletes the values the two
`.reg` files added to the registry again, asking once per file the way it did when they were
added (a cancelled prompt leaves `key\codhq-*-remove.reg` to double-click). Reinstalling goes
through the same steps, so a folder it emptied again gets the keys again.

**Black Ops 4 (Project BO4).** Black Ops 4 is not sold on Steam: Battle.net installs
it. **Set up Black Ops 4** on the card is the install guide as a panel, one step at a
time, and the utility does each step itself:

1. **Get the tool** - nothing to download: this utility is the tool.
2. **Battle.net installed** - checks for Battle.net; **Install Battle.net** downloads
   Battle.net's own setup (about 4.7 MB) and runs it, so nothing is left sitting in a
   browser's download list: the file is only run when it is signed by Blizzard (the same
   setup everyone gets, and the setup asks which language to use). A copy the browser
   already saved is used instead when there is one, and if the download cannot happen the
   download page is opened and its `Battle.net-Setup.exe` is started from here as soon as
   it appears. That setup is watched in the background (a
   timer, never a frozen window: the panel says `Waiting` and offers no button to press
   twice, and the log keeps working), so the `Battle.net.exe` (or the 2.x client's
   `Battle.net Launcher.exe`) it finds - its usual folders, or wherever Windows records it -
   is started by itself once the setup closes.
   The panel then shows itself again with step 2 `Done`, so the sign-in in step 3 is the
   next thing to do instead of a search in the Start menu.
3. **Battle.net updated and signed in** - asks Battle.net's own Agent (the local service
   its Install button uses) whether it is running, with the token Battle.net writes into
   its own log (a new one each run, and the newest few are tried, so a token from an earlier
   run cannot make a signed-in client look signed out). A running Agent is not a sign-in -
   it answers before anyone logs in - so the sign-in itself is read from Battle.net's client
   log: the row turns `Done` only once the client records that the account connected, and
   goes back to `To do` if it is left on the log-in screen. **Open Battle.net** when it
   is not: while the panel is open, the row asks by itself every few seconds (a
   timer, like the other waits, so the window stays usable) and turns `Done` the moment you
   sign in - **Check again** stays there for a one-press check.
4. **Where the game goes** - **Choose folder**, then pick the language Battle.net
   installs in (English (US) by default, and only the twelve languages Battle.net
   really serves Black Ops 4 in are offered). Every code is written the way Battle.net
   writes it, so the lowercase `enus` the guide warns about is never sent.
5. **Start the install** - queues product `viper` in Battle.net for that folder and
   language and follows the progress Battle.net reports. That is a timer too, not a
   frozen window: once a second step 5 reads `Waiting` with the live progress in its text
   (`4.7% - 6.6 GB of 141.6 GB - 3.9 MB/s - 9h 47m left`, the sizes and the speed coming
   from the same Agent answer) and no button, so it cannot be queued twice. The activity
   log carries the same progress as one line rewritten every second, in the words the old
   `bnetinstaller.exe` batch used - `Install progress: 4.7% (6.6 GB of 141.6 GB - 3.9 MB/s
   - 9h 47m left)` - the way a console progress row moves, instead of scrolling away under
   a line a second. Opening the panel while Battle.net is already downloading that game
   (queued before, or from Battle.net itself) picks the download up by itself: `/game/viper`
   says the product is still on its way and `/install/viper` that data is moving, and step 5
   switches to the live line without pressing Install again. The log keeps working, and the
   row turns `Done` by itself when Battle.net has finished - then the panel asks whether
   Project BO4 goes in now. Battle.net
   downloads the game itself (tens of GB): this window can be closed, and pausing or
   resuming happens in Battle.net. Before anything is queued it asks Battle.net where its
   own record has the game (`GET /game/viper`): a stopped attempt that still has files
   there is what makes the client show Update and ignore a new install, so that is refused
   with the one action that clears it (Uninstall for the game in Battle.net) instead of
   sitting at 0%, and a game Battle.net already has installed elsewhere is pointed at
   (**Change folder**) instead of a second copy. Those two refusals come up as one message
   box with the action to take, and the same line in the log - not as a stack trace.
6. **Project BO4 client** - **Install Project BO4 (Shield)** backs up your
   `BlackOps4.exe` and `LPC` files, puts the build the client supports in place and
   downloads Shield's client files (about 2.2 GB). While Battle.net is still downloading
   the game the row stays `Waiting` with no button: Battle.net writes the game's exe into
   the folder early, but the supported build goes in only once the download has finished.
   The install itself checks that with Battle.net's own record of the download, so a press
   from anywhere else (the game's card, a leftover button) is refused with one sentence and
   nothing is changed while the download runs; a Battle.net that cannot be asked is closed
   or signed out, which means no download is running, and nothing is held back then. Once
   the download has finished the panel asks the same question by itself instead of waiting
   to be pressed; answering no leaves the button there for later.

If you already have the game folder, **Change folder** and Install Project BO4 are all
you need: a folder that already holds `BlackOps4.exe` never shows the setup panel, and
Project BO4 stays greyed out until the game itself is there. **Play** writes your name
into `project-bo4.json` and opens Shield's launcher; press Play Client there.

Shield's own download (about 2.2 GB) is followed while it runs: the activity log keeps one
line that is rewritten as it moves (`Shield: downloading 1.34 GB of 2.20 GB (61%) - 9.6 MB/s -
2 minute(s) left`), the window's progress bar fills, and a resumed download counts what is
already on disk instead of starting at 0. The install also writes the client's custom bot
names to `project-bo4\bots.txt` unless you have your own list there. The client hands names out
in file order and starts over at the end (its log gives the ninth bot Lark_Star out of an
eight-name file), and Shield's own options raise the lobby to the engine's 126 clients, so the
file holds 174 names that differ in every spelling: our Lark_Star, Muhi, Rafie, Sharko, Slomo,
xib, melly and Arya, the client's own Not, NierPea, ATE47, Wanted, Divity and RealD4rk9 plus the
handles its repos are built by, and CodHQ callsigns, so no two bots in a packed 125-bot lobby can
share a name. Random bot skins and camos are the client's own setting, which the install only
writes when `project-bo4.json` does not have it yet and the launcher offers as the **Random bot
skins** switch in Client settings. Bots take those outfits when they spawn in a match; the
Support mod build Shield's content release serves is older than the mod's fix that gives a bot
its own character when the match's draft assigns it (before it, bots already varied once they
spawned, but the pre-game lobby drew one character for all of them), so the install and every update also apply
the mod's fixed script build (upstream `f6c271a`, each file checked against its SHA-256 before anything is
replaced, the build it displaces kept in
`project-bo4\internals\T8ShieldSupport\SupportUtils\codhq-backup` with a `Restore.ps1` beside
it). Shield's launcher checks that folder against its own content manifest, so the install also
keeps a copy of that manifest with those three entries rewritten
(`project-bo4\launcher\content-pinned`): the launcher stays "ready" and does not offer the old
build back, and Update removes the copy first so new content still arrives. **Repair** deletes `BlackOps4.start`
(Shield's fix for a black screen at start). **Remove** deletes everything the launcher
added and puts your exe and LPC files back. **Battle.net not working?** in the panel runs
the guide's own recovery: close Battle.net, delete its Agent log files, start it again.

**HorizonMW.** Install puts HorizonMW's official launcher in its own folder, as its
guide says, copies your MWR folder to the clipboard and opens it. In the launcher,
set that folder as the install directory and press Verify game files. **Play** then
starts `hmw-mod.exe` with your name. Remove lists what the launcher added to the MWR
folder and asks before deleting it.

**Updates.** **Check for updates** covers every client: CB's manifests, Plutonium's
revision, the newest GitHub release of T6SP-Mod and AuroraMod's H1-Mod
(each checked against GitHub's published digest), Shield's content (asked of its own
launcher) and HorizonMW's launcher version.

## The Nuclear downgrade

Nuclear is destructive and asks for confirmation first. It closes Steam and deletes
everything in the Steam folder **except** `appcache`, `config`, `steam`, `steamapps`,
`userdata` and `steam.exe`. It then starts Steam so it can rebuild what was removed,
closes it, installs BetterSteamTools, and finally runs the same steps as the Normal
downgrade. The BetterSteamTools installer runs in its own PowerShell process, with its
output shown line by line in the activity log; if it fails or takes longer than 10
minutes, that is logged as a warning and the downgrade carries on. Its configuration
reads Lua files from `config\stplug-in`, so Nuclear creates that folder when it is
missing.

**Both downgrades first check that they can run.** Steam must be found with its
`steam.exe`, and the Normal downgrade also needs `config\stplug-in` (SteamTools or
BetterSteamTools). This is checked before the UAC prompt and again in the
administrator window; if anything is missing, the downgrade stops there and nothing
is changed. The version-locked Lua file and manifests are then downloaded (and
checked) before anything else happens, so a network problem also stops the downgrade
while your fix and Steam are still untouched.

**Both downgrades then undo an applied fix.** If `og files` is present, you are asked
to confirm, the originals recorded in its backups are put back, and then the whole
`og files` folder is deleted. The downgrade changes which game version is installed,
so files and backups made for the old one no longer belong there. Declining cancels
the downgrade rather than leaving two versions mixed together.

![Nuclear confirmation](docs/nuclear-confirm.png)

Use it only when Normal fails. Both downgrades close and restart Steam and need
administrator rights — accept the UAC prompt when it appears.

Accepting the prompt hands over to an **administrator window** that stays visible for
the whole run: the title changes, a banner names the running downgrade, and the
activity log fills in live, step by step. That window cannot be closed while the work
is in progress, because interrupting it half way leaves Steam in a worse state than
before.

When the run ends, the banner in that window reports the result, the log is saved to
`%LOCALAPPDATA%\CallOfDutyHQ-SetupUtility\logs`, and a message box appears with the
result and the log path. Press **OK** on it: that press is the hand-back. The
administrator window closes, so no elevated session is left sitting there, and the
window you started from comes back with the same result.

While that window works, the window you started the utility from minimizes and stays
out of the way — you should only ever see one window at a time. It returns by itself
once the administrator window is closed, with the outcome and the log path already in
its activity log, so you can carry on without relaunching. This also works when the
UAC prompt asks for a different administrator account: the window you started passes
its own settings folder and the game folder it uses to the administrator window.

## Troubleshooting

- **Game not detected** — click **Change folder** and pick
  `...\steamapps\common\Call of Duty HQ`.
- **"Scripts are disabled on this system"** — run
  `powershell -NoProfile -STA -ExecutionPolicy Bypass -File .\install.ps1` instead of
  double-clicking the file.
- **Files are locked during install** — the utility stops the anti-cheat services and
  the game process itself; if a file is still locked, close Steam and the game and try
  again.
- **It looks like nothing is happening** — the downgrade restarts Steam several times
  and waits for it to load, so quiet minutes are normal. Watch the activity log in the
  administrator window; it is never silent for long, and every step it takes appears
  there.
- **Something failed** — the activity log records every step. Press **Save** and attach
  the `.txt` to your report; it contains the exact error, the call stack, and a header
  with your version, Windows and PowerShell build, elevation state and Steam paths.

## Antivirus notice

This is an unsigned PowerShell script that deletes files inside your Steam folder on
request, and the Nuclear downgrade downloads and runs the BetterSteamTools installer
from `ps.lua.tools`. SmartScreen and some antivirus products will warn about that — the
source is right here and nothing is obfuscated. Read it before running it; that advice
applies to every script you find online, including this one.

## Notes

- Windows 10/11, Windows PowerShell 5.1. PowerShell 7 also works — the utility
  relaunches itself under `powershell.exe -STA`, because WPF needs an STA thread.
- The script is self-relaunching: started through `irm ... | iex` it saves itself to a
  temporary file and runs from there, which is what allows the elevated relaunch for the
  downgrades.
- If you fork this, update `$ScriptRawUrl` at the top of `install.ps1` so the elevated
  relaunch fetches your copy.
- Keep `install.ps1` pure ASCII and save it **without** a byte-order mark. `irm ... | iex`
  hands the script to PowerShell as a string, and a leading BOM makes Windows PowerShell
  5.1 fail on the `param` block; the non-English language names are stored as `\uXXXX`
  escapes for exactly this reason.

## Tests

`tests\` holds Pester 5 tests for the parts that work on files: settings, the fix
install and removal (including backup records, failed installs and backups from older
versions), language packs, the `configs.user.ini` edits, ZIP path checks, the
downgrade's checks before it starts and its download-first order, its Lua/manifest
backup and restore, the out-of-process script runner, the administrator hand-off
folder, sandbox mode, and the downloader itself (retries, resume, HTTP status codes and
checksums, against a small local test server). For the Games page: the catalogue
against the audit (nothing denied or untraced can ever be downloaded), detection,
CB manifest reading, client install / update / remove with backups, derived files,
conflicts and rollback, Plutonium's `config.json`, launch commands, the executable
check, and the CD-key cycle against a throwaway registry key. Steam, services,
processes and prompts are mocked, so running them touches nothing on your PC.

```powershell
Install-Module Pester -RequiredVersion 5.7.1 -Scope CurrentUser -Force -SkipPublisherCheck
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Invoke-Tests.ps1
powershell -NoProfile -STA -ExecutionPolicy Bypass -File .\tests\Test-Xaml.ps1
```

GitHub Actions runs all of it on every push, under both Windows PowerShell 5.1 and
PowerShell 7, checks that the window layout loads, and runs the window test below.

`tests\Test-Gui.ps1` starts the real window from a temp copy and drives it with UI
Automation: every page, the theme and accent switches, the activity log, and the
cleanup of temp copies. It needs a desktop session, and the mouse moves while it
clicks the sidebar. It presses no action buttons and puts `settings.json` back
afterwards.

```powershell
powershell -NoProfile -STA -ExecutionPolicy Bypass -File .\tests\Test-Gui.ps1
```

### Sandbox: testing a real downgrade and the UAC hand-off safely

`tests\Start-Sandbox.ps1` builds a sandbox in `%TEMP%\codhq-sandbox` - a fake Steam
folder, a fake game folder and a private settings folder - and starts the utility
against it with `-Sandbox`. The title ends in **[SANDBOX]**, and in that window every
button really runs, including both downgrades, the UAC prompt and the administrator
window, but only the sandbox changes: Steam is never closed or started,
BetterSteamTools is not installed, and settings, hand-off files and logs stay in the
sandbox. Downloads are real, so the checksums and the network side are tested too.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Start-Sandbox.ps1          # build and start
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Start-Sandbox.ps1 -Report  # what changed
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Start-Sandbox.ps1 -Reset   # start over
```

To test the hand-off with a second administrator account, run it from the normal
account and type the other account's password at the UAC prompt. A real downgrade
against real Steam still needs a manual run before a release.

The sandbox also has fake CoD4, MW2, Black Ops II, Ghosts, MWR and Black Ops 4 folders
for the Games page. The full test plan for every game, including the checks only real
games can do, is [docs/testing.md](docs/testing.md).

`tests\Test-Exe.ps1` checks the exe built by `tools\Build-Exe.ps1` (version, icon, the
embedded script, argument passing); with `-Launch` it also opens the real window from
the exe in sandbox mode.

## Version

`1.1.0` — the value lives in `$AppVersion` at the top of the script and is shown in the
sidebar.

## License

MIT — see [LICENSE](LICENSE).
