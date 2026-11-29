# 09 — Issue triage

Checked against `NotNierPea/shield-launcher` (0 open issues, PR #3 Linux/WebKitGTK),
`CBServers/shield-launcher` (empty tracker) and `project-bo4` (18 open issues + PR #76).
"Fixed" = this fork changes something; "mitigated" = the launcher detects and repairs it.

## project-bo4 — open at triage time

| # | Issue | Verdict | Where |
|---|---|---|---|
| 59 | `Import -GetSystemMetrics- not found!` | **Fixed** | `repair_game_files()` removes the leftover `d3d11.dll` / `powerprof.dll` and says why; also Repair button and `--repair` |
| 51 | Broken Russian, LPC wiped | **Mitigated** | repair re-copies every LPC file from `project-bo4/launcher/LPC`; the picker marks languages Battle.net has not downloaded |
| 22 | How to switch languages | **Fixed** | title-bar picker writes `LOCALE`/`LOCALE_AUDIO` and reads `.build.info` |
| 72 | How to play offline / LAN | **Guided + preconfigured** | Offline mode in the setup utility points `demonware.ipv4` at `127.0.0.1`; the dedicated dialog writes the `dedicated` section. Server-side engine work stays upstream |
| 71, 69 | Cannot clone/build the client | **Fixed by packaging** | the installer ships the built launcher; the ATL requirement is gone; build steps in [04](04-build-and-verify.md) |
| 58 | "Not an issue but a request" | Read, no code change | a client feature; recorded so the sync keeps it visible |
| 74, 70, 65, 64, 23, 61, 60, 56, 20 | `sv_cheats`, Lightning Strike/CTF crashes, PaP crash, camo/levelling, Shadowblade, load error | **Not ours** | client internals (GPL-3.0 offsets), upstream's, PR #76 pending |
| 75 | Project status question | Status only | answered by this record |

## Closed upstream issues — stay closed

#77, #73, #21, #40, #42, #45, #49, #17, #24, #53, #6, #46, #35, #62, #63, #66, #67, #68, #26, #37 —
fixed upstream or `not_planned`. A fork does not reopen them; the table above is the record.

## NotNierPea

0 open issues, 1 open PR: **#3** (Linux / WebKitGTK). Interesting for later, not merged: it carries
its own `zip_archive.cpp`, which would collide with ours.

## CBServers

Empty tracker. Its value is the 27 patches, all inherited by construction (see
[01](01-base-and-lineage.md)).

## Rule

If an issue is a client bug, say so and link upstream rather than inventing a launcher workaround.
If it is a launcher bug, fix it in the four matching surfaces (native, page, CLI, log) and add it to
`docs/shield-fork/patch-list.md`.
