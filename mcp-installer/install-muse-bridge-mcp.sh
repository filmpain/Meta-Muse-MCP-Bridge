#!/bin/bash
# install-muse-bridge-mcp.sh — One-click macOS installer for the Muse Bridge.
# It connects MCP servers to Muse's bridge so Muse can drive local apps —
# and registers the same servers with Claude Desktop, Claude Code, or any
# other MCP client as a bonus. Not ArtCraft-only: it connects three kinds of
# servers, free and open source first.
#
# The three sources, in priority order:
#   1. ArtCraft apps (auto-detected in /Applications). For each *Craft.app:
#        - Reads the app version from Info.plist.
#        - Resolves the matching CLI release from github.com/storytold/<app>
#          (falls back to the latest release), downloads the macOS CLI zip
#          with curl to a temp dir ON THIS MAC, unzips it, installs it to
#          /Applications/<app>-cli, chmod +x, de-quarantines it, and verifies
#          `<cli> mcp --help` runs.
#        - Registers the CLI as an MCP server for every client you asked for:
#          Muse Bridge (~/.muse-bridge/servers.json): a headless entry
#          (automation roots; per-app form) and a live entry, then one
#          bridge restart at the end if anything changed; Claude Desktop
#          (claude_desktop_config.json): same two entries; Claude Code:
#          prints `claude mcp add` commands and runs them if `claude` is on
#          PATH (or with --yes); a generic mcp-servers.json snippet on the
#          Desktop for any other client.
#        --mode filters which entries are registered (default both):
#          both     — headless + live (viewable) entries, as above.
#          headless — headless entries only; no live entries, no Live launchers.
#          live     — live (viewable) entries only; "live", "realtime", and
#                      "viewable" all work. Live means the app window is open
#                      and you watch the edits happen in realtime.
#        Writes a `<App> Live.command` launcher on the Desktop for apps whose
#        live mode needs a control port (EffectCraft, PhotoCraft, SoundCraft)
#        — live/both only.
#   2. Any MCP server: --servers-file <file.json> registers every server in a
#      standard mcpServers JSON file (the same shape Claude Desktop uses:
#      {"mcpServers": {"name": {"command": "...", "args": [...],
#      "env": {...}}}}) with the same clients. A generic server is one entry
#      — no headless/live split, so --mode does not apply to it.
#      --servers-file works alone or together with the apps; names must not
#      clash with an installed *Craft.app.
#   3. Adobe apps, if installed: detected Adobe apps (After Effects, Premiere
#      Pro, Photoshop, Illustrator, InDesign) get the free, MIT-licensed
#      community MCP servers from zachshallbetter/adobe-mcp, run as
#      `npx -y adobe-mcp-<app>` (Node.js 18+ required). Adobe's own local MCP
#      is private beta in early 2027 and not installable yet.
#      --no-adobe skips this leg entirely.
#   4. Blender, if installed: the free community mcp-for-blender addon +
#      server (run via uvx). The installer installs uv if needed, installs
#      and enables the addon, and registers the server. One manual click
#      remains per Blender session: N panel > MCP for Blender > Connect.
#      --no-blender skips this leg entirely. Proven Dec 14, 2026.
#
# Idempotent: safe to re-run. Apps whose CLI is already installed at the matching
# version are skipped; a newer app version upgrades its CLI. Every config file is
# backed up before it is edited. Existing Resolve bridge entries are never touched.
# The ArtCraft Launcher gateway (craft-ai-mcp) is deliberately NOT used: it caches
# a stale app scan and can hide newly installed apps. Every entry here is direct.
#
# Usage:
#   bash install-muse-bridge-mcp.sh [--root DIR] [--apps "FilmCraft SoundCraft"]
#     [--clients bridge,claude-desktop,claude-code,generic]
#     [--mode headless|live|both] [--servers-file servers.json] [--no-adobe] [--no-blender]
#     [--dry-run] [--force] [--yes] [--remove AppName] [--bridge-dir DIR] [--help]
#
# macOS only (Apple Silicon and Intel). Free/open-source only; no paid services,
# no new accounts. Never prints secrets or token contents — only token file paths.
#
# State kept from the old name for compatibility: ~/.artcraft-mcp-installer
# (installed-CLI records) and ~/Desktop/artcraft-mcp-servers.json (the generic
# snippet). Renaming them would make the installer re-download CLIs it already
# installed, so they keep their names.
#
# Testing hooks (env vars, for --dry-run fixtures only):
#   ARTCRAFT_APPS_DIR, ARTCRAFT_BRIDGE_CONFIG, ARTCRAFT_CLAUDE_DESKTOP_CONFIG,
#   ARTCRAFT_DESKTOP_DIR, ARTCRAFT_STATE_DIR
set -euo pipefail

VERSION="1.5.0"
APPS_DIR="${ARTCRAFT_APPS_DIR:-/Applications}"
BRIDGE_CONFIG="${ARTCRAFT_BRIDGE_CONFIG:-$HOME/.muse-bridge/servers.json}"
BRIDGE_DIR="${ARTCRAFT_BRIDGE_DIR:-$HOME/Desktop/Projects/Muse MCP Bridge}"
CLAUDE_DESKTOP_CONFIG="${ARTCRAFT_CLAUDE_DESKTOP_CONFIG:-$HOME/Library/Application Support/Claude/claude_desktop_config.json}"
DESKTOP_DIR="${ARTCRAFT_DESKTOP_DIR:-$HOME/Desktop}"
STATE_DIR="${ARTCRAFT_STATE_DIR:-$HOME/.artcraft-mcp-installer}"
LAUNCHER_FLAGS="$HOME/Library/Application Support/ArtCraft/flags.toml"

ROOT_DIR="$HOME/Desktop/Projects"
CLIENTS="bridge,claude-desktop,claude-code,generic"
MODE="both"
ADOBE=1
BLENDER=1
SERVERS_FILE=""
APPS_FILTER=""
DRY_RUN=0
FORCE=0
YES=0
REMOVE_APP=""
BRIDGE_CHANGED=0
GENERIC_OK=0
GENERIC_FAILED=0
ADOBE_OK=0
ADOBE_FAILED=0
BLENDER_OK=0
BLENDER_FAILED=0
GENERIC_SNIPPET="$DESKTOP_DIR/artcraft-mcp-servers.json"

# ---------------------------------------------------------------------------
# Per-app live-mode table (verified against each app's own docs, Dec 7 2026).
# Implemented as case functions (not associative arrays) so the script also
# runs on macOS's stock bash 3.2. Kinds:
#   bridge        — live = `<cli> mcp --bridge <port>`; app launched with
#                   `--control <port>`; no token (EffectCraft 9877).
#   bridge-token  — live = `<cli> mcp --bridge 127.0.0.1:<port>
#                   --control-token-file <token>`; the app must be launched WITH
#                   `--control-token-file <token>` or it invents an in-memory token
#                   and the bridge CLI fails (PhotoCraft 7878).
#   connect       — live = `<cli> mcp --connect <port>`; app launched with
#                   `--control <port>`; no token (SoundCraft 7801, verified
#                   Dec 12 2026: plain `mcp` on CLI 0.21.0 runs a headless
#                   engine and never reaches the window).
#   launcher      — live = plain `<cli> mcp`; the open window is found through
#                   the Launcher's AI-agents switch (agent-connection.json).
#                   No port, no token in the config. (FilmCraft, VectorCraft
#                   and every other current Craft app.)
#   none          — TODO: live mode not verified for this app; headless only.
# ROOTS_SUPPORTED=no means the CLI rejects --automation-*-root flags
# (FilmCraft: "there are no folder-confinement flags yet").
# ---------------------------------------------------------------------------
live_kind_for() {
  case "$1" in
    effectcraft) echo bridge ;;
    photocraft) echo bridge-token ;;
    soundcraft) echo connect ;;
    *) echo launcher ;;
  esac
}
live_port_for() {
  case "$1" in
    effectcraft) echo 9877 ;;
    photocraft) echo 7878 ;;
    soundcraft) echo 7801 ;;
    *) echo "" ;;
  esac
}
roots_supported_for() {
  case "$1" in
    filmcraft) echo no ;;
    *) echo yes ;;
  esac
}
# Token file paths are only needed for bridge-token apps. The CONTENTS of a
# token file are a secret and are never read, printed, or copied by this script.
token_file_for() {
  case "$1" in
    photocraft) printf '%s' "$HOME/Library/Application Support/Photocraft/agent-control.token" ;;
    *) printf '%s' "" ;;
  esac
}

# ---------------------------------------------------------------------------
# Logging / helpers
# ---------------------------------------------------------------------------
log()   { printf '[muse-bridge] %s\n' "$*"; }
warn()  { printf '[muse-bridge] WARNING: %s\n' "$*" >&2; }
err()   { printf '[muse-bridge] ERROR: %s\n' "$*" >&2; }
dry()   { if [[ "$DRY_RUN" -eq 1 ]]; then printf '[dry-run] %s\n' "$*"; return 0; fi; return 1; }

# run_cmd: in dry-run mode, print the command instead of running it.
run_cmd() {
  if [[ "$DRY_RUN" -eq 1 ]]; then printf '[dry-run] would run: %s\n' "$*"; return 0; fi
  "$@"
}

BACKED_UP_FILES=""

backup_file() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  # One backup per file per run — re-running the installer for several apps
  # should not litter the folder with identical backups.
  case " $BACKED_UP_FILES " in *" $file "*) return 0 ;; esac
  BACKED_UP_FILES="$BACKED_UP_FILES $file"
  local stamp; stamp="$(date +%Y%m%d-%H%M%S)"
  local backup="${file}.bak-${stamp}"
  if dry "back up $file -> $backup"; then return 0; fi
  cp -p "$file" "$backup"
  log "Backed up $file -> $backup"
}

# json_set_server <config> <section> <name> <command> <args-json>
# Merges one MCP server entry into a JSON config, preserving everything else.
# section is "servers" (Muse Bridge) or "mcpServers" (Claude Desktop / generic).
# Returns 0 if the entry was added/changed, 1 if it was already identical.
# Optional 6th arg: env as a JSON object (default {}). A non-empty env is
# written into the entry; an empty env preserves a pre-existing one.
json_set_server() {
  local config="$1" section="$2" name="$3" command="$4" args_json="$5"
  # NOTE: do NOT write this as ${6:-{}} — bash ends the expansion at the
  # first } inside the default, appending a literal } to a set $6.
  local env_json="${6-}"
  [[ -z "$env_json" ]] && env_json="{}"
  local tmp; tmp="$(mktemp)"
  ARTCRAFT_CFG="$config" ARTCRAFT_SECTION="$section" ARTCRAFT_NAME="$name" \
  ARTCRAFT_CMD="$command" ARTCRAFT_ARGS="$args_json" ARTCRAFT_ENV="$env_json" python3 - "$tmp" <<'PYEOF'
import json, os, sys
cfg_path = os.environ["ARTCRAFT_CFG"]
section = os.environ["ARTCRAFT_SECTION"]
name = os.environ["ARTCRAFT_NAME"]
cmd = os.environ["ARTCRAFT_CMD"]
args = json.loads(os.environ["ARTCRAFT_ARGS"])
env = json.loads(os.environ.get("ARTCRAFT_ENV", "{}") or "{}")
try:
    with open(cfg_path) as f:
        data = json.load(f)
except (FileNotFoundError, json.JSONDecodeError):
    data = {}
if section == "servers":
    # Muse Bridge: entries carry a macOS command block.
    entry = {"macos": {"command": cmd, "args": args},
             "blockTools": [], "disabled": False, "env": env}
    data.setdefault("servers", {})
    old = data["servers"].get(name)
    # Preserve a pre-existing non-empty env/blockTools on update.
    if isinstance(old, dict):
        for k in ("env", "blockTools"):
            if old.get(k) and not entry.get(k):
                entry[k] = old[k]
else:
    entry = {"command": cmd, "args": args}
    if env:
        entry["env"] = env
    data.setdefault("mcpServers", {})
    old = data.get("mcpServers", {}).get(name)
    if isinstance(old, dict) and old.get("env") and not env:
        entry["env"] = old["env"]
changed = (old != entry)
if section == "servers":
    data["servers"][name] = entry
else:
    data["mcpServers"][name] = entry
with open(sys.argv[1], "w") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
sys.exit(0 if changed else 1)
PYEOF
  local rc=$?
  if [[ "$rc" -eq 0 ]]; then
    if dry "set $section/$name in $config"; then rm -f "$tmp"; return 0; fi
    # Back up only when something is actually about to change, so a
    # no-change re-run leaves no backup litter behind.
    backup_file "$config"
    mv "$tmp" "$config"
    return 0
  fi
  rm -f "$tmp"
  return 1
}

# json_remove_server <config> <section> <name> — returns 0 if something removed.
json_remove_server() {
  local config="$1" section="$2" name="$3"
  [[ -f "$config" ]] || return 1
  local tmp; tmp="$(mktemp)"
  ARTCRAFT_CFG="$config" ARTCRAFT_SECTION="$section" ARTCRAFT_NAME="$name" python3 - "$tmp" <<'PYEOF'
import json, os, sys
cfg_path = os.environ["ARTCRAFT_CFG"]
section = os.environ["ARTCRAFT_SECTION"]
name = os.environ["ARTCRAFT_NAME"]
with open(cfg_path) as f:
    data = json.load(f)
bucket = data.get(section, {})
if name not in bucket:
    sys.exit(1)
del bucket[name]
with open(sys.argv[1], "w") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
sys.exit(0)
PYEOF
  local rc=$?
  if [[ "$rc" -eq 0 ]]; then
    if dry "remove $section/$name from $config"; then rm -f "$tmp"; return 0; fi
    mv "$tmp" "$config"
    return 0
  fi
  rm -f "$tmp"
  return 1
}

# json_get_command <config> <section> <name> — prints the entry's command or "".
json_get_command() {
  local config="$1" section="$2" name="$3"
  [[ -f "$config" ]] || { printf ''; return 0; }
  ARTCRAFT_CFG="$config" ARTCRAFT_SECTION="$section" ARTCRAFT_NAME="$name" python3 - <<'PYEOF' 2>/dev/null || true
import json, os
cfg_path = os.environ["ARTCRAFT_CFG"]
section = os.environ["ARTCRAFT_SECTION"]
name = os.environ["ARTCRAFT_NAME"]
try:
    with open(cfg_path) as f:
        data = json.load(f)
except Exception:
    print("")
    raise SystemExit
entry = data.get(section, {}).get(name, {})
if section == "servers":
    print(entry.get("macos", {}).get("command", ""))
else:
    print(entry.get("command", ""))
PYEOF
}

usage() {
  sed -n '2,32p' "$0"
  exit 0
}

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------
while [[ $# -gt 0 ]]; do
  case "$1" in
    --root) ROOT_DIR="$2"; shift 2 ;;
    --root=*) ROOT_DIR="${1#--root=}"; shift ;;
    --apps) APPS_FILTER="$2"; shift 2 ;;
    --apps=*) APPS_FILTER="${1#--apps=}"; shift ;;
    --clients) CLIENTS="$2"; shift 2 ;;
    --clients=*) CLIENTS="${1#--clients=}"; shift ;;
    --mode) MODE="$2"; shift 2 ;;
    --mode=*) MODE="${1#--mode=}"; shift ;;
    --servers-file) SERVERS_FILE="$2"; shift 2 ;;
    --servers-file=*) SERVERS_FILE="${1#--servers-file=}"; shift ;;
    --no-adobe) ADOBE=0; shift ;;
    --no-blender) BLENDER=0; shift ;;
    --bridge-dir) BRIDGE_DIR="$2"; shift 2 ;;
    --bridge-dir=*) BRIDGE_DIR="${1#--bridge-dir=}"; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    --force) FORCE=1; shift ;;
    --yes) YES=1; shift ;;
    --remove) REMOVE_APP="$2"; shift 2 ;;
    --remove=*) REMOVE_APP="${1#--remove=}"; shift ;;
    -h|--help) usage ;;
    *) err "Unknown option: $1 (try --help)"; exit 2 ;;
  esac
done

want_client() {
  case ",$CLIENTS," in *",$1,"*) return 0 ;; *) return 1 ;; esac
}

# --mode: which entries to register. "realtime" and "viewable" are aliases for
# "live" — live means the app window is open and you watch the edits happen.
case "$MODE" in
  realtime|real-time|real_time|viewable) MODE="live" ;;
  headless|live|both) ;;
  *) err "Unknown --mode: $MODE (use headless, live/realtime/viewable, or both)"; exit 2 ;;
esac

# ---------------------------------------------------------------------------
# GitHub release resolution (read-only; needs no auth, honors GITHUB_TOKEN)
# ---------------------------------------------------------------------------
gh_api() {
  local url="$1"
  if [[ -n "${GITHUB_TOKEN:-}" ]]; then
    curl -fsSL -H "Authorization: Bearer $GITHUB_TOKEN" -H "Accept: application/vnd.github+json" "$url"
  else
    curl -fsSL -H "Accept: application/vnd.github+json" "$url"
  fi
}

# resolve_cli_asset <repo> <app_version>
# Prints "<tag> <asset_name> <download_url>" for the matching macOS CLI zip.
# Prefers the release tagged v<app_version>; falls back to the latest release.
resolve_cli_asset() {
  local repo="$1" appver="$2"
  local lower; lower="$(printf '%s' "$repo" | tr '[:upper:]' '[:lower:]')"
  local json tag name url
  for endpoint in "releases/tags/v${appver}" "releases/latest"; do
    json="$(gh_api "https://api.github.com/repos/storytold/${repo}/${endpoint}" 2>/dev/null || true)"
    [[ -n "$json" ]] || continue
    read -r tag name url <<<"$(printf '%s' "$json" | python3 -c "
import json, sys
d = json.load(sys.stdin)
want = '${lower}-cli-'
for a in d.get('assets', []) or []:
    n = a.get('name', '')
    if n.startswith(want) and 'macos' in n and n.endswith('.zip'):
        print(d.get('tag_name', ''), n, a.get('browser_download_url', ''))
        break
" 2>/dev/null)"
    if [[ -n "${name:-}" ]]; then printf '%s %s %s\n' "$tag" "$name" "$url"; return 0; fi
  done
  return 1
}

# ---------------------------------------------------------------------------
# CLI install
# ---------------------------------------------------------------------------
app_version() {
  local app_path="$1"
  local v
  v="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' \
    "$app_path/Contents/Info.plist" 2>/dev/null || true)"
  if [[ -z "$v" ]]; then
    # Fallback for systems without PlistBuddy (and fixture tests).
    v="$(python3 -c "
import plistlib, sys
with open('$app_path/Contents/Info.plist', 'rb') as f:
    print(plistlib.load(f).get('CFBundleShortVersionString', 'unknown'))
" 2>/dev/null || echo "unknown")"
  fi
  printf '%s' "${v:-unknown}"
}

# probe_server <cli> [args...] — returns 0 if the MCP server starts cleanly.
# Exit 0 (clean EOF) or 124 (still running when the timeout hit) = OK.
# Exit 2 = usage error (e.g. a flag this CLI does not accept).
probe_server() {
  local cli="$1"; shift
  local rc=0
  # Keep stdin open: a server fed immediate EOF (</dev/null) exits at once and
  # looks dead even when healthy. sleep holds the pipe open; a healthy server
  # is still running when timeout kills it at 8s (rc 124 = pass). A server
  # that errors out exits early with its own non-zero code (rc != 0/124).
  ( sleep 8 ) | timeout 8 "$cli" "$@" >/dev/null 2>&1 || rc=$?
  [[ "$rc" -eq 0 || "$rc" -eq 124 ]]
}

install_cli() {
  local app_name="$1" app_path="$2" appver="$3"
  local lower; lower="$(printf '%s' "$app_name" | tr '[:upper:]' '[:lower:]')"
  local cli_path="$APPS_DIR/${lower}-cli"
  local state_file="$STATE_DIR/${lower}.json"

  # Already installed at the matching version? Skip unless --force.
  if [[ -x "$cli_path" && "$FORCE" -eq 0 && -f "$state_file" ]]; then
    local recorded
    recorded="$(python3 -c "import json; print(json.load(open('$state_file')).get('app_version',''))" 2>/dev/null || echo "")"
    if [[ "$recorded" == "$appver" ]] && probe_server "$cli_path" mcp --help; then
      log "$app_name: CLI already installed ($cli_path) at app version $appver — skipping download."
      return 0
    fi
  fi

  log "$app_name: resolving CLI release for app version $appver..."
  local resolved
  if ! resolved="$(resolve_cli_asset "$lower" "$appver")"; then
    err "$app_name: no macOS CLI release found in storytold/$lower (checked v$appver and latest). Skipping this app — it may not ship an MCP CLI yet."
    return 1
  fi
  local tag asset url
  read -r tag asset url <<<"$resolved"
  log "$app_name: CLI release $tag — $asset"

  local tmpdir; tmpdir="$(mktemp -d)"
  local zip_path="$tmpdir/$asset"
  if dry "download $url -> $zip_path, unzip, install to $cli_path"; then
    rm -rf "$tmpdir"; return 0
  fi
  log "$app_name: downloading (~100 MB, this takes a bit)..."
  if ! curl -fL --progress-bar -o "$zip_path" "$url"; then
    err "$app_name: download failed. Check your connection and re-run; nothing was changed."
    rm -rf "$tmpdir"; return 1
  fi
  if ! unzip -t -q "$zip_path" >/dev/null 2>&1; then
    err "$app_name: downloaded zip failed its integrity check — deleted, nothing installed. Re-run to retry."
    rm -rf "$tmpdir"; return 1
  fi
  unzip -q -o "$zip_path" -d "$tmpdir"
  # The binary lives inside a top-level folder in the zip
  # (e.g. filmcraft-cli-0.21.0-macos-universal/filmcraft-cli), never at the root.
  local staged
  staged="$(find "$tmpdir" -type f -name "${lower}-cli" 2>/dev/null | head -n 1)"
  if [[ -z "$staged" || ! -f "$staged" ]]; then
    err "$app_name: zip did not contain ${lower}-cli as expected. Nothing installed."
    rm -rf "$tmpdir"; return 1
  fi
  # Back up the old CLI instead of deleting it.
  if [[ -e "$cli_path" ]]; then
    mkdir -p "$STATE_DIR/backup"
    local bak="$STATE_DIR/backup/${lower}-cli.$(date +%Y%m%d-%H%M%S)"
    mv "$cli_path" "$bak"
    log "$app_name: old CLI moved to $bak"
  fi
  cp "$staged" "$cli_path"
  chmod +x "$cli_path"
  # De-quarantine: Gatekeeper would otherwise refuse to run a downloaded binary.
  xattr -d com.apple.quarantine "$cli_path" 2>/dev/null || true
  rm -rf "$tmpdir"
  if ! probe_server "$cli_path" mcp --help; then
    err "$app_name: installed CLI does not run ($cli_path mcp --help failed). The old CLI is in $STATE_DIR/backup if you need it back."
    return 1
  fi
  mkdir -p "$STATE_DIR"
  python3 -c "import json; json.dump({'app': '$app_name', 'app_version': '$appver', 'cli_asset': '$asset', 'cli_tag': '$tag'}, open('$state_file','w'), indent=2)"
  log "$app_name: CLI installed at $cli_path ($tag)."
  return 0
}

# headless_args <app-lower> — the headless server args for this app.
# FilmCraft's headless form is exactly `mcp --demo` (its docs/agents.md: the
# repo registers its headless server that way). `mcp --headless` with no session
# exits at startup, and `mcp --headless --demo` is a usage error — both were
# verified failing on the bridge Dec 7 2026. FilmCraft also rejects
# --automation-*-root flags. SoundCraft's CLI rejects `--headless` outright
# ("unexpected argument '--headless'", CLI 0.21.0, verified Dec 12 2026); the
# automation roots alone imply headless. Every other app takes
# `mcp --headless` + roots.
headless_args() {
  local lower="$1"
  if [[ "$lower" == "filmcraft" ]]; then
    printf '%s' '["mcp", "--demo"]'
  elif [[ "$lower" == "soundcraft" ]]; then
    python3 -c "import json; print(json.dumps(['mcp', '--automation-read-root', '$ROOT_DIR', '--automation-write-root', '$ROOT_DIR']))"
  elif [[ "$(roots_supported_for "$lower")" == "no" ]]; then
    printf '%s' '["mcp", "--headless"]'
  else
    python3 -c "import json; print(json.dumps(['mcp', '--headless', '--automation-read-root', '$ROOT_DIR', '--automation-write-root', '$ROOT_DIR']))"
  fi
}

# live_args <app-lower> — the live server args for this app, or "" if none.
live_args() {
  local lower="$1"
  case "$(live_kind_for "$lower")" in
    bridge)
      python3 -c "import json; print(json.dumps(['mcp', '--bridge', '$(live_port_for "$lower")']))" ;;
    bridge-token)
      local token; token="$(token_file_for "$lower")"
      ARTCRAFT_TOKEN="$token" ARTCRAFT_PORT="$(live_port_for "$lower")" python3 -c "
import json, os
print(json.dumps(['mcp', '--bridge', '127.0.0.1:' + os.environ['ARTCRAFT_PORT'], '--control-token-file', os.environ['ARTCRAFT_TOKEN']]))
" ;;
    connect)
      python3 -c "import json; print(json.dumps(['mcp', '--connect', '$(live_port_for "$lower")']))" ;;
    launcher)
      printf '%s' '["mcp"]' ;;
    none)
      printf '%s' '' ;;
  esac
}

# ---------------------------------------------------------------------------
# Client registration
# ---------------------------------------------------------------------------
register_bridge() {
  local app_name="$1" cli_path="$2" hargs="$3" largs="$4"
  [[ -f "$BRIDGE_CONFIG" ]] || { warn "Muse Bridge config not found at $BRIDGE_CONFIG — skipping bridge registration."; return 1; }

  # Never touch the Resolve entries. The gateway entry is also preserved: if
  # an entry already points at craft-ai-mcp, leave it and say so.
  local existing_cmd
  existing_cmd="$(json_get_command "$BRIDGE_CONFIG" "servers" "$app_name")"
  if [[ "$existing_cmd" == *craft-ai-mcp* ]]; then
    log "$app_name: bridge entry already points at the Launcher gateway — left untouched (gateway can hide new apps; delete that entry and re-run to switch it to a direct CLI entry)."
    return 0
  fi

  if [[ -n "$hargs" ]]; then
    if json_set_server "$BRIDGE_CONFIG" "servers" "$app_name" "$cli_path" "$hargs"; then
      log "$app_name: bridge headless entry set."
      BRIDGE_CHANGED=1
    else
      log "$app_name: bridge headless entry already correct."
    fi
  fi
  if [[ -n "$largs" ]]; then
    if json_set_server "$BRIDGE_CONFIG" "servers" "${app_name}Live" "$cli_path" "$largs"; then
      log "$app_name: bridge live entry set (${app_name}Live)."
      BRIDGE_CHANGED=1
    else
      log "$app_name: bridge live entry already correct."
    fi
  fi
  return 0
}

register_claude_desktop() {
  local app_name="$1" cli_path="$2" hargs="$3" largs="$4"
  [[ -f "$CLAUDE_DESKTOP_CONFIG" ]] || { warn "Claude Desktop config not found at $CLAUDE_DESKTOP_CONFIG — skipping (is Claude Desktop installed?)."; return 1; }
  if [[ -n "$hargs" ]]; then
    if json_set_server "$CLAUDE_DESKTOP_CONFIG" "mcpServers" "$app_name" "$cli_path" "$hargs"; then
      log "$app_name: Claude Desktop headless entry set."
    else
      log "$app_name: Claude Desktop headless entry already correct."
    fi
  fi
  if [[ -n "$largs" ]]; then
    if json_set_server "$CLAUDE_DESKTOP_CONFIG" "mcpServers" "${app_name}Live" "$cli_path" "$largs"; then
      log "$app_name: Claude Desktop live entry set."
    else
      log "$app_name: Claude Desktop live entry already correct."
    fi
  fi
  log "$app_name: restart Claude Desktop for the new entries to load."
  return 0
}

# claude_code_commands <app-lower> <cli> <hargs> <largs> — prints the commands,
# and runs them (after confirmation) if `claude` exists.
claude_code_commands() {
  local lower="$1" cli_path="$2" hargs="$3" largs="$4"
  # harr/larr hold the server argv (after the CLI path); the echoed commands
  # use shlex quoting so paths with spaces survive copy-paste.
  local -a harr=() larr=()
  local hline lline
  hline=""
  if [[ -n "$hargs" ]]; then
    read -ra harr <<<"$(python3 -c "import json,sys; print(' '.join(json.loads(sys.argv[1])))" "$hargs")"
    hline="$(python3 -c "import json, shlex, sys; print(shlex.join([sys.argv[1]] + json.loads(sys.argv[2])))" "$cli_path" "$hargs")"
  fi
  lline=""
  if [[ -n "$largs" ]]; then
    read -ra larr <<<"$(python3 -c "import json,sys; print(' '.join(json.loads(sys.argv[1])))" "$largs")"
    lline="$(python3 -c "import json, shlex, sys; print(shlex.join([sys.argv[1]] + json.loads(sys.argv[2])))" "$cli_path" "$largs")"
  fi
  if dry "append Claude Code commands for $lower to $STATE_DIR/claude-mcp-commands.sh:"; then
    [[ -n "$hline" ]] && printf '[dry-run]   claude mcp add --scope user %s -- %s\n' "$lower" "$hline"
    [[ -n "$lline" ]] && printf '[dry-run]   claude mcp add --scope user %s-live -- %s\n' "$lower" "$lline"
  else
  {
    if [[ -n "$hline" ]]; then
      echo "claude mcp remove ${lower} --scope user 2>/dev/null || true"
      echo "claude mcp add --scope user ${lower} -- ${hline}"
    fi
    if [[ -n "$lline" ]]; then
      echo "claude mcp remove ${lower}-live --scope user 2>/dev/null || true"
      echo "claude mcp add --scope user ${lower}-live -- ${lline}"
    fi
  } >> "$STATE_DIR/claude-mcp-commands.sh"
  fi
  log "$lower: Claude Code commands written to $STATE_DIR/claude-mcp-commands.sh"
  if ! command -v claude >/dev/null 2>&1; then
    warn "Claude Code CLI ('claude') not found — commands printed above; run them once it is installed."
    return 0
  fi
  if [[ "$YES" -eq 0 && "$DRY_RUN" -eq 0 ]]; then
    read -r -p "Run the Claude Code registration commands now? [y/N] " answer
    [[ "$answer" =~ ^[Yy]$ ]] || { log "Skipped Claude Code registration (commands saved)."; return 0; }
  fi
  if dry "run claude mcp add for $lower"; then return 0; fi
  if [[ -n "$hline" ]]; then
    claude mcp remove "$lower" --scope user 2>/dev/null || true
    claude mcp add --scope user "$lower" -- "$cli_path" "${harr[@]}" || warn "claude mcp add failed for $lower"
  fi
  if [[ -n "$largs" ]]; then
    claude mcp remove "${lower}-live" --scope user 2>/dev/null || true
    claude mcp add --scope user "${lower}-live" -- "$cli_path" "${larr[@]}" || warn "claude mcp add failed for ${lower}-live"
  fi
  return 0
}

# add_generic_snippet <app_name> <cli> <hargs> <largs> — merges into the
# pasteable snippet file (mcpServers object any stdio client can consume).
add_generic_snippet() {
  local app_name="$1" cli_path="$2" hargs="$3" largs="$4"
  if [[ ! -f "$GENERIC_SNIPPET" ]]; then
    if dry "create generic snippet file $GENERIC_SNIPPET"; then return 0; fi
    mkdir -p "$(dirname "$GENERIC_SNIPPET")"
    echo '{"mcpServers": {}}' > "$GENERIC_SNIPPET"
  fi
  [[ -n "$hargs" ]] && json_set_server "$GENERIC_SNIPPET" "mcpServers" "$app_name" "$cli_path" "$hargs" || true
  [[ -n "$largs" ]] && json_set_server "$GENERIC_SNIPPET" "mcpServers" "${app_name}Live" "$cli_path" "$largs" || true
  return 0
}

# ---------------------------------------------------------------------------
# Any MCP server, not just ArtCraft (--servers-file)
# ---------------------------------------------------------------------------
# A generic stdio MCP server is one entry — no headless/live split, so --mode
# does not apply to it. The servers file uses the standard mcpServers JSON
# shape (the same shape Claude Desktop uses), e.g.:
#   { "mcpServers": {
#       "filesystem": {
#         "command": "npx",
#         "args": ["-y", "@modelcontextprotocol/server-filesystem", "/Users/me/Documents"],
#         "env": {}
#       } } }
# Names must not clash with an installed *Craft.app (or its Live entry).

# register_generic_server <name> <command> <args_json> [env_json]
register_generic_server() {
  local name="$1" command="$2" args_json="$3"
  # NOTE: do NOT write this as ${4:-{}} — bash ends the expansion at the
  # first } inside the default, appending a literal } to a set $4.
  local env_json="${4-}"
  [[ -z "$env_json" ]] && env_json="{}"
  # Warn (don't fail) when the command can't run: a bare name missing from
  # PATH, or a path that isn't executable.
  if [[ "$command" == */* ]]; then
    [[ -x "$command" ]] || warn "$name: command $command is not executable — registering anyway; fix the path if the server fails to start."
  else
    command -v "$command" >/dev/null 2>&1 || warn "$name: command $command not found on PATH — registering anyway; install it or fix PATH if the server fails to start."
  fi
  if [[ -d "$APPS_DIR/${name}.app" ]]; then
    warn "$name: this name matches an installed *Craft.app — the generic entry will overwrite that app's entry. Rename the server if that wasn't intended."
  fi
  if want_client bridge; then
    if [[ -f "$BRIDGE_CONFIG" ]]; then
      if json_set_server "$BRIDGE_CONFIG" "servers" "$name" "$command" "$args_json" "$env_json"; then
        log "$name: bridge entry set."
        BRIDGE_CHANGED=1
      else
        log "$name: bridge entry already correct."
      fi
    else
      warn "Muse Bridge config not found at $BRIDGE_CONFIG — skipping bridge registration for $name."
    fi
  fi
  if want_client claude-desktop; then
    if [[ -f "$CLAUDE_DESKTOP_CONFIG" ]]; then
      if json_set_server "$CLAUDE_DESKTOP_CONFIG" "mcpServers" "$name" "$command" "$args_json" "$env_json"; then
        log "$name: Claude Desktop entry set."
      else
        log "$name: Claude Desktop entry already correct."
      fi
    else
      warn "Claude Desktop config not found at $CLAUDE_DESKTOP_CONFIG — skipping $name (is Claude Desktop installed?)."
    fi
  fi
  if want_client claude-code; then
    local cmdline envflags
    cmdline="$(python3 -c "import json, shlex, sys; print(shlex.join([sys.argv[1]] + json.loads(sys.argv[2])))" "$command" "$args_json")"
    envflags="$(python3 -c "
import json, shlex, sys
env = json.loads(sys.argv[1])
print(' '.join('-e ' + shlex.quote(k + '=' + str(v)) for k, v in env.items()))
" "$env_json")"
    if dry "append Claude Code command for $name to $STATE_DIR/claude-mcp-commands.sh:"; then
      printf '[dry-run]   claude mcp add --scope user %s %s -- %s\n' "$name" "$envflags" "$cmdline"
    else
      {
        echo "claude mcp remove ${name} --scope user 2>/dev/null || true"
        # shellcheck disable=SC2086
        echo "claude mcp add --scope user ${name} ${envflags} -- ${cmdline}"
      } >> "$STATE_DIR/claude-mcp-commands.sh"
      log "$name: Claude Code command written to $STATE_DIR/claude-mcp-commands.sh"
    fi
    if command -v claude >/dev/null 2>&1; then
      local run_it=0
      if [[ "$DRY_RUN" -eq 1 ]]; then
        dry "run claude mcp add for $name"
      elif [[ "$YES" -eq 1 ]]; then
        run_it=1
      else
        read -r -p "Run the Claude Code registration command for $name now? [y/N] " answer
        if [[ "$answer" =~ ^[Yy]$ ]]; then run_it=1; else log "Skipped Claude Code registration for $name (command saved)."; fi
      fi
      if [[ "$run_it" -eq 1 ]]; then
        local -a cargv=()
        while IFS= read -r line; do cargv+=("$line"); done < <(python3 -c "import json,sys; [print(a) for a in json.loads(sys.argv[1])]" "$args_json")
        local -a eargv=()
        while IFS= read -r line; do eargv+=("$line"); done < <(python3 -c "
import json, sys
env = json.loads(sys.argv[1])
for k, v in env.items():
    print('-e'); print(k + '=' + str(v))
" "$env_json")
        claude mcp remove "$name" --scope user 2>/dev/null || true
        claude mcp add --scope user "$name" "${eargv[@]}" -- "$command" "${cargv[@]}" || warn "claude mcp add failed for $name"
      fi
    else
      warn "Claude Code CLI ('claude') not found — command saved above; run it once it is installed."
    fi
  fi
  if want_client generic; then
    if [[ ! -f "$GENERIC_SNIPPET" ]]; then
      if dry "create generic snippet file $GENERIC_SNIPPET"; then :; else
        mkdir -p "$(dirname "$GENERIC_SNIPPET")"
        echo '{"mcpServers": {}}' > "$GENERIC_SNIPPET"
      fi
    fi
    json_set_server "$GENERIC_SNIPPET" "mcpServers" "$name" "$command" "$args_json" "$env_json" || true
  fi
  return 0
}

# register_servers_file <file> — registers every server in a standard
# mcpServers JSON file. Sets GENERIC_OK / GENERIC_FAILED counts; one bad
# entry never blocks the others. Returns 1 if the file itself is unusable.
register_servers_file() {
  local file="$1"
  [[ -f "$file" ]] || { err "Servers file not found: $file"; return 1; }
  local listing
  if ! listing="$(python3 -c "
import json, sys
with open(sys.argv[1]) as f:
    data = json.load(f)
servers = data.get('mcpServers', {})
if not isinstance(servers, dict) or not servers:
    print('EMPTY', file=sys.stderr); raise SystemExit(1)
for name, entry in servers.items():
    if not isinstance(entry, dict) or not isinstance(entry.get('command'), str) or not entry.get('command'):
        print('BAD ' + name, file=sys.stderr); continue
    args = entry.get('args', [])
    env = entry.get('env', {})
    if not isinstance(args, list) or not all(isinstance(a, str) for a in args):
        print('BAD ' + name, file=sys.stderr); continue
    if not isinstance(env, dict) or not all(isinstance(v, str) for v in env.values()):
        print('BAD ' + name, file=sys.stderr); continue
    print(json.dumps({'name': name, 'command': entry['command'], 'args': args, 'env': env}))
" "$file" 2>/tmp/servers-file-errors.txt)"; then
    if grep -q '^EMPTY' /tmp/servers-file-errors.txt 2>/dev/null; then
      err "Servers file $file has no usable mcpServers entries."
    else
      err "Servers file $file is not valid mcpServers JSON."
    fi
    return 1
  fi
  local ok=0 failed=0
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    local name command args_json env_json
    name="$(python3 -c "import json,sys; print(json.loads(sys.argv[1])['name'])" "$line")"
    command="$(python3 -c "import json,sys; print(json.loads(sys.argv[1])['command'])" "$line")"
    args_json="$(python3 -c "import json,sys; print(json.dumps(json.loads(sys.argv[1])['args']))" "$line")"
    env_json="$(python3 -c "import json,sys; print(json.dumps(json.loads(sys.argv[1])['env']))" "$line")"
    log "--- generic MCP server: $name ---"
    if register_generic_server "$name" "$command" "$args_json" "$env_json"; then
      ok=$((ok + 1))
    else
      failed=$((failed + 1))
    fi
  done <<<"$listing"
  if [[ -s /tmp/servers-file-errors.txt ]]; then
    while IFS= read -r badline; do
      err "Skipped invalid server entry: ${badline#BAD } (needs a string command, string args, string env values)."
    done < <(grep '^BAD ' /tmp/servers-file-errors.txt || true)
    failed=$((failed + $(grep -c '^BAD ' /tmp/servers-file-errors.txt || true)))
  fi
  GENERIC_OK=$ok
  GENERIC_FAILED=$failed
  return 0
}


# ---------------------------------------------------------------------------
# Blender, if installed (--no-blender skips; proven Dec 14, 2026)
# ---------------------------------------------------------------------------
# Route: community mcp-for-blender (free). The server runs as
# `uvx mcp-for-blender`; the matching addon (blender_mcp.py) lives inside
# Blender and must be enabled, and its server started once per Blender
# session from the N panel (MCP for Blender > Connect) — that click cannot
# be automated, so the summary reminds the user. Everything else here is
# automated: uv install, addon install, addon enable, registration.
# NOTE: mcp-for-blender also ships paid generator tools (generate_3d,
# generate_image, ...). Registration alone spends nothing; block them in
# the bridge panel's "Tools Muse must never use" list if you want that.
register_blender() {
  BLENDER_OK=0
  BLENDER_FAILED=0
  local blender_app="$APPS_DIR/Blender.app"
  [[ -d "$blender_app" ]] || return 0
  log "--- Blender detected ($blender_app) ---"
  local uvx=""
  if command -v uvx >/dev/null 2>&1; then
    uvx="$(command -v uvx)"
  elif [[ -x "$HOME/.local/bin/uvx" ]]; then
    uvx="$HOME/.local/bin/uvx"
  elif dry "install uv (curl -LsSf https://astral.sh/uv/install.sh | sh)"; then
    uvx="$HOME/.local/bin/uvx"
  else
    log "Installing uv (provides uvx)..."
    if curl -LsSf https://astral.sh/uv/install.sh | sh; then
      uvx="$HOME/.local/bin/uvx"
    fi
  fi
  if [[ -z "$uvx" || ( "$DRY_RUN" -eq 0 && ! -x "$uvx" ) ]]; then
    warn "Blender found but uv/uvx could not be installed — skipping Blender. Install uv from astral.sh/uv and re-run."
    BLENDER_FAILED=1
    return 0
  fi
  if dry "run: $uvx mcp-for-blender install-addon"; then :; else
    log "Installing the mcp-for-blender addon..."
    "$uvx" mcp-for-blender install-addon || warn "Addon install reported a problem — continuing; check Blender > Preferences > Add-ons for 'MCP for Blender'."
  fi
  local blender_bin="$blender_app/Contents/MacOS/Blender"
  if dry "enable addon headless: $blender_bin --background --python-expr addon_enable(blender_mcp)"; then :; elif [[ -x "$blender_bin" ]]; then
    log "Enabling the addon in Blender's preferences..."
    "$blender_bin" --background --python-expr "import bpy; bpy.ops.preferences.addon_enable(module='blender_mcp'); bpy.ops.wm.save_userpref()" >/dev/null 2>&1 \
      || warn "Could not enable the addon automatically — enable 'MCP for Blender' in Blender > Preferences > Add-ons."
  fi
  local args_json
  args_json="$(python3 -c "import json; print(json.dumps(['mcp-for-blender']))")"
  if register_generic_server "Blender" "$uvx" "$args_json" "{}"; then
    BLENDER_OK=1
    log "Blender registered. Each session: open Blender, press N, MCP for Blender > Connect."
  else
    BLENDER_FAILED=1
  fi
  return 0
}

# ---------------------------------------------------------------------------
# Adobe apps, if installed (--no-adobe skips; free/open-source stays first)
# ---------------------------------------------------------------------------
# Adobe's own local MCP is private beta in early 2027 — not installable
# today. Until then the available route is the free, MIT-licensed community
# servers from zachshallbetter/adobe-mcp (Creative MCP): one stdio server per
# app, run with `npx -y adobe-mcp-<app>`, no API key. The installer only
# registers an Adobe app that is actually installed on this Mac, and only
# when Node.js 18+ (npx) is present. Priority stays free/open-source: ArtCraft
# apps first, then --servers-file, then Adobe. A server named after the app
# (aftereffects, premiere, photoshop, illustrator, indesign) never clashes
# with a *Craft.app name.

# adobe_detected <id> — 0 when that Adobe app is installed.
adobe_detected() {
  shopt -s nullglob
  case "$1" in
    aftereffects) set -- "$APPS_DIR"/Adobe\ After\ Effects\ */ "$APPS_DIR"/Adobe\ After\ Effects\ *.app ;;
    premiere)     set -- "$APPS_DIR"/Adobe\ Premiere\ Pro\ */ "$APPS_DIR"/Adobe\ Premiere\ Pro\ *.app ;;
    photoshop)    set -- "$APPS_DIR"/Adobe\ Photoshop\ */ "$APPS_DIR"/Adobe\ Photoshop\ *.app ;;
    illustrator)  set -- "$APPS_DIR"/Adobe\ Illustrator\ */ "$APPS_DIR"/Adobe\ Illustrator\ *.app ;;
    indesign)     set -- "$APPS_DIR"/Adobe\ InDesign\ */ "$APPS_DIR"/Adobe\ InDesign\ *.app ;;
    *) shopt -u nullglob; return 1 ;;
  esac
  local entry inner
  for entry in "$@"; do
    if [[ "$entry" == *.app && -d "$entry" ]]; then shopt -u nullglob; return 0; fi
    if [[ -d "$entry" ]]; then
      for inner in "$entry"/*.app; do shopt -u nullglob; return 0; done
    fi
  done
  shopt -u nullglob
  return 1
}

# register_adobe_apps — detects installed Adobe apps and registers each one's
# community MCP server. Sets ADOBE_OK / ADOBE_FAILED counts.
register_adobe_apps() {
  ADOBE_OK=0
  ADOBE_FAILED=0
  if ! command -v npx >/dev/null 2>&1; then
    warn "Adobe apps found but Node.js (npx) is not installed — skipping the Adobe servers. Install Node.js 18+ from nodejs.org and re-run."
    return 0
  fi
  # id | npm package | tools | note
  local -a specs=(
    "aftereffects|@kumoproductions/mcp-aftereffects|11|needs Node.js 24+ and After Effects 2024-2026; proven on macOS Dec 12, 2026 (adobe-mcp-aftereffects reads return empty on macOS — do not use it)"
    "premiere|adobe-mcp-premiere|96|needs Premiere Pro 25.6+ with its UXP plugin loaded (see github.com/zachshallbetter/adobe-mcp packages/premiere)"
    "photoshop|adobe-mcp-photoshop|207|"
    "illustrator|adobe-mcp-illustrator|308|"
    "indesign|adobe-mcp-indesign|423|"
  )
  local spec id pkg tools note args_json
  for spec in "${specs[@]}"; do
    IFS='|' read -r id pkg tools note <<<"$spec"
    adobe_detected "$id" || continue
    log "--- Adobe app detected: $id ($tools tools, $pkg) ---"
    [[ -n "$note" ]] && log "  Note: $note"
    args_json="$(python3 -c "import json; print(json.dumps(['-y', '$pkg']))")"
    if register_generic_server "$id" "npx" "$args_json" "{}"; then
      ADOBE_OK=$((ADOBE_OK + 1))
    else
      ADOBE_FAILED=$((ADOBE_FAILED + 1))
    fi
  done
  return 0
}

# write_live_launcher <app_name> <lower> — Desktop .command that quits the app,
# relaunches it with --control (+ token file and roots where needed), then
# restarts the Muse Bridge. Only for bridge / bridge-token / connect kinds.
write_live_launcher() {
  local app_name="$1" lower="$2"
  local kind; kind="$(live_kind_for "$lower")"
  [[ "$kind" == "bridge" || "$kind" == "bridge-token" || "$kind" == "connect" ]] || return 0
  local port; port="$(live_port_for "$lower")"
  local launcher="$DESKTOP_DIR/${app_name} Live.command"
  # Emit the open line inline (not via a variable): the token-file path contains
  # spaces, and quotes inside a variable are not re-parsed by bash.
  local open_line
  if [[ "$kind" == "bridge-token" ]]; then
    local token; token="$(token_file_for "$lower")"
    # The token file is ONLY written when --control-token-file is passed at
    # launch. Without it the app invents an in-memory token and the bridge
    # CLI fails. Order in the launcher: app first, bridge restart after.
    open_line="open -a $app_name --args --control $port --control-token-file \"$token\" --automation-read-root \"$ROOT_DIR\" --automation-write-root \"$ROOT_DIR\""
  else
    open_line="open -a $app_name --args --control $port"
  fi
  if dry "write live launcher $launcher"; then return 0; fi
  cat > "$launcher" <<EOF
#!/bin/bash
# Double-click to reopen $app_name in live-control mode and restart Muse Bridge.
# Generated by install-muse-bridge-mcp.sh — safe to re-run the installer; it rewrites this file.
set -u
BRIDGE_DIR="$BRIDGE_DIR"

echo "Closing $app_name so it can reopen in live mode..."
osascript -e 'tell application "$app_name" to quit' >/dev/null 2>&1 || true
while pgrep -f '/Applications/$app_name.app/Contents/MacOS/' >/dev/null 2>&1; do
  sleep 1
done

echo "Opening $app_name with live control on port $port..."
$open_line
sleep 5

echo "Restarting Muse Bridge..."
cd "\$BRIDGE_DIR" || exit 1
if [ -x "/opt/homebrew/opt/python@3.12/bin/python3.12" ]; then
  "/opt/homebrew/opt/python@3.12/bin/python3.12" bridge.py restart
else
  python3 bridge.py restart
fi
status=\$?
echo
if [ \$status -eq 0 ]; then
  echo "$app_name Live is ready."
else
  echo "Muse Bridge restart failed with code \$status."
fi
read -n 1 -s -r -p "Press any key to close."
EOF
  chmod +x "$launcher"
  log "$app_name: live launcher written to $launcher"
  return 0
}

# ---------------------------------------------------------------------------
# Remove mode: disconnect one app (configs + CLI), keeping backups.
# ---------------------------------------------------------------------------
remove_app() {
  local app_name="$1"
  local lower; lower="$(printf '%s' "$app_name" | tr '[:upper:]' '[:lower:]')"
  log "Removing $app_name (configs backed up first)..."
  if want_client bridge; then
    backup_file "$BRIDGE_CONFIG"
    json_remove_server "$BRIDGE_CONFIG" "servers" "$app_name" && BRIDGE_CHANGED=1 || true
    json_remove_server "$BRIDGE_CONFIG" "servers" "${app_name}Live" && BRIDGE_CHANGED=1 || true
  fi
  if want_client claude-desktop; then
    backup_file "$CLAUDE_DESKTOP_CONFIG"
    json_remove_server "$CLAUDE_DESKTOP_CONFIG" "mcpServers" "$app_name" || true
    json_remove_server "$CLAUDE_DESKTOP_CONFIG" "mcpServers" "${app_name}Live" || true
  fi
  if want_client generic; then
    json_remove_server "$GENERIC_SNIPPET" "mcpServers" "$app_name" || true
    json_remove_server "$GENERIC_SNIPPET" "mcpServers" "${app_name}Live" || true
  fi
  if command -v claude >/dev/null 2>&1; then
    claude mcp remove "$lower" --scope user 2>/dev/null || true
    claude mcp remove "${lower}-live" --scope user 2>/dev/null || true
  fi
  local cli_path="$APPS_DIR/${lower}-cli"
  if [[ -e "$cli_path" ]]; then
    mkdir -p "$STATE_DIR/backup"
    local bak="$STATE_DIR/backup/${lower}-cli.removed.$(date +%Y%m%d-%H%M%S)"
    if dry "move $cli_path -> $bak"; then :; else mv "$cli_path" "$bak"; log "CLI moved to $bak"; fi
  fi
  local launcher="$DESKTOP_DIR/${app_name} Live.command"
  [[ -e "$launcher" ]] && { if dry "remove $launcher"; then :; else rm -f "$launcher"; log "Launcher removed."; fi; }
  if dry "remove state file $STATE_DIR/${lower}.json"; then :; else rm -f "$STATE_DIR/${lower}.json"; fi
  log "$app_name removed. Restart the Muse Bridge if a bridge entry changed:"
  log "  cd \"$BRIDGE_DIR\" && python3 bridge.py restart"
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
main() {
  if [[ "$(uname)" != "Darwin" && -z "${ARTCRAFT_ALLOW_NON_DARWIN:-}" ]]; then err "This installer is macOS only."; exit 1; fi
  for tool in curl unzip python3; do
    command -v "$tool" >/dev/null 2>&1 || { err "Required tool missing: $tool"; exit 1; }
  done
  if [[ -n "$REMOVE_APP" ]]; then remove_app "$REMOVE_APP"; exit 0; fi
  if [[ "$DRY_RUN" -eq 0 ]]; then
    mkdir -p "$STATE_DIR"
    : > "$STATE_DIR/claude-mcp-commands.sh"
  fi
  log "MCP installer v$VERSION — root: $ROOT_DIR — clients: $CLIENTS — mode: $MODE"
  [[ -n "$SERVERS_FILE" ]] && log "Generic MCP servers file: $SERVERS_FILE"
  [[ "$DRY_RUN" -eq 1 ]] && log "DRY RUN: nothing will be downloaded, installed, or edited."

  # Detect installed Craft apps.
  local -a apps=()
  local app_path app_name
  shopt -s nullglob
  for app_path in "$APPS_DIR"/*Craft.app; do
    app_name="$(basename "$app_path" .app)"
    [[ "$app_name" == "ArtCraft Launcher" ]] && continue
    if [[ -n "$APPS_FILTER" ]]; then
      case " $APPS_FILTER " in *" $app_name "*) ;; *) continue ;; esac
    fi
    apps+=("$app_path")
  done
  shopt -u nullglob
  if [[ "${#apps[@]}" -eq 0 && -z "$SERVERS_FILE" && ! -d "$APPS_DIR/Blender.app" ]]; then
    err "No *Craft.app or Blender.app found in $APPS_DIR. Install an app from getartcraft.com or blender.org first, or pass --servers-file with any MCP server."
    exit 1
  fi

  if [[ "${#apps[@]}" -gt 0 ]]; then
    # The automation root only matters for Craft apps (headless roots).
    if [[ ! -d "$ROOT_DIR" ]]; then
      err "Automation root does not exist: $ROOT_DIR (pass --root with a folder that exists)."
      exit 1
    fi
    # The Launcher's AI-agents switch is what makes plain `mcp` talk to the
    # open window for launcher-kind apps. The switch itself lives behind this flag.
    if [[ ! -f "$LAUNCHER_FLAGS" ]] || ! grep -q 'AI-MCP *= *true' "$LAUNCHER_FLAGS" 2>/dev/null; then
      if dry "write [flags] AI-MCP = true to $LAUNCHER_FLAGS"; then :; else
        mkdir -p "$(dirname "$LAUNCHER_FLAGS")"
        backup_file "$LAUNCHER_FLAGS"
        printf '[flags]\nAI-MCP = true\n' > "$LAUNCHER_FLAGS"
        log "Enabled the Launcher's AI-MCP flag ($LAUNCHER_FLAGS)."
      fi
    fi
  fi

  local -a ok=() failed=() skipped=()
  for app_path in "${apps[@]}"; do
    app_name="$(basename "$app_path" .app)"
    local lower; lower="$(printf '%s' "$app_name" | tr '[:upper:]' '[:lower:]')"
    local appver; appver="$(app_version "$app_path")"
    log "--- $app_name (app version ${appver}) ---"
    if ! install_cli "$app_name" "$app_path" "$appver"; then
      failed+=("$app_name")
      continue
    fi
    local cli_path="$APPS_DIR/${lower}-cli"
    local hargs largs
    hargs="$(headless_args "$lower")"
    largs="$(live_args "$lower")"
    # --mode filters which entries are registered: headless only, live
    # (viewable/realtime) only, or both (default). An empty hargs/largs means
    # "don't register that side" — every register function skips empty args.
    if [[ "$MODE" == "headless" ]]; then largs=""; fi
    if [[ "$MODE" == "live" ]]; then hargs=""; fi
    # Verify the headless server actually starts with the args we will register.
    # FilmCraft rejects root flags; unknown apps may too — fall back to bare
    # --headless if the rooted probe fails with a usage error. The probe runs
    # the full registered args (some apps' headless form isn't `mcp --headless`).
    if [[ "$DRY_RUN" -eq 0 && -n "$hargs" ]]; then
      local -a pargs=()
      while IFS= read -r line; do pargs+=("$line"); done < <(python3 -c "import json,sys; [print(a) for a in json.loads(sys.argv[1])]" "$hargs" 2>/dev/null || true)
      if ! probe_server "$cli_path" "${pargs[@]}" 2>/dev/null; then
        if [[ "$hargs" == *automation-read-root* && "$lower" != "soundcraft" ]]; then
          warn "$app_name: this CLI rejects the automation root flags — registering bare --headless instead."
          hargs='["mcp", "--headless"]'
        else
          warn "$app_name: headless probe failed; registering anyway — check TEST-PLAN.md."
        fi
      fi
    fi
    want_client bridge && register_bridge "$app_name" "$cli_path" "$hargs" "$largs"
    want_client claude-desktop && register_claude_desktop "$app_name" "$cli_path" "$hargs" "$largs"
    want_client claude-code && claude_code_commands "$lower" "$cli_path" "$hargs" "$largs"
    want_client generic && add_generic_snippet "$app_name" "$cli_path" "$hargs" "$largs"
    [[ -n "$largs" ]] && write_live_launcher "$app_name" "$lower"
    if [[ -z "$largs" && "$MODE" != "headless" ]]; then
      warn "$app_name: live mode not verified for this app (TODO) — headless only. See README."
    fi
    ok+=("$app_name")
  done

  # Any MCP server, not just ArtCraft: register every server in the file.
  # Runs before the bridge restart so the restart covers these entries too.
  if [[ -n "$SERVERS_FILE" ]]; then
    GENERIC_OK=0
    GENERIC_FAILED=0
    if register_servers_file "$SERVERS_FILE"; then
      [[ "$GENERIC_OK" -gt 0 ]] && ok+=("generic-servers($GENERIC_OK)")
      [[ "$GENERIC_FAILED" -gt 0 ]] && failed+=("generic-servers($GENERIC_FAILED)")
    else
      failed+=("servers-file")
    fi
  fi

  # Blender, if installed: free community mcp-for-blender via uvx.
  # --no-blender skips it entirely.
  if [[ "$BLENDER" -eq 1 ]]; then
    BLENDER_OK=0
    BLENDER_FAILED=0
    register_blender
    [[ "$BLENDER_OK" -gt 0 ]] && ok+=("blender")
    [[ "$BLENDER_FAILED" -gt 0 ]] && failed+=("blender")
  fi

  # Adobe apps, if installed: free community MCP servers (zachshallbetter/
  # adobe-mcp). Free/open-source stays first — this runs last, and only for
  # apps actually installed. --no-adobe skips it entirely.
  if [[ "$ADOBE" -eq 1 ]]; then
    ADOBE_OK=0
    ADOBE_FAILED=0
    register_adobe_apps
    [[ "$ADOBE_OK" -gt 0 ]] && ok+=("adobe($ADOBE_OK)")
    [[ "$ADOBE_FAILED" -gt 0 ]] && failed+=("adobe($ADOBE_FAILED)")
  fi

  # One bridge restart at the end, only if a bridge entry changed.
  # GOTCHA: `bridge.py start` while the proxy runs is a NO-OP and does NOT
  # reload config — only `restart` (stop + start) reloads it.
  if [[ "$BRIDGE_CHANGED" -eq 1 ]] && want_client bridge; then
    if [[ -x "$BRIDGE_DIR/bridge.py" ]]; then
      if dry "restart the Muse Bridge: cd $BRIDGE_DIR && python3 bridge.py restart"; then :; else
        log "Restarting the Muse Bridge (this reloads the new entries)..."
        (cd "$BRIDGE_DIR" && python3 bridge.py restart) || warn "Bridge restart failed — run it by hand: cd \"$BRIDGE_DIR\" && python3 bridge.py restart"
      fi
    else
      warn "Bridge folder not found at $BRIDGE_DIR — restart it by hand after editing: cd \"$BRIDGE_DIR\" && python3 bridge.py restart"
    fi
  fi

  echo
  log "=== Summary ==="
  [[ "${#ok[@]}" -gt 0 ]] && log "Connected: ${ok[*]}"
  [[ "${#failed[@]}" -gt 0 ]] && err "Failed (see messages above; nothing was half-registered for these): ${failed[*]}"
  [[ "${#skipped[@]}" -gt 0 ]] && log "Skipped: ${skipped[*]}"
  echo
  log "What each client got:"
  local mode_desc
  case "$MODE" in
    headless) mode_desc="headless-only" ;;
    live) mode_desc="live (viewable)-only" ;;
    *) mode_desc="headless + live" ;;
  esac
  if [[ "${#apps[@]}" -gt 0 ]]; then
    want_client bridge && log "  Muse Bridge: $mode_desc entries in $BRIDGE_CONFIG (restarted above if changed)."
  fi
  if [[ -n "$SERVERS_FILE" ]]; then
    want_client bridge && log "  Muse Bridge: generic MCP servers from $SERVERS_FILE in $BRIDGE_CONFIG (restarted above if changed)."
  fi
  want_client claude-desktop && log "  Claude Desktop: entries in $CLAUDE_DESKTOP_CONFIG — restart Claude Desktop to load them."
  want_client claude-code && log "  Claude Code: commands in $STATE_DIR/claude-mcp-commands.sh (run with --scope user)."
  want_client generic && log "  Generic snippet: $GENERIC_SNIPPET — paste its mcpServers object into any other MCP client."
  if [[ "$MODE" != "headless" && "${#apps[@]}" -gt 0 ]]; then
    echo
    log "Live (viewable) mode notes:"
    log "  - EffectCraft / PhotoCraft: double-click the '<App> Live.command' on your Desktop to open the app with live control, then watch edits happen."
    log "  - FilmCraft / SoundCraft / VectorCraft / others: open the app, and make sure ArtCraft Launcher > Settings > AI agents > 'Let AI agents use Craft apps' is ON. Plain 'mcp' then talks to the open window; with the switch off it runs headless."
    log "  - PhotoCraft live needs its token file, which the launcher creates by passing --control-token-file at app launch. Never paste a token's contents anywhere."
  fi
  if [[ "$BLENDER_OK" -gt 0 ]]; then
    echo
    log "Blender note: open Blender, press N, and click MCP for Blender > Connect once per session. Edits then happen live in the open window."
  fi
  echo
  log "Done. To verify, see TEST-PLAN.md (list-tools + open a file per app)."
}

main "$@"
