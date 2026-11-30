# 10 — Decision log

Decisions that shaped the fork, with the alternative that was rejected and why. Read this before
"improving" any of them.

| # | Decision | Rejected alternative | Why |
|---|---|---|---|
| 1 | Base on `CBServers/shield-launcher` `v1.1.4-cb.26` | Base on `NotNierPea` and cherry-pick CB's patches | CB's 27 patches are the difference between working and not on a real BO4 install; basing on them makes inheritance automatic and conflicts visible |
| 2 | Keep the exe name `Shield_Launcher.exe` in v1 | Rename to `CodHQ_Shield_Launcher.exe` now | `Get-ShieldLauncherPath`, `--check`/`--sync`, `content-url.txt`, `content-sync.log` and the mods paths all name it; renaming is a breaking change to the installer contract for zero user benefit |
| 3 | Product name CodHQ Shield Launcher | Keep "Shield Launcher" | Users see the brand; the binary stays compatible. Branding is page + resources, not filenames |
| 4 | The **installer** installs and updates the launcher; since `1.1.4-codhq.4` the launcher also offers that update itself (`check_launcher_update`/`install_launcher_update`) | Only the installer replaces the exe | A launcher that never prompts is a launcher nobody updates, so it reads the same manifest and offers Update now / Later. Both verify SHA-256 (`.previous` for the utility, `.new`/`.old` for the launcher), the content manifest still never swaps the exe (`launcher_update` stays `0`), and they never race: the prompt is inside the open launcher, the utility runs with it closed |
| 5 | Version `1.1.4-codhq.<n>`, tag `v<version>` | Free-form tags (`codhq-1`, dates) | Mirrors CB; sorts naturally; the installer compares numbers, so the scheme must be numeric |
| 6 | Tag must equal `CODHQ_VERSION`, enforced before the build | Trust the maintainer | A mistyped tag would publish a manifest whose `version` disagrees with the exe, causing an infinite update prompt |
| 7 | Manifest has exactly four fields (`version`, `url`, `sha256`, `minimum`) | Rich manifest (notes, sizes, channels) | `install.ps1` parses those four; anything else is unused surface. `notes` is tolerated but unused |
| 8 | `minimum` from repository variable, default `1.1.4`, passed via environment | Pass `-Minimum "${{ vars.X }}"` | An unset variable becomes an empty argument, which `pwsh -File` can drop → "Missing an argument" |
| 9 | Release built by the **existing** CI recipe (`generate.bat`, `.slnx`, `package.ps1` steps copied) | A bespoke release job | The build job is the known-good path; copying it means one thing to debug, and CI already proved it green on the fork |
| 10 | `--verify-tag --latest`, never create a tag in CI | Let CI tag automatically | Publishing must stay an explicit human act; CI creating tags makes accidental releases possible |
| 11 | In-process ZIP reader for mods | `Expand-Archive` / 7-Zip child process | CB already had to remove PowerShell extraction ("Failed to extract files!"); an in-process reader has no policy/version dependency and can enforce limits |
| 12 | Mods state = folders (`mods` / `mods-disabled`) | A flag in `mods.json` | A flag can drift from the disk; a rename cannot. Also gives an obvious manual escape hatch |
| 13 | Content stays on upstream's `content` release | Re-host ~2.2 GB | GPL-3.0 allows a mirror with source, but it makes us the hosting owner and the bandwidth payer for no gain |
| 14 | Keep CB's default server IP, `demonware.ipv4` | Remove it | Users rely on it; the launcher writes it with a migration list so a future hostname change is possible |
| 15 | Upstream merges keep **our** page (`-X ours`), port text by hand | Auto-merge the page | The page is entirely ours (CodHQ branding + mods dialog); a textual auto-merge would destroy it |
| 16 | `docs/shield-fork/` in the repo **and** this record folder outside it | One document | The repo docs ship with the code and answer user questions; this folder carries decisions, state and verification detail that would clutter the repository |
| 17 | Defer `--play <mode>` handing-off | Implement it now | It needs a catalogue change and a release asset in lockstep; `--online/--offline/--vanilla` already work |
| 18 | Defer a log viewer and single-instance guard | Do them now | Additive, no contract impact, and they would have delayed the release-critical M6 work |

## Things that look like mistakes but are deliberate

- `launcher_update 0` in `content-sync.log` — the installer owns binary updates.
- The tracked `.exe` files under `project-bo4/Latest-Release-Files/` — `tools/package.ps1` packages
  that tree; they are build outputs by design.
- `1.1.4-codhq.1` outranking `1.1.4-cb.26` — a CodHQ build is newer than any other build of the
  same upstream base, so a CB user is offered ours; the ordering rule is in
  [07](07-release-pipeline.md).
