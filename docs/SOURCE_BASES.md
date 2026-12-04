# Source bases and redistribution notes

This local `dev-voice` worktree stores focused patches and new-file overlays,
not full copies or forks of the upstream repositories. No changes were pushed to
`stormie-labs`.

## Source snapshots

| Patch | Upstream project | Local source revision |
|---|---|---|
| `patches/coop/voice.patch` | `stormie-labs/RayLink-Coop` | `7117291a38d9060d38bdb7033b0bfbf42af08efa` |
| `patches/engine/voice.patch` | `stormie-labs/RayLink-Engine` | `a5b919c3d3062781027359eb3f26a3e8d6f4fee9` |

These are the local source snapshots from which the current changes were made.
They are root commits in the local checkouts and do not provide normal ancestry
to the current upstream `main` branches. Do not treat these patches as
ready-to-apply to a newer upstream revision; rebase and review each change
first. New voice source files and the modified HUD atlas are under `overlays/`.

## Redistribution

- The checked public RayLink Co-op repository has no root `LICENSE` file.
  Obtain permission or an explicit license before publishing its modified source
  files outside this local workspace.
- The RayLink Engine license is retained at [`../engine/License.txt`](../engine/License.txt).
  It requires preserving its notices and prohibits commercial redistribution.
- The project is published in the personal `kenzu926/RayLink-voice` repository
  only; it does not change either upstream repository or launcher channel.
  The repository owner has confirmed authorization to publish these changes.
- It contains no compiled engine executable or game assets beyond the modified
  HUD atlas.

## Installer scope

`tools/local-stand-installer/` is a legacy helper for the local `game-dev` stand.
It can change that stand when run. It is not a build pipeline for a separate
launcher channel and is kept out of the project root to avoid running it by
accident.
