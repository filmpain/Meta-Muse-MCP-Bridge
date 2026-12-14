# Muse Bridge MCP Installer — one click, any MCP server, Muse first

> **⚠️ Not vetted — use at your own risk.** This installer was written by one
> person, for one person, on one Mac. It has not been reviewed, audited, or
> endorsed by ArtCraft, Meta/Muse, or anyone else. It downloads and runs
> third-party CLIs, edits your MCP client configs, and restarts a local
> bridge. Read the script before you run it, and only run it if you are
> comfortable with that.

> "I went through hours to connect one of the art craft apps. Make it easy on people." — Matt, Dec 7, 2026

This installer connects MCP servers to the **Muse Bridge** so Muse can drive
local apps — and registers the same servers with Claude Desktop, Claude Code,
or any other MCP client as a bonus. It is not ArtCraft-only: it connects four
kinds of servers, free and open source first:

1. **ArtCraft apps** (auto-detected in `/Applications`) — EffectCraft,
   FilmCraft, PhotoCraft, SoundCraft, and any other `*Craft.app`, each with
   its matching CLI downloaded from the official release.
2. **Any MCP server** (`--servers-file`) — a standard `mcpServers` JSON file,
   the same shape Claude Desktop uses. Filesystem, GitHub, Postgres, whatever
   speaks stdio MCP.
3. **Blender, if installed** — the free community `mcp-for-blender` addon
   and server, run via `uvx`. The installer installs uv if needed, installs
   and enables the addon, and registers the server. Proven Dec 14, 2026
   (built and textured a full scene live in the open app). One manual click
   per Blender session remains: N panel → MCP for Blender → Connect.
4. **Adobe apps, if installed** — After Effects, Premiere Pro, Photoshop,
   Illustrator, InDesign get the free, MIT-licensed community MCP servers
   from zachshallbetter/adobe-mcp. Adobe's own local MCP is private beta in
   early 2027 and not installable yet.

It ships inside the [Meta-Muse-MCP-Bridge](https://github.com/filmpain/Meta-Muse-MCP-Bridge)
repo, because that is where a new Muse user already lands. macOS only for v1
(Windows later). Free and open-source only; no paid services, no new accounts.

## Install

**Before you run it:** install and start the [Muse Bridge](../README.md)
itself first, and finish its Getting started checklist — including Tailscale.
Muse runs in the cloud and reaches your computer only through your private
Tailscale network, so the bridge leg needs Tailscale signed in and Muse
approved on your network. (The Claude Desktop / Claude Code entries this
installer also registers are local and work without Tailscale.) Have the
apps you want connected already installed in `/Applications`.

Download and run — one command:

```bash
curl -fsSL https://raw.githubusercontent.com/filmpain/Meta-Muse-MCP-Bridge/main/mcp-installer/install-muse-bridge-mcp.sh -o ~/Desktop/install-muse-bridge-mcp.sh && bash ~/Desktop/install-muse-bridge-mcp.sh
```

Or download it first, look it over, then run it:

```bash
bash ~/Desktop/install-muse-bridge-mcp.sh
```

That is the whole install. It detects your apps, downloads each CLI (~10–270 MB
per app, straight from the official GitHub release), and registers the servers.
Re-running it is safe: apps already connected are skipped, and a newer app
version upgrades its CLI.

**After it runs:** in the Muse Bridge panel, each connected app has its own
address — copy it into Muse as a connector, with the bridge token pasted into
Muse's secure token field (never into chat). For live mode in EffectCraft,
PhotoCraft or SoundCraft, double-click the `<App> Live.command` launcher the
installer left on your Desktop; it reopens the app in live-control mode and
restarts the bridge.

Preview first with no changes:

```bash
bash ~/Desktop/install-muse-bridge-mcp.sh --dry-run
```

Useful options:

| Option | What it does |
|---|---|
| `--root DIR` | Automation root the headless servers may read/write (default `~/Desktop/Projects`) |
| `--apps "FilmCraft SoundCraft"` | Only these apps (default: every `*Craft.app` in `/Applications`) |
| `--clients bridge,claude-desktop,claude-code,generic` | Only these clients (default: all four) |
| `--mode headless\|live\|both` | Which entries to register (default: both). `live` is the viewable/realtime mode — the app window is open and you watch edits happen; `realtime` and `viewable` are accepted as aliases for `live`. `headless` registers headless entries only (no live entries, no Live launchers). |
| `--servers-file FILE` | Register every server in a standard `mcpServers` JSON file (any MCP server, not just ArtCraft — see below). Works alone or with the apps. |
| `--no-adobe` | Skip the Adobe leg (Adobe apps are detected and connected by default when installed — see below) |
| `--no-blender` | Skip the Blender leg (Blender is detected and connected by default when installed) |
| `--dry-run` | Print every planned action, change nothing |
| `--force` | Re-download and reinstall the CLI even if one is already installed |
| `--yes` | Don't ask before running the Claude Code commands |
| `--remove AppName` | Disconnect one app (removes its server entries and CLI; configs are backed up first) |
| `--bridge-dir DIR` | Where `bridge.py` lives, for the restart (default `~/Desktop/Projects/Muse MCP Bridge`) |

## What each client gets

For every connected app there are **two** servers — headless and live
(viewable/realtime). `--mode` picks which ones get registered: `both`
(default), `headless` only, or `live` only (`realtime`/`viewable` work too).

| Client | Headless entry | Live entry |
|---|---|---|
| Muse Bridge (`~/.muse-bridge/servers.json`) | `<App>` — headless form per app (below) + automation roots where supported | `<App>Live` — see live modes below |
| Claude Desktop (`claude_desktop_config.json`) | `<App>` | `<App>Live` |
| Claude Code | `claude mcp add --scope user <app> -- <cli> mcp …` (headless form) | `claude mcp add --scope user <app>-live -- …` |
| Any other client | `~/Desktop/artcraft-mcp-servers.json` — paste its `mcpServers` object into your client's config | same file |

Claude Desktop must be **restarted** after the installer edits its config.
Claude Code picks the servers up on its next session. The Muse Bridge is
restarted once by the installer at the end, but only if a bridge entry changed.

### Headless vs live

- **Headless** works with the app closed. The server runs inside the CLI and
  reads/writes only under your automation root (default `~/Desktop/Projects`).
  Without roots most apps refuse every file path, so roots are mandatory.
  FilmCraft is the exception: its CLI rejects root flags, and its headless
  form is exactly `mcp --demo` — the form its own repo registers
  (`docs/agents.md`). Bare `mcp --headless` with no session exits at startup,
  and `mcp --headless --demo` is a usage error. It is unconfined.
- **Live** drives the open window, so you watch edits happen. How it connects
  depends on the app's generation:

| App | Live mode | How it works |
|---|---|---|
| EffectCraft | `mcp --bridge 9877` | App launched with `--control 9877` (no token). A `<App> Live.command` launcher lands on your Desktop. |
| PhotoCraft | `mcp --bridge 127.0.0.1:7878 --control-token-file …` | App launched with `--control 7878 --control-token-file <path>` + roots. A `PhotoCraft Live.command` launcher lands on your Desktop. |
| SoundCraft | `mcp --connect 7801` | App launched with `--control 7801` (no token). A `SoundCraft Live.command` launcher lands on your Desktop. Plain `mcp` on CLI 0.21.0 runs a headless engine and never reaches the window (verified Dec 12, 2026). |
| FilmCraft, VectorCraft, all others | Plain `mcp` | The open window is found through the ArtCraft Launcher's **Settings › AI agents › Let AI agents use Craft apps** switch. No port, no token in any config. With the switch off, plain `mcp` just runs headless. |

For the Launcher-switch apps, the installer enables the suite's `AI-MCP` flag
(`~/Library/Application Support/ArtCraft/flags.toml`) so the switch is visible —
but **you** still turn the switch on in the Launcher, once.

## Any MCP server (`--servers-file`)

A standard `mcpServers` JSON file — the same shape Claude Desktop uses:

```json
{ "mcpServers": {
    "filesystem": {
      "command": "npx",
      "args": ["-y", "@modelcontextprotocol/server-filesystem", "/Users/me/Documents"],
      "env": {}
    } } }
```

```bash
bash install-muse-bridge-mcp.sh --servers-file servers.json
```

Every server in the file is registered with the same clients. A generic server
is one entry — no headless/live split, so `--mode` does not apply to it. Bad
entries are skipped with an error and never block the others. Works alone or
together with the apps. Names must not clash with an installed `*Craft.app`.

## Blender

If `Blender.app` is in `/Applications`, the installer connects it via the
free community [mcp-for-blender](https://github.com/ahujasid/blender-mcp)
addon + server: installs `uv` if missing, runs
`uvx mcp-for-blender install-addon`, enables the addon in Blender's
preferences, and registers `uvx mcp-for-blender` with every client.
Proven Dec 14, 2026 on Blender 5.3.1.

Each Blender session, one click is still yours: open Blender, press **N**,
**MCP for Blender → Connect**. Edits then happen live in the open window.
Note the server also ships paid generator tools (`generate_3d`,
`generate_image`, …) — registering spends nothing, but block them in the
bridge panel's "Tools Muse must never use" list if you want them off.

`--no-blender` skips this leg entirely.

## Adobe apps

Adobe's own local MCP is private beta in early 2027 — not installable today.
Until then the available route is free, MIT-licensed community servers:
one stdio server per app, run as `npx -y <package>`, no API key. After
Effects uses `@kumoproductions/mcp-aftereffects` (Node.js 24+); the other
apps use [zachshallbetter/adobe-mcp](https://github.com/zachshallbetter/adobe-mcp)
(Creative MCP, Node.js 18+) and are not yet proven on a real Mac. The installer only registers an Adobe app
that is actually installed on your Mac, and only when `npx` is present.

| App | Server | Tools |
|---|---|---|
| After Effects | `@kumoproductions/mcp-aftereffects` | 11 — needs Node.js 24+, AE 2024–2026; proven on macOS Dec 12, 2026. (`adobe-mcp-aftereffects` was used before; its reads return empty on macOS, so it cannot see the project — do not use it.) |
| Premiere Pro | `adobe-mcp-premiere` | 96 — needs Premiere Pro 25.6+ with its UXP plugin loaded |
| Photoshop | `adobe-mcp-photoshop` | 207 |
| Illustrator | `adobe-mcp-illustrator` | 308 |
| InDesign | `adobe-mcp-indesign` | 423 |

`--no-adobe` skips this leg entirely.

## App support (verified Dec 7, 2026)

Every one of the 16 Craft apps ships a macOS CLI zip named
`<app>-cli-<version>-macos-universal.zip` from `github.com/storytold/<app>`,
so the installer detects future apps the same way — no code change needed as
long as the naming holds. Latest versions checked Dec 7, 2026:

| App | Latest CLI | Live kind |
|---|---|---|
| PhotoCraft | v0.24.2 | bridge + token file |
| VectorCraft | v0.25.2 | Launcher switch |
| FilmCraft | v0.21.1 | Launcher switch |
| LightCraft | v0.22.0 | Launcher switch |
| PdfCraft | v0.23.2 | Launcher switch |
| EffectCraft | v0.26.0 | bridge, no token |
| AniCraft | v0.3.0 | Launcher switch (unverified — headless is the safe bet) |
| DesignCraft | v0.22.0 | Launcher switch (unverified) |
| FigCraft | v0.20.0 | Launcher switch (unverified) |
| TextureCraft | v0.7.0 | Launcher switch (unverified) |
| MaterialCraft | v0.4.1 | Launcher switch (unverified) |
| SoundCraft | v0.21.0 | connect, no token |
| WordCraft | v0.20.2 | Launcher switch (unverified) |
| DeckCraft | v0.20.0 | Launcher switch (unverified) |
| CADCraft | v0.21.0 | Launcher switch (unverified) |
| GridCraft | v0.20.0 | Launcher switch (unverified) |

"Unverified" means only the headless entry is proven by this script's probe;
the live entry is registered as plain `mcp` per the suite-wide convention, but
nobody has watched that app's window move yet. If plain `mcp` doesn't reach
the window for one of those, headless still works — report it and the table
gets corrected.

`Craft Anything` has no CLI release and is skipped with a clear message.

## What is tested

- **FilmCraft, live on a real Mac (Dec 7, 2026):** installed by this script,
  bridge `list-tools` returned 17 tools, live endpoint works.
- **EffectCraft and PhotoCraft, live on a real Mac (Dec 5–7, 2026):** direct
  bridge entries verified, files opened and rendered in the running apps.
- **Modes, generic servers, and Adobe detection:** fixture-tested with fake
  apps and servers (see `TEST-PLAN.md`) — headless/live/both, `--servers-file`
  with good and bad entries, Adobe detection with and without `npx`.
- **SoundCraft, live on a real Mac (Dec 12, 2026):** headless entry with
  automation roots (its CLI rejects `--headless`) and live entry via
  `--connect 7801` both verified; audio imported into the visible window.
- **After Effects, live on a real Mac (Dec 12, 2026):** the
  `@kumoproductions/mcp-aftereffects` leg built and revised real comps.
- **Not yet proven:** a fresh-machine run of this installer end to end, and
  the other Adobe legs. If you run it and something fails, open an issue
  with the output.

## Gotchas it handles (the ones that cost an evening)

1. **The CLI is never inside the `.app`.** Each app's CLI is a separate GitHub
   release zip. The installer resolves the release matching your installed app
   version and falls back to latest.
2. **Quarantine and permissions.** A downloaded CLI won't run until it is
   executable and de-quarantined. The installer does `chmod +x` and
   `xattr -d com.apple.quarantine` on every CLI it installs (copying from
   Downloads does not preserve `+x`).
3. **The token file (PhotoCraft).** The token file is only written when the app
   is launched **with** `--control-token-file <path>`. Launching with
   `--control` alone makes the app invent an in-memory token, and the bridge
   CLI then fails with "token does not match" — or the proxy skips the server
   with "No such file or directory". The launcher the installer writes passes
   the flag, and the bridge restarts **after** the app, because the CLI reads
   the file at server start. Only the token file's *path* goes into configs;
   its contents are never read, printed, or copied.
4. **The bridge restart trap.** `bridge.py start` while the proxy is already
   running is a no-op ("Already running") and does **not** reload config.
   Only `python3 bridge.py restart` (stop + start) reloads it. The installer
   restarts once at the end, only if an entry changed.
5. **The Launcher gateway is stale.** `craft-ai-mcp` caches its app scan and
   can hide newly installed apps. The installer never uses it — every entry is
   a direct CLI entry. If a bridge entry already points at the gateway, it is
   left untouched and the installer says so (delete that entry and re-run to
   switch it to a direct entry).
6. **SoundCraft takes no `--headless` and plain `mcp` is not live.** Its CLI
   0.21.0 rejects `--headless` (the automation roots alone imply headless),
   and plain `mcp` runs a headless engine instead of finding the window.
   Live is `mcp --connect 7801` with the app launched `--control 7801`.
7. **FilmCraft takes no roots.** Its CLI rejects `--automation-*-root` flags,
   so its headless entry is bare. Other apps get roots; if an unknown app's CLI
   rejects them, the installer falls back to bare `--headless` and says so.
8. **Resolve entries are sacred.** The installer never touches `resolve` or
   `resolve-community` in `servers.json`, and backs up every config before
   editing it (`.bak-YYYYMMDD-HHMMSS`, one per file per run).
9. **`.command` files lose `+x` when rewritten.** Every launcher the installer
   writes is `chmod +x`'d immediately.

## Uninstall / remove one app

```bash
bash install-muse-bridge-mcp.sh --remove FilmCraft
```

That removes the app's entries from the Muse Bridge, Claude Desktop, and the
generic snippet, unregisters it from Claude Code, moves its CLI to
`~/.artcraft-mcp-installer/backup/`, and deletes its live launcher. Configs
are backed up first. Restart the Muse Bridge afterwards if a bridge entry
changed (the command is printed). To remove everything, run `--remove` once
per app, then delete `~/.artcraft-mcp-installer/` and
`~/Desktop/artcraft-mcp-servers.json`.

## Files the installer creates

- `/Applications/<app>-cli` — the CLI binary per app.
- `~/.muse-bridge/servers.json` — edited in place (backed up).
- `~/Library/Application Support/Claude/claude_desktop_config.json` — edited in place (backed up).
- `~/Desktop/artcraft-mcp-servers.json` — generic pasteable snippet (kept
  under its old name so re-runs don't orphan the file).
- `~/Desktop/<App> Live.command` — live launchers (EffectCraft, PhotoCraft, SoundCraft).
- `~/.artcraft-mcp-installer/` — state (`<app>.json`, `claude-mcp-commands.sh`, `backup/`).
  Kept under its old name for the same reason — renaming it would make the
  installer re-download CLIs it already installed.
- `~/Library/Application Support/ArtCraft/flags.toml` — `[flags] AI-MCP = true` (created if missing).

## Troubleshooting

- **"No macOS CLI release found"** — the app's repo has no CLI zip for your
  version or latest. Check `github.com/storytold/<app>/releases` by hand; the
  app may not ship an MCP CLI yet. The installer skips it and continues.
- **Bridge shows 404 for a new entry** — the bridge didn't restart. Run
  `cd ~/Desktop/Projects/"Muse MCP Bridge" && python3 bridge.py restart`
  (restart, not start) and check `~/.muse-bridge/bridge.log` for the latest
  start time.
- **PhotoCraft live says "token does not match"** — the app wasn't launched
  with `--control-token-file`. Quit it and double-click
  `PhotoCraft Live.command` instead of opening the app normally.
- **FilmCraft live acts headless** — the Launcher switch is off.
  ArtCraft Launcher › Settings › AI agents › turn on
  "Let AI agents use Craft apps", then open the app.
- **SoundCraft live doesn't reach the window** — the app wasn't launched with
  `--control 7801`. Quit it and double-click `SoundCraft Live.command`
  instead of opening the app normally.
- **Claude Desktop doesn't list the servers** — restart Claude Desktop.
  Config edits only load at startup.
- **`claude mcp add` fails with "already exists"** — the installer removes
  before adding, so this shouldn't happen; if it does, run
  `claude mcp remove <name> --scope user` once by hand and re-run.
