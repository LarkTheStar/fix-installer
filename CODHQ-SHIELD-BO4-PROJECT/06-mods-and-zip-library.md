# 06 — The mods library and the ZIP reader

Two new translation units, written for this fork, both in `source/launcher/launcher_funcs/`.

## Why it exists

Project BO4 mods ship as `.zip`. The obvious implementation — shell out to PowerShell
`Expand-Archive` — is exactly what CB had to rip out of the dll path ("Failed to extract files!"),
because it depends on the PowerShell version, the execution policy and a console window. So the
reader is in-process, and the archive is treated as untrusted input.

## `zip_archive.cpp` — the reader

| Property | Value |
|---|---|
| Formats | stored (method 0) and deflate (method 8) |
| Integrity | every entry's CRC-32 checked against the central directory |
| Processes | none — no PowerShell, no 7-Zip, no libzip |
| zip64 | not supported (refused, not silently mis-read) |

Hard limits (`zip::limits`, overridable per call):

| Limit | Default | Why |
|---|---|---|
| `max_entries` | 4096 | a mod is not an installer |
| `max_entry` | 512 MiB | one file cannot be huge |
| `max_total` | 4 GiB | whole archive cap |
| `max_ratio` | 250:1 uncompressed/compressed | stops zip bombs |
| `max_name` | 512 chars | stops absurd path games |

`zip::safe_path()` rejects, **before anything is written**: `..` anywhere, absolute paths, drive
letters, and `.` components. Errors are human sentences, e.g.
`unsafe path "../escaped.txt"`, `doesn't unpack to the size the zip says`,
`unpacks to far more than it holds`.

API: `open()` (central directory → entries), `read()` (one entry, CRC-checked), `extract()` (all or a
subset into a folder). Nothing is written until the archive has been validated.

## `mods.cpp` — the library

Layout (state on disk, survives restarts):

```
<game>/project-bo4/mods/<id>/            enabled mod
<game>/project-bo4/mods-disabled/<id>/   disabled mod
<game>/project-bo4/launcher/mods.json    metadata: id, name, source zip, installed_at
```

- **`id`** is the folder name and the only handle the page and CLI use; `valid_id()` rejects anything
  a folder name cannot be (separators, reserved characters, empty).
- **Install** unpacks into a staging folder, detects a single wrapper folder inside the archive
  (e.g. `MyCoolMod/…`) and lifts it, filters junk (`__MACOSX`, `.DS_Store`, `Thumbs.db`), then moves
  the result into place. A bad archive removes the staging folder — nothing is left behind.
- **Toggle** is a directory rename between `mods` and `mods-disabled`: nothing is unpacked twice and
  there is no "enabled" flag that can disagree with the disk.
- **Remove** deletes the folder and the metadata entry. Toggling a removed mod answers
  `"Ghost" isn't installed any more.` rather than failing obscurely.
- A folder with no metadata still lists, under its folder name, instead of disappearing.

Surface:

| Surface | Entry points |
|---|---|
| Page | `mods`, `modInstall`, `modToggle`, `modRemove` actions; library dialog in `app.js` |
| CLI | `--mods-list`, `--mods-install <zip>`, `--mods-toggle <id>`, `--mods-remove <id>` |
| Log | `mods.log`: `mods ok\|failed <error>` then `mod <enabled\|disabled> <id> files=<n> size=<n> source=<zip>` |

Per-mod errors travel on the row (`items[].error`) so one broken mod never hides the others.

## What was exercised (18/18)

Archives made for the test: a normal mod (junk filtered), a nested `MyCoolMod/…` mod, a stored-only
mod, a deflated mod, an 8 MB single entry, a corrupt archive
(`doesn't unpack to the size the zip says`), a traversal entry (`unsafe path "../escaped.txt"`), a zip
bomb (`unpacks to far more than it holds`), and a non-zip. Every bad archive was refused with its
reason, nothing escaped the target folder, and no staging folder was left behind.

Lifecycle on a fake game folder: list, install 4, disable (moved to `mods-disabled`; a fresh process
still reports disabled), enable, remove, and toggling a removed mod. The library dialog was reviewed
in the page's preview host over the same message contract the native side answers.

## Rules for changing it

1. Keep extraction in-process. Reintroducing a child process reintroduces the class of bug CB removed.
2. Keep the limits. A "mod loader" is a natural target for a zip bomb.
3. Never write outside the staging/target folder — `safe_path()` is the guard, and new entry sources
   must go through it.
4. Toggling must stay a rename; a flag in `mods.json` alone would drift from the filesystem.
5. New page actions need: a `mods.hpp` call, a native branch in `launcher_main.cpp`, a CLI flag, a log
   line, and a row in the dialog — the four surfaces are expected to stay in step.
