# 01 — Base and lineage

## The three repositories

| Repository | Role | How we use it |
|---|---|---|
| `NotNierPea/shield-launcher` | Canonical upstream (the original project, MIT) | `upstream` remote; the source of content manifests and future merges |
| `CBServers/shield-launcher` | CB's fork: 27 patches aimed at Project BO4 users | **Our base.** `cb` remote, read-only reference |
| `LarkTheStar/codhq-shield-launcher` | **Our fork** | `origin`; builds the launcher the setup utility installs |

## The base, exactly

- Repository: `CBServers/shield-launcher`
- Tag: `v1.1.4-cb.26`
- Commit: `5387cae` — *"Merge pull request #1 from CBServers/update-1.1.4"*
- `LAUNCHER_VERSION "1.1.4"` (matches upstream 1.1.4, which `tools/publish_content.py` checks)

Everything CB did is therefore **in by construction**, not cherry-picked. That was the whole reason
for basing on CB rather than on `NotNierPea` directly: their work (CLI modes, the CB default server,
wide paths, the removal of the PowerShell extraction step, the CI build) is the difference between a
launcher that survives a real BO4 install and one that does not.

`NotNierPea` is **only** the `upstream` remote. Nothing in this fork is based on their `main`
directly; the one upstream commit newer than CB's base was merged during M0.

## History shape

```
NotNierPea/shield-launcher main ──┐
                                  ├─► CBServers v1.1.4-cb.26 (5387cae) ─► c47eb87 (our work) ─► 9ef92e9 (docs)
                                  │       27 CB commits
```

- `5387cae` is the merge commit that brought CB's `update-1.1.4` branch into their `main`.
- `c47eb87` — *"CodHQ launcher: mods library, BO4 setup panel, installer-owned updates, tagged
  releases"* — 23 files, +1494/−55. This is the whole CodHQ change set.
- `9ef92e9` — *"Add the fork's own documentation"* — 4 files, +349 (the `docs/shield-fork/` set).

Both are ordinary commits on `main`; nothing was force-pushed, nothing was rewritten, and no branch
protection exists.

## Local remotes (as configured on the working machine)

| Name | URL | Notes |
|---|---|---|
| `origin` | `https://github.com/LarkTheStar/codhq-shield-launcher` | push target |
| `cb` | `https://github.com/CBServers/shield-launcher` | kept as the promisor remote of the original partial clone |
| `upstream` | `https://github.com/NotNierPea/shield-launcher` | canonical upstream |

Two local quirks worth remembering:

- The clone was made with `--filter=blob:none`, so historical blobs are fetched on demand from a
  promisor remote. **That is why `cb` still exists**: renaming the old `origin` to `cb` instead of
  deleting it means any lazy fetch during a push or merge still resolves. Removing `cb` is safe only
  after `git repack -a` or a full `git fetch --refetch`.
- The clone also used a **sparse checkout** (`.github`, `deps`, `project-bo4/.../images`,
  `project-bo4/.../sounds`, `source`, `tools`). `docs/` was outside the cone, so `git add docs`
  silently did nothing until `git sparse-checkout disable` was run. If a new top-level directory
  "refuses" to be added, check `git sparse-checkout list` first.

## Licensing

- The launcher is **MIT** (upstream). Forking, rebranding and redistributing is permitted; the
  upstream copyright notice should stay in the tree (`LICENSE`).
- The **client** (`project-bo4`) is GPL-3.0 and is *not* ours. We do not touch client internals,
  offsets or anti-cheat behaviour; see [09-issue-triage.md](09-issue-triage.md).
- Game content (client dll, support mod, Target Range) is served by upstream's `content` release. We
  deliberately do not re-host ~2.2 GB (see [10-decisions.md](10-decisions.md)).

## What "following upstream" means here

A GitHub fork never pulls upstream by itself — CB's history is a long series of manual
`Merge branch 'main' of NotNierPea/shield-launcher` commits, which is the proof. Ours does it with
`.github/workflows/sync-upstream.yml` (weekly + manual, builds and packages before opening a PR).
Details and conflict rules: [08-maintenance-playbooks.md](08-maintenance-playbooks.md).
