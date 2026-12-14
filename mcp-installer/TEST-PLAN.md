# Test plan — Muse Bridge MCP installer

Test on Matt's Mac only. Nothing here touches Resolve, and every step has a
rollback. Do the steps in order: dry-run, then FilmCraft only, then everything.

## 0. Before you start

- Confirm what is already connected, so a pass/fail is unambiguous:
  - EffectCraft + PhotoCraft: connected (headless and live) since Dec 5–7, 2026.
  - FilmCraft: connected Dec 7, 2026 by this installer (headless `mcp --demo`
    + live plain `mcp`, 17 tools verified on the bridge).
  - SoundCraft: connected Dec 12, 2026 (headless roots + live `--connect 7801`,
    screenshot-verified). The remaining test is a fresh installer run.
- Copy the installer to the Mac (it runs on the Mac, never from the VM):
  `install-muse-bridge-mcp.sh` → e.g. `~/Downloads/` or the bridge repo folder.
- Make it executable: `chmod +x install-muse-bridge-mcp.sh`
- Keep a Terminal window open on the Mac for the whole test — the installer
  prints exactly what it did per app, and failures name the next step.

## 1. Dry-run (changes nothing)

```bash
bash install-muse-bridge-mcp.sh --dry-run
```

Expect: all four apps detected (EffectCraft 0.26.0, PhotoCraft 0.24.2,
FilmCraft 0.21.0, SoundCraft — version from its Info.plist), each CLI release
resolved from GitHub, and a planned headless + live entry per client printed.
Verify afterwards that nothing changed:

```bash
ls ~/.muse-bridge/servers.json.bak-*        # no new backup from a dry run
ls ~/Desktop/artcraft-mcp-servers.json       # must not exist yet
```

If the dry-run resolves a wrong CLI version for any app, stop — the version
resolution is the thing to fix, not the test.

## 2. FilmCraft only (the first real run)

FilmCraft is the safest first app: its headless entry takes no root flags, its
live mode is the plain-`mcp` Launcher-switch route, and nothing else depends
on it.

```bash
bash install-muse-bridge-mcp.sh --apps FilmCraft --yes
```

Expect:
- Downloads `filmcraft-cli-0.21.1-macos-universal.zip` (~103 MB) to a temp dir,
  installs `/Applications/filmcraft-cli`, `chmod +x`, de-quarantined.
  (Matt's app is 0.21.0; the matching 0.21.0 CLI release exists, so the
  installer should pick 0.21.0, not latest. If it picks 0.21.1, note it —
  that's the fallback working, not a failure, but say so.)
- `~/.muse-bridge/servers.json` gains `FilmCraft` (`mcp --demo` — FilmCraft's
  headless form; bare `--headless` exits, `--headless --demo` is a usage
  error) and `FilmCraftLive` (plain `mcp`). `resolve`, `resolve-community`,
  `EffectCraft`, `EffectCraftLive` untouched. One `.bak-*` backup of
  `servers.json` appears. The bridge restarts once at the end.
- Claude Desktop config gains the same two entries (restart Claude Desktop
  to load them). Generic snippet `~/Desktop/artcraft-mcp-servers.json` appears.
- `~/.artcraft-mcp-installer/claude-mcp-commands.sh` has the two
  `claude mcp add --scope user filmcraft…` lines.

Verify FilmCraft headless (via the Muse Bridge, same client used for
PhotoCraft — `client-photocraft.py` pattern with the FilmCraft endpoint):

```bash
python3 ~/workspace/custom-connectors/custom.arteffects/bin/client.py call-tool \
  --name craft_list_apps   # sanity: bridge still answers
```

then list tools on `/servers/FilmCraft/mcp` — expect a tool list (FilmCraft
tools: `command_list`, `media_import`, `render_frame`, `ui_*`, …). A 404 means
the bridge didn't restart — check `~/.muse-bridge/bridge.log` for the latest
start time and re-run `python3 bridge.py restart` from
`~/Desktop/Projects/Muse MCP Bridge` (restart, not start).

Verify FilmCraft live:
1. ArtCraft Launcher › Settings › AI agents › turn ON "Let AI agents use
   Craft apps" (the installer enables the `AI-MCP` flag so the section shows).
2. Open FilmCraft.
3. Call a live-only tool (e.g. `ui_screenshot` / `ui_inspect`) on
   `/servers/FilmCraftLive/mcp` — expect a real screenshot/state, not the
   "window required" error. If it answers headless-style instead, the switch
   is off — that is the fix, not the installer.

## 3. All apps

```bash
bash install-muse-bridge-mcp.sh --yes
```

Expect: EffectCraft and PhotoCraft report "already installed / already
correct" (no re-download, no config change, no bridge restart for them);
SoundCraft installs like FilmCraft did; the summary lists all four as
connected.

Verify SoundCraft: list tools on `/servers/SoundCraft/mcp` (expect
`list_commands`, `execute`, `inspect_session`, `import_audio`, `bounce_mix`,
…) and a screenshot on `/servers/SoundCraftLive/mcp` after launching via
`SoundCraft Live.command` (app `--control 7801`).

Re-run once more and confirm idempotency: every entry reports "already
correct", no new `.bak-*` files appear, no bridge restart happens.

## 4. Remove mode (optional, proves rollback works)

```bash
bash install-muse-bridge-mcp.sh --remove FilmCraft
```

Expect: `FilmCraft` and `FilmCraftLive` gone from `servers.json`, Claude
Desktop config, and the generic snippet; the CLI moved to
`~/.artcraft-mcp-installer/backup/`; configs backed up first. Then re-run
step 2 to put it back.

## Rollback (if anything goes wrong)

1. Restore the backed-up configs (newest `.bak-*` wins):
   ```bash
   cp ~/.muse-bridge/servers.json.bak-<stamp> ~/.muse-bridge/servers.json
   cp ~/Library/Application\ Support/Claude/claude_desktop_config.json.bak-<stamp> \
      ~/Library/Application\ Support/Claude/claude_desktop_config.json
   ```
2. Remove the CLI the installer added: `rm /Applications/<app>-cli`
   (or move it aside — the old one, if any, is in
   `~/.artcraft-mcp-installer/backup/`).
3. Restart the bridge once:
   ```bash
   cd ~/Desktop/Projects/"Muse MCP Bridge" && python3 bridge.py restart
   ```
4. Delete the live launcher from the Desktop if one was written.
5. Tell Rocky what failed (paste the installer's per-app error lines) — the
   fix belongs in the installer, not in a hand edit.

## What was already validated without the Mac

- `bash -n` syntax check: pass.
- Fixture tests on a fake Mac home (fake `*Craft.app` bundles, fake CLIs,
  fake `servers.json` with `resolve`/`resolve-community`/gateway entries,
  fake Claude Desktop config): dry-run changed nothing; the real run
  registered exactly the expected entries (FilmCraft headless with no roots,
  PhotoCraft headless with roots + bridge-token live, SoundCraft headless
  with roots (no `--headless`) + `--connect 7801` live), preserved the Resolve and gateway entries
  and an unrelated Claude Desktop entry, wrote the PhotoCraft live launcher
  with the token-file flag and `+x`, produced correct `claude mcp add`
  commands, and an idempotent re-run changed nothing and created no backups.
  `--remove` removed entries and moved the CLI to backup.
- `--mode` fixture tests (v1.1.0, fake FilmCraft + EffectCraft): `both`
  registered headless + live entries in the bridge config, Claude Desktop
  config, and generic snippet, and wrote the EffectCraft live launcher;
  `headless` registered headless entries only, with no live entries and no
  launcher; `live` and `viewable` registered live entries only, with the
  launcher, and the Claude Code commands file held only the `-live` lines;
  `--mode bogus` failed with a clean usage error.
- NOT validated here (needs the Mac): the real GitHub zip download + unzip,
  Gatekeeper de-quarantine on a real binary, the real bridge restart, and
  live-mode behavior in FilmCraft/SoundCraft windows. That is what steps 2–3
  above are for.

## Blender leg (v1.5.0, added Dec 14, 2026)

- Dry-run with Blender installed: expect "Blender detected", planned uv
  check, `install-addon`, headless addon-enable, and registration lines;
  nothing changed on disk.
- Real run on a Mac with Blender but no addon: uv present or installed,
  addon appears enabled in Blender > Preferences > Add-ons ("MCP for
  Blender"), `Blender` entry in bridge servers.json
  (`~/.local/bin/uvx mcp-for-blender`), bridge restarted.
- In Blender: N panel > MCP for Blender > Connect, then from Muse:
  list-tools on the Blender entry and a scene read. Pass = live scene
  returned. (Proven manually Dec 14, 2026 before the leg was automated;
  the automated path itself still needs one fresh-Mac run.)
- `--no-blender` run: no Blender lines at all.
