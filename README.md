# RayLink Voice

Experimental voice-chat integration for RayLink Engine and RayLink Co-op.

This work is kept on the isolated `dev-voice` branch. It does not update or
replace Stable, Dev, or any installed game folder. The repository contains
source overlays and development tools; it intentionally does not contain a
compiled engine, game files, or a release archive.

## Project layout

- `patches/engine/voice.patch` — changes to tracked Engine files.
- `patches/coop/voice.patch` — changes to tracked Co-op files (excluding the
  generated atlas replacement).
- `overlays/` — new voice source files and the replacement HUD atlas, kept under
  separate Engine/Co-op paths.
- `docs/VOICE_CHAT_SPEC.md` — design and implementation notes.
- `tools/local-stand-installer/` — legacy local `game-dev` installer and guide.
  It is not part of a launcher channel and should not be used to publish builds.

The patches and overlays are not complete upstream checkouts. Their source
revisions and redistribution notes are in
[`docs/SOURCE_BASES.md`](docs/SOURCE_BASES.md).

## Current status

- Engine voice transport, device selection, PTT/VAD, and Lua API are represented
  by the changed Engine source files.
- Co-op contains the voice HUD, settings UI, device selection, self-monitor
  toggle, and localized strings.
- The HUD and voice settings page were confirmed visible in the installed
  development stand. Network/audio acceptance testing is still separate.
- The generated engine executable and ZIP are deliberately excluded.

## Launcher channel

A Git branch alone does not create a selectable launcher channel. A future
`Dev-Voice` channel must publish its own versioned build and use an isolated
launcher-managed install path. Stable and Dev must remain unchanged.

## Local development

Do not copy these overlays over a live game or launcher-managed folder. The
legacy installer under `tools/local-stand-installer/` targets a local
`game-dev` stand and is retained only for reference. Build and packaging
automation for an isolated launcher channel has not yet been added.
