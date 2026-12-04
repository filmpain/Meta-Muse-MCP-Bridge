#!/usr/bin/env python3
"""Muse MCP Bridge - one token-protected endpoint for every local MCP server.

Runs on macOS and Windows (and Linux). Needs Python 3.10+ and nothing else;
`setup` installs a pinned mcp-proxy into a private virtualenv.

    python bridge.py ui         open the control panel in your browser
    python bridge.py setup      install, create token + config
    python bridge.py start      start the hub (and Tailscale Serve if present)
    python bridge.py status     one-line health report
    python bridge.py stop       stop the hub
    python bridge.py restart
    python bridge.py token      copy the token to the clipboard (never printed)
    python bridge.py token --rotate
    python bridge.py config     show where the config file lives

State (token, config, log, virtualenv) lives in ~/.muse-bridge, or in the
directory named by MUSE_BRIDGE_HOME. The token is never printed or logged.
"""
from __future__ import annotations

import json
import os
import secrets
import shutil
import signal
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path

MCP_PROXY_VERSION = "0.15.0"  # pinned; bump deliberately, then re-run setup
DEFAULT_PORT = 8765

IS_WIN = os.name == "nt"
PLATFORM = "windows" if IS_WIN else ("macos" if sys.platform == "darwin" else "linux")
SCRIPT = Path(__file__).resolve()
HOME = Path(os.environ.get("MUSE_BRIDGE_HOME") or Path.home() / ".muse-bridge")
TOKEN_FILE = HOME / "token"
CONFIG_FILE = HOME / "servers.json"
RUNTIME_FILE = HOME / "runtime.json"
STATE_FILE = HOME / "bridge.state.json"
LOG_FILE = HOME / "bridge.log"
VENV = HOME / "venv"
VENV_BIN = VENV / ("Scripts" if IS_WIN else "bin")
VENV_PY = VENV_BIN / ("python.exe" if IS_WIN else "python")
PROXY_EXE = VENV_BIN / ("mcp-proxy.exe" if IS_WIN else "mcp-proxy")

EXAMPLE_CONFIG = SCRIPT.parent / "servers.example.json"


def die(msg: str, code: int = 1):
    print(msg)
    sys.exit(code)


# ---------------------------------------------------------------- config ---

def load_config() -> dict:
    if not CONFIG_FILE.exists():
        die(f"No config at {CONFIG_FILE}. Run: python bridge.py setup")
    try:
        return json.loads(CONFIG_FILE.read_text(encoding="utf-8"))
    except json.JSONDecodeError as e:
        die(f"{CONFIG_FILE} is not valid JSON: {e}")


def resolve_server(entry: dict) -> dict | None:
    """Return {command, args, env, blockTools} for this OS, or None if the
    server is disabled or has no command for this platform."""
    if entry.get("disabled"):
        return None
    spec = dict(entry)
    spec.update(entry.get(PLATFORM) or {})
    cmd = spec.get("command")
    if not cmd:
        return None
    return {
        "command": os.path.expandvars(os.path.expanduser(cmd)),
        "args": [os.path.expandvars(os.path.expanduser(a)) for a in spec.get("args", [])],
        "env": {k: os.path.expandvars(str(v)) for k, v in (spec.get("env") or {}).items()},
        "blockTools": list(entry.get("blockTools") or []),
    }


def enabled_servers(cfg: dict) -> dict[str, dict]:
    out = {}
    for name, entry in (cfg.get("servers") or {}).items():
        spec = resolve_server(entry)
        if spec:
            out[name] = spec
    return out


def write_runtime(servers: dict[str, dict]) -> None:
    """Translate the hub config into mcp-proxy's named-server format. Servers
    with blockTools are wrapped in the filtering shim (see run_shim)."""
    mcp = {}
    for name, s in servers.items():
        if s["blockTools"]:
            command, args = sys.executable, [str(SCRIPT), "_shim", name]
            env = dict(s["env"], MUSE_BRIDGE_HOME=str(HOME))
        else:
            command, args, env = s["command"], s["args"], s["env"]
        mcp[name] = {"command": command, "args": args, "env": env, "transportType": "stdio"}
    RUNTIME_FILE.write_text(json.dumps({"mcpServers": mcp}, indent=2), encoding="utf-8")
    lock_down(RUNTIME_FILE)


# ----------------------------------------------------------------- token ---

def lock_down(path: Path) -> None:
    """Owner-only permissions."""
    if IS_WIN:
        user = os.environ.get("USERNAME")
        if user:
            subprocess.run(["icacls", str(path), "/inheritance:r", "/grant:r", f"{user}:F"],
                           capture_output=True)
    else:
        os.chmod(path, 0o700 if path.is_dir() else 0o600)


def read_token() -> str:
    if not TOKEN_FILE.exists():
        die("No token yet. Run: python bridge.py setup")
    return TOKEN_FILE.read_text(encoding="utf-8").strip()


def write_new_token() -> None:
    TOKEN_FILE.write_text(secrets.token_hex(32), encoding="utf-8")
    lock_down(TOKEN_FILE)


def cmd_token(rotate: bool) -> None:
    if rotate:
        port = int(load_state().get("port") or read_config_raw().get("port", DEFAULT_PORT))
        was_running = get_status(port, None)[0] != 0
        if was_running:
            stop_proxy()
        write_new_token()
        print("New token created. Re-enter it in Muse.")
        if was_running:
            cmd_start()
    token = read_token()
    for tool in (["clip"] if IS_WIN else ["pbcopy"] if PLATFORM == "macos"
                 else ["wl-copy", "xclip -selection clipboard"]):
        argv = tool.split()
        if shutil.which(argv[0]):
            subprocess.run(argv, input=token.encode(), check=True)
            print("Token copied to the clipboard. Paste it into Muse's secure entry, "
                  "then copy something else to clear it.")
            return
    print(f"No clipboard tool found. The token is in {TOKEN_FILE}")


# ------------------------------------------------------------------ http ---

_opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def get_status(port: int, token: str | None) -> tuple[int, dict | None]:
    """GET /status. Returns (http_code, json) - code 0 means unreachable."""
    req = urllib.request.Request(f"http://127.0.0.1:{port}/status")
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    try:
        with _opener.open(req, timeout=5) as r:
            body = r.read().decode("utf-8", "replace")
            try:
                return r.status, json.loads(body)
            except json.JSONDecodeError:
                return r.status, None
    except urllib.error.HTTPError as e:
        return e.code, None
    except Exception:
        return 0, None


# ------------------------------------------------------------- tailscale ---

def find_tailscale() -> str | None:
    found = shutil.which("tailscale")
    if found:
        return found
    for p in ("/Applications/Tailscale.app/Contents/MacOS/Tailscale",
              r"C:\Program Files\Tailscale\tailscale.exe"):
        if os.path.exists(p):
            return p
    return None


def tailscale_name(ts: str) -> str | None:
    try:
        out = subprocess.run([ts, "status", "--json"], capture_output=True, text=True, timeout=15)
        data = json.loads(out.stdout)
        if data.get("BackendState") != "Running":
            return None
        return (data.get("Self", {}).get("DNSName") or "").rstrip(".") or None
    except Exception:
        return None


# --------------------------------------------------------------- process ---

def load_state() -> dict:
    try:
        return json.loads(STATE_FILE.read_text(encoding="utf-8"))
    except Exception:
        return {}


def kill(pid: int) -> None:
    try:
        if IS_WIN:
            subprocess.run(["taskkill", "/PID", str(pid), "/T", "/F"], capture_output=True)
        else:
            os.killpg(pid, signal.SIGTERM)
    except (ProcessLookupError, PermissionError):
        pass


def log_tail(n: int = 15) -> str:
    try:
        lines = LOG_FILE.read_text(encoding="utf-8", errors="replace").splitlines()
        return "\n".join("    " + l for l in lines[-n:])
    except Exception:
        return "    (no log)"


# -------------------------------------------------------------- commands ---

def cmd_setup() -> None:
    if sys.version_info < (3, 10):
        die("Python 3.10 or newer is required.")
    HOME.mkdir(parents=True, exist_ok=True)
    lock_down(HOME)
    if not VENV_PY.exists():
        print("Creating private Python environment...")
        subprocess.run([sys.executable, "-m", "venv", str(VENV)], check=True)
    print(f"Installing mcp-proxy=={MCP_PROXY_VERSION}...")
    subprocess.run([str(VENV_PY), "-m", "pip", "install", "--quiet", "--disable-pip-version-check",
                    f"mcp-proxy=={MCP_PROXY_VERSION}"], check=True)
    if not TOKEN_FILE.exists():
        write_new_token()
        print("Token created (not shown). Copy it later with: python bridge.py token")
    if not CONFIG_FILE.exists():
        shutil.copyfile(EXAMPLE_CONFIG, CONFIG_FILE)
        lock_down(CONFIG_FILE)
    print(f"Setup done. mcp-proxy {MCP_PROXY_VERSION} pinned.")
    print(f"Edit your servers here: {CONFIG_FILE}")
    print("Then run: python bridge.py start")


def cmd_start() -> None:
    if not PROXY_EXE.exists():
        die("Not set up yet. Run: python bridge.py setup")
    cfg = load_config()
    port = int(cfg.get("port", DEFAULT_PORT))
    token = read_token()
    if get_status(port, token)[0] == 200:
        print("Already running.")
        return cmd_status()
    if get_status(port, None)[0] != 0:
        # Usually an earlier bridge still running with an old token. Replace it.
        stop_proxy()
    if get_status(port, None)[0] != 0:
        die(f"Port {port} is in use by another program. Quit that program, restart the "
            f"computer, or change \"port\" in {CONFIG_FILE}.")

    servers = enabled_servers(cfg)
    if not servers:
        die(f"No enabled servers for {PLATFORM} in {CONFIG_FILE}.")
    for name, s in servers.items():
        if not (os.path.exists(s["command"]) or shutil.which(s["command"])):
            die(f"Server \"{name}\": command not found: {s['command']}\n"
                f"Fix it or set \"disabled\": true in {CONFIG_FILE}.")
    write_runtime(servers)

    ts = find_tailscale() if cfg.get("tailscale", True) else None
    ts_name = tailscale_name(ts) if ts else None

    argv = [str(PROXY_EXE), "--host", "127.0.0.1", "--port", str(port),
            "--pass-environment", "--named-server-config", str(RUNTIME_FILE),
            "--initialization-timeout", str(int(cfg.get("startupTimeoutSeconds", 60)))]
    if ts_name:
        argv += ["--allowed-host", ts_name]
    env = dict(os.environ, MCP_PROXY_AUTH_TOKEN=token)  # env, never argv
    log = open(LOG_FILE, "w", encoding="utf-8")
    kwargs = ({"creationflags": subprocess.DETACHED_PROCESS | subprocess.CREATE_NEW_PROCESS_GROUP}
              if IS_WIN else {"start_new_session": True})
    proc = subprocess.Popen(argv, env=env, stdin=subprocess.DEVNULL, stdout=log,
                            stderr=subprocess.STDOUT, cwd=str(HOME), **kwargs)
    STATE_FILE.write_text(json.dumps({"pid": proc.pid, "port": port, "serve": False}))

    deadline = time.time() + int(cfg.get("startupTimeoutSeconds", 60)) + 30
    while time.time() < deadline:
        if proc.poll() is not None:
            STATE_FILE.unlink(missing_ok=True)
            die("BRIDGE FAILED · the proxy exited during startup. Last log lines:\n" + log_tail())
        if get_status(port, token)[0] == 200:
            break
        time.sleep(0.5)
    else:
        kill(proc.pid)
        STATE_FILE.unlink(missing_ok=True)
        die("BRIDGE FAILED · the proxy did not come up in time. Last log lines:\n" + log_tail())

    # Fail closed: an endpoint that answers without the token must not stay up.
    code = get_status(port, None)[0]
    if code not in (401, 403):
        kill(proc.pid)
        STATE_FILE.unlink(missing_ok=True)
        die(f"BRIDGE FAILED · /status answered {code} without a token. Stopped the proxy.")

    if ts and ts_name:
        # On a network that has never used Serve, Tailscale prints an approval
        # link and waits. Don't hang: pass the link on to the user.
        try:
            r = subprocess.run([ts, "serve", "--bg", "--https=443", f"http://127.0.0.1:{port}"],
                               capture_output=True, text=True, timeout=25,
                               stdin=subprocess.DEVNULL)
            out, served = (r.stdout or "") + (r.stderr or ""), r.returncode == 0
        except subprocess.TimeoutExpired as e:
            def _txt(b):
                return b.decode("utf-8", "replace") if isinstance(b, bytes) else (b or "")
            out, served = _txt(e.stdout) + _txt(e.stderr), False
        if served:
            STATE_FILE.write_text(json.dumps({"pid": proc.pid, "port": port, "serve": True}))
        else:
            link = next((w for w in out.split() if w.startswith("https://")), "")
            print("ACTION NEEDED: Tailscale has not shared the bridge yet, so Muse cannot reach it."
                  + (f" Open this link to approve it, then press Restart: {link}" if link else
                     " Turn on HTTPS in the Tailscale admin console (DNS page), then press Restart."))
            if out.strip() and not link:
                print("Tailscale said: " + out.strip()[:300])
    cmd_status()


def status_data() -> dict:
    """Current bridge state as a dict (used by `status` and the control panel)."""
    down = {"state": "down", "servers": [], "base": "", "tokenOn": False, "remote": False}
    if not CONFIG_FILE.exists() or not TOKEN_FILE.exists():
        return down
    cfg = load_config()
    state = load_state()
    port = int(state.get("port") or cfg.get("port", DEFAULT_PORT))
    code, data = get_status(port, read_token())
    if code != 200:
        return down
    instances = (data or {}).get("server_instances") or {}
    ts = find_tailscale()
    ts_name = tailscale_name(ts) if (ts and state.get("serve")) else None
    base = f"https://{ts_name}" if ts_name else f"http://127.0.0.1:{port}"
    closed = get_status(port, None)[0] in (401, 403)
    servers, all_ok = [], closed
    for name in enabled_servers(cfg):
        pending = name not in instances  # saved in the config, not loaded until a restart
        ok = not pending and "fail" not in str(instances[name]).lower()
        all_ok &= ok
        servers.append({"name": name, "ok": ok, "pending": pending,
                        "url": f"{base}/servers/{name}/mcp",
                        "sse": f"{base}/servers/{name}/sse"})
    return {"state": "up" if all_ok else "partial", "servers": servers, "base": base,
            "tokenOn": closed, "remote": bool(ts_name)}


def cmd_status() -> None:
    d = status_data()
    if d["state"] == "down":
        print("BRIDGE DOWN")
        return
    base = d["base"] + ("" if d["remote"] else " (local only)")
    parts = [f"{s['name']} {'ok' if s['ok'] else 'needs restart' if s['pending'] else 'failed'}"
             for s in d["servers"]]
    print(" · ".join(["BRIDGE UP" if d["state"] == "up" else "BRIDGE PARTIAL", base, *parts,
                      "token on" if d["tokenOn"] else "TOKEN OFF"]))
    for sv in d["servers"]:
        print(f"  {sv['name']}: {sv['url']}   (SSE: /servers/{sv['name']}/sse)")


def proxy_pids_on_port(port: int, needle: str = "mcp-proxy") -> list[int]:
    """PIDs listening on the port whose command line contains `needle`
    (macOS/Linux; best effort)."""
    if IS_WIN or not shutil.which("lsof"):
        return []
    try:
        out = subprocess.run(["lsof", "-nP", f"-iTCP:{port}", "-sTCP:LISTEN", "-t"],
                             capture_output=True, text=True, timeout=10).stdout
        pids = []
        for tok in out.split():
            cmdline = subprocess.run(["ps", "-p", tok, "-o", "command="],
                                     capture_output=True, text=True, timeout=10).stdout
            if needle in cmdline and int(tok) != os.getpid():
                pids.append(int(tok))
        return pids
    except Exception:
        return []


def stop_proxy() -> None:
    """Stop our proxy: the one in the state file, or one left behind on the port."""
    state = load_state()
    cfg_port = DEFAULT_PORT
    try:
        cfg_port = int(read_config_raw().get("port", DEFAULT_PORT))
    except Exception:
        pass
    port = int(state.get("port") or cfg_port)
    pids = ([int(state["pid"])] if state.get("pid") else []) + proxy_pids_on_port(port)
    for pid in dict.fromkeys(pids):
        kill(pid)
        if not IS_WIN:
            try:
                os.kill(pid, signal.SIGTERM)
            except (ProcessLookupError, PermissionError):
                pass
    if pids:
        deadline = time.time() + 10
        while get_status(port, None)[0] != 0 and time.time() < deadline:
            time.sleep(0.3)
        if get_status(port, None)[0] != 0 and not IS_WIN:
            for pid in pids:
                for fn in (os.killpg, os.kill):
                    try:
                        fn(pid, signal.SIGKILL)
                    except (ProcessLookupError, PermissionError):
                        pass
            time.sleep(0.5)
    if state.get("serve"):
        ts = find_tailscale()
        if ts:
            subprocess.run([ts, "serve", "--https=443", "off"], capture_output=True, timeout=60)
    STATE_FILE.unlink(missing_ok=True)


def cmd_stop() -> None:
    stop_proxy()
    print("BRIDGE DOWN")


# ------------------------------------------------------------------ shim ---

def run_shim(name: str) -> None:
    """Sit between mcp-proxy and one stdio MCP server, hiding blocked tools
    from tools/list and refusing tools/call for them. Enforced on this
    machine, so it holds no matter what the remote client allows."""
    spec = resolve_server(load_config()["servers"][name])
    blocked = set(spec["blockTools"])
    child = subprocess.Popen([spec["command"], *spec["args"]], stdin=subprocess.PIPE,
                             stdout=subprocess.PIPE, env=dict(os.environ, **spec["env"]))
    out, out_lock = sys.stdout.buffer, threading.Lock()
    list_ids, ids_lock = set(), threading.Lock()

    def emit(obj_or_bytes) -> None:
        data = obj_or_bytes if isinstance(obj_or_bytes, bytes) else \
            (json.dumps(obj_or_bytes) + "\n").encode()
        with out_lock:
            out.write(data)
            out.flush()

    def from_child() -> None:
        for line in child.stdout:
            try:
                msg = json.loads(line)
                with ids_lock:
                    hit = isinstance(msg, dict) and msg.get("id") in list_ids
                    if hit:
                        list_ids.discard(msg["id"])
                if hit and isinstance(msg.get("result"), dict) and "tools" in msg["result"]:
                    msg["result"]["tools"] = [t for t in msg["result"]["tools"]
                                              if t.get("name") not in blocked]
                    emit(msg)
                    continue
            except (json.JSONDecodeError, TypeError):
                pass
            emit(line)

    threading.Thread(target=from_child, daemon=True).start()
    try:
        for line in sys.stdin.buffer:
            try:
                msg = json.loads(line)
            except json.JSONDecodeError:
                msg = None
            if isinstance(msg, dict):
                method = msg.get("method")
                if method == "tools/call" and (msg.get("params") or {}).get("name") in blocked:
                    if "id" in msg:
                        emit({"jsonrpc": "2.0", "id": msg["id"], "error": {
                            "code": -32601, "message": "Tool is blocked by the bridge."}})
                    continue
                if method == "tools/list" and "id" in msg:
                    with ids_lock:
                        list_ids.add(msg["id"])
            child.stdin.write(line)
            child.stdin.flush()
    except (BrokenPipeError, OSError):
        pass
    finally:
        try:
            child.stdin.close()
        except OSError:
            pass
        try:
            child.wait(timeout=5)
        except subprocess.TimeoutExpired:
            child.kill()


# ------------------------------------------------------- control panel ---

UI_PORT = 8766
PANEL_FILE = SCRIPT.parent / "panel.html"
_ts_cache = {"at": 0.0, "value": None}


def tailscale_info() -> dict:
    if time.time() - _ts_cache["at"] > 15:
        ts = find_tailscale()
        _ts_cache.update(at=time.time(), value={
            "installed": bool(ts), "name": tailscale_name(ts) if ts else None})
    return _ts_cache["value"]


def read_config_raw() -> dict:
    try:
        return json.loads(CONFIG_FILE.read_text(encoding="utf-8"))
    except Exception:
        return {"servers": {}}


def save_config_raw(cfg: dict) -> None:
    CONFIG_FILE.write_text(json.dumps(cfg, indent=2), encoding="utf-8")
    lock_down(CONFIG_FILE)


def panel_state() -> dict:
    ready = PROXY_EXE.exists() and CONFIG_FILE.exists() and TOKEN_FILE.exists()
    servers = []
    if ready:
        for name, entry in (read_config_raw().get("servers") or {}).items():
            spec = dict(entry)
            spec.update(entry.get(PLATFORM) or {})
            servers.append({
                "name": name, "disabled": bool(entry.get("disabled")),
                "command": spec.get("command") or "", "args": spec.get("args") or [],
                "env": spec.get("env") or {},
                "blockTools": entry.get("blockTools") or []})
    try:
        status = status_data() if ready else {"state": "down", "servers": []}
    except SystemExit:
        status = {"state": "down", "servers": [], "error": "The config file is not valid JSON."}
    return {"ready": ready, "platform": PLATFORM, "status": status, "servers": servers,
            "tailscale": tailscale_info(), "configPath": str(CONFIG_FILE),
            "log": log_tail(40) if LOG_FILE.exists() else ""}


def run_self(*args: str) -> dict:
    r = subprocess.run([sys.executable, str(SCRIPT), *args], capture_output=True, text=True)
    return {"ok": r.returncode == 0, "output": (r.stdout + r.stderr).strip()}


def cmd_ui() -> None:
    import webbrowser
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

    key = secrets.token_urlsafe(24)  # page-only secret; blocks other sites from calling the API
    allowed_hosts = {f"127.0.0.1:{UI_PORT}", f"localhost:{UI_PORT}"}

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass

        def send(self, code: int, body, ctype="application/json"):
            data = body if isinstance(body, bytes) else json.dumps(body).encode()
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(data)

        def guard(self) -> bool:
            if self.headers.get("Host") not in allowed_hosts:
                self.send(403, {"error": "bad host"})
                return False
            if self.path.startswith("/api/") and self.headers.get("X-Bridge-Key") != key:
                self.send(403, {"error": "bad key"})
                return False
            return True

        def do_GET(self):
            if not self.guard():
                return
            if self.path == "/":
                html = PANEL_FILE.read_text(encoding="utf-8").replace("__UI_KEY__", key)
                self.send(200, html.encode(), "text/html; charset=utf-8")
            elif self.path == "/api/state":
                self.send(200, panel_state())
            else:
                self.send(404, {"error": "not found"})

        def do_POST(self):
            if not self.guard():
                return
            try:
                body = json.loads(self.rfile.read(int(self.headers.get("Content-Length") or 0)) or b"{}")
            except json.JSONDecodeError:
                return self.send(400, {"error": "bad json"})
            if self.path == "/api/action":
                action = body.get("action")
                table = {"setup": ["setup"], "start": ["start"], "stop": ["stop"],
                         "restart": ["restart"], "token": ["token"], "rotate": ["token", "--rotate"]}
                if action not in table:
                    return self.send(400, {"error": "unknown action"})
                return self.send(200, run_self(*table[action]))
            cfg = read_config_raw()
            servers = cfg.setdefault("servers", {})
            name = str(body.get("name") or "").strip()
            if self.path == "/api/server/save":
                if not name or not all(c.isalnum() or c in "-_" for c in name):
                    return self.send(400, {"error": "Name: letters, numbers, - and _ only."})
                command = str(body.get("command") or "").strip()
                if not command:
                    return self.send(400, {"error": "Command is required."})
                entry = servers.setdefault(name, {})
                entry[PLATFORM] = {"command": command,
                                   "args": [str(a) for a in body.get("args") or [] if str(a).strip()]}
                entry["blockTools"] = [str(t).strip() for t in body.get("blockTools") or []
                                       if str(t).strip()]
                entry["disabled"] = False
                if isinstance(body.get("env"), dict):
                    entry["env"] = {str(k).strip(): str(v) for k, v in body["env"].items()
                                    if str(k).strip()}
            elif self.path == "/api/server/toggle" and name in servers:
                servers[name]["disabled"] = bool(body.get("disabled"))
            elif self.path == "/api/server/delete" and name in servers:
                del servers[name]
            else:
                return self.send(404, {"error": "not found"})
            save_config_raw(cfg)
            self.send(200, {"ok": True})

    url = f"http://127.0.0.1:{UI_PORT}/"
    if not (PROXY_EXE.exists() and CONFIG_FILE.exists() and TOKEN_FILE.exists()):
        print("First run: setting things up (about a minute)...")
        try:
            cmd_setup()
        except (subprocess.CalledProcessError, OSError) as e:
            print(f"Setup did not finish ({e}). You can retry from the panel.")
    def bind():
        return ThreadingHTTPServer(("127.0.0.1", UI_PORT), Handler)

    try:
        httpd = bind()
    except OSError:
        # An earlier panel (possibly from an older copy of this folder) is
        # still running. Close it and take over, so this copy is the one in use.
        for pid in proxy_pids_on_port(UI_PORT, "bridge.py"):
            try:
                os.kill(pid, signal.SIGTERM)
            except (ProcessLookupError, PermissionError):
                pass
        httpd = None
        for _ in range(20):
            time.sleep(0.3)
            try:
                httpd = bind()
                break
            except OSError:
                continue
        if httpd is None:
            print(f"A control panel is already open at {url}")
            print("If it misbehaves, close the other Muse Bridge window and try again.")
            webbrowser.open(url)
            return
        print("Closed an earlier Muse Bridge panel and replaced it with this one.")
    print(f"Muse Bridge control panel: {url}")
    print("Leave this window open while you use the panel. Closing it does not stop the bridge.")
    threading.Timer(0.5, lambda: webbrowser.open(url)).start()
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        pass


# ------------------------------------------------------------------ main ---

def main() -> None:
    args = sys.argv[1:]
    cmd = args[0] if args else "help"
    if cmd == "ui":
        cmd_ui()
    elif cmd == "setup":
        cmd_setup()
    elif cmd == "start":
        cmd_start()
    elif cmd == "stop":
        cmd_stop()
    elif cmd == "restart":
        cmd_stop()
        time.sleep(1)
        cmd_start()
    elif cmd == "status":
        cmd_status()
    elif cmd == "token":
        cmd_token("--rotate" in args)
    elif cmd == "config":
        print(CONFIG_FILE)
    elif cmd == "_shim" and len(args) == 2:
        run_shim(args[1])
    else:
        print(__doc__)


if __name__ == "__main__":
    main()
