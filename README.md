# Muse Bridge

Lets Muse control apps on your computer over a private, token-protected connection — free apps first: the ArtCraft editors and Blender connect at no cost, and any app with an MCP server can connect. After Effects works too, and DaVinci Resolve works with the paid Studio edition (its MCP access is Studio-only).

Muse Bridge is an independent, unofficial project. It is not made, endorsed or supported by Muse, Blackmagic Design or Tailscale.

![The Muse Bridge control panel](docs/panel.png)

## Status: early version

Proven on one Mac (Apple silicon), December 2026:

- **ArtCraft apps (free)** — EffectCraft, PhotoCraft, FilmCraft and SoundCraft, each headless *and* live in the visible app window
- **Blender (free)** — via the community mcp-for-blender server
- **Any stdio MCP server** — add it in the panel or through the installer
- **After Effects** — via the community `@kumoproductions/mcp-aftereffects` server
- **DaVinci Resolve Studio (paid)** — native MCP plus the community vision leg; MCP access requires the Studio edition, free Resolve has no route
- **One-click installer** ([`mcp-installer/`](mcp-installer/README.md), v1.4.0) that connects ArtCraft apps, Blender, Adobe apps, or any stdio MCP server

Not yet proven:

- Windows support is written but has not been tested yet.
- A fresh-machine install end to end, and Tailscale's first-time approval step on a brand-new Tailscale account.

Please report what works and what does not under Issues.

## Before you use it: safety

Muse Bridge lets a remote AI agent operate software on your computer. Treat it accordingly.

- **The token is a password for your computer's apps.** Never paste it into a chat, email or document. If it leaks, click "make a new token" in the panel.

- **Only add apps you are happy for Muse to operate.** Anything the app's MCP server can do, Muse can ask it to do.

- **Block risky tools.** Each app has a "Tools Muse must never use" list. Those tools are hidden and refused on your computer, whatever Muse is set to allow. Resolve's `run_script_unsafe` is blocked by default.

- **Work on a test project first,** and keep backups of anything that matters.

- The bridge listens only on your own computer and is shared only inside your private Tailscale network. It is never exposed to the public internet.

## What you need

- A Mac or Windows PC, switched on and awake whenever Muse is working

- The app you want Muse to control, installed on that computer — free options include the ArtCraft editors and Blender; DaVinci Resolve needs the paid Studio edition for MCP

- A Muse account where you can add connectors

  The Muse app is not required — Muse in a browser works, because Muse runs in the cloud and reaches the bridge through Tailscale. What must be installed on the computer is Muse Bridge itself, Tailscale, and the apps you want controlled; if the computer does not allow installing those, the bridge cannot run there.

- A Tailscale account (free for personal use) — see "Is Tailscale needed?" below

- An internet connection

You do not need to install Python. If the computer has no suitable copy, Muse Bridge fetches a private one on first run.

## Is Tailscale needed?

**Yes, for Muse.** Muse runs in the cloud, not on your computer, so it cannot reach a server listening on your `127.0.0.1`. Tailscale puts Muse and your computer on one private network and shares the bridge over HTTPS inside that network only — nothing is exposed to the public internet, and the bridge token is still required on top.

Local MCP clients on the same computer (Claude Desktop, Claude Code) talk to the apps directly over stdio and do not need Tailscale. The one-click installer registers those too, as a bonus.

## Install and run

1. **Download.** Click the green **Code** button on this page, then **Download ZIP**, and unzip it.

2. **Open Muse Bridge.** Double-click `Muse Bridge.command` (Mac) or `Muse Bridge.bat` (Windows). The first run sets itself up in about a minute, then opens the control panel in your browser.

3. **Follow the Getting started checklist** at the top of the panel. It ticks steps off as you complete them:

   1. Check you have what you need

   2. Set up Muse Bridge

   3. Install Tailscale and sign in ([tailscale.com/download](https://tailscale.com/download))

   4. Add Muse to your Tailscale network

   5. Add the apps Muse should control

   6. Start the bridge

   7. Give Muse the address and the token

   8. Test it

4. **Connect your apps the easy way (Mac).** Once the bridge is running, the one-click installer in [`mcp-installer/`](mcp-installer/README.md) detects ArtCraft and Adobe apps, downloads each app's CLI, and registers headless + live entries for you:

   ```bash
   curl -fsSL https://raw.githubusercontent.com/filmpain/Meta-Muse-MCP-Bridge/main/mcp-installer/install-muse-bridge-mcp.sh -o ~/Desktop/install-muse-bridge-mcp.sh && bash ~/Desktop/install-muse-bridge-mcp.sh
   ```

   Headless entries work with the app closed. Live entries drive the open window so you watch edits happen — for apps that need a control port (EffectCraft, PhotoCraft, SoundCraft) the installer leaves a `<App> Live.command` launcher on your Desktop; double-click it to reopen the app in live mode.

### If it will not open

- **Mac, "cannot be opened" or "cannot verify the developer":** right-click `Muse Bridge.command`, choose **Open**, then **Open** again.

- **Mac, "you do not have permission":** open Terminal, type `bash ` (with a space after it), drag `Muse Bridge.command` into the window, and press Return.

- **Windows, blue "Windows protected your PC" box:** click **More info**, then **Run anyway**.

## Give this prompt to your Muse

Already have Muse — app or browser? Paste this into your Muse and it will walk you through the whole install, one step at a time. In a browser, Muse cannot touch your computer directly, so you do the downloads and clicks while it guides you; once the bridge is up, it connects and verifies everything itself:

```text
Install Muse Bridge for me so you can control apps on my computer.

Use the public repo https://github.com/filmpain/Meta-Muse-MCP-Bridge and read its README first. Then guide me step by step, doing everything you can yourself. If you are running in my browser and cannot access my computer directly, give me one exact local step at a time (what to download, click, or paste into Terminal), wait for me to confirm or send a screenshot, and never pretend you did a local step yourself. Ask me only for the clicks, sign-ins and approvals only I can do:

1. Ask me my computer type (Mac or Windows) and which of these I have installed, unless you can check directly: any ArtCraft apps (EffectCraft, PhotoCraft, FilmCraft, SoundCraft), Blender, After Effects, and DaVinci Resolve Studio (paid edition — free Resolve has no MCP route).
2. Have me download the repo ZIP, unzip it, and open Muse Bridge (Muse Bridge.command on Mac, Muse Bridge.bat on Windows). Walk me through the Getting started checklist in the panel.
3. Tailscale is required for you to reach my computer: help me install it, sign in, approve your Muse device on my Tailscale network, and approve sharing (Serve/HTTPS) if asked.
4. On a Mac, run the one-click installer from mcp-installer/ in the repo yourself if you can access my computer; otherwise give me the exact one-line command from mcp-installer/README.md to paste into Terminal and wait for its output to connect my ArtCraft and Adobe apps headless + live. On Windows, add my apps manually in the panel instead.
5. Only if I have DaVinci Resolve Studio (the paid edition), remind me to set Preferences > System > General > External scripting using to Local, and keep Resolve's run_script_unsafe tool blocked.
6. Give me each connected app's address to add as a connector, and have me paste the bridge token only into Muse's secure token field — never ask me to paste the token, a password, or a sign-in code into chat.
7. Verify every app yourself: list its tools through the bridge, and for live entries confirm the visible app window responds (screenshot where the app supports it). Report exactly what passed and what did not — do not claim an app works from a config entry alone.
8. Use a test project first. Ask before downloading anything, editing any config, restarting the bridge, or changing anything in my apps. Back up configs before editing them.

Stop and tell me plainly if a step fails, with the exact error and the next thing to try.
```

## Adding apps

ArtCraft, Blender and Adobe apps are easiest through the [one-click installer](mcp-installer/README.md) above.

DaVinci Resolve is also supported, but only the **paid Studio edition** — MCP access is Studio-only and free Resolve has no route. Resolve Studio on a Mac is filled in already; set **Preferences > System > General > External scripting using** to **Local**, and keep Resolve open.

For any other app, click **Add an app** in the panel and enter:

- **Name:** a short name such as `blender`

- **MCP server program:** the full path to the app's MCP server, or a command such as `npx`

- **Arguments** and **Environment settings:** whatever that server's own instructions list

- **Tools Muse must never use:** optional block list

Save, then restart the bridge. Each connected app gets its own address to add in Muse.

## Good to know

- The bridge keeps running after you close the panel's Terminal window. It stops when you click **Stop** or restart the computer; open the launcher and click **Start** again afterwards.

- Muse cannot reach a sleeping computer.

- Your token, settings and log are kept in a `.muse-bridge` folder in your home folder, readable only by you. Nothing is collected or sent anywhere else.

## How it works

```mermaid
flowchart LR
    Muse["Muse (cloud)"] -->|"HTTPS + bearer token<br/>inside your Tailscale network"| Serve["Tailscale Serve"]
    Serve --> Proxy["mcp-proxy on 127.0.0.1<br/>(Muse Bridge)"]
    Proxy --> Craft["ArtCraft apps (free)<br/>headless + live"]
    Proxy --> Blender["Blender (free)"]
    Proxy --> Other["Any stdio MCP server"]
    Proxy --> AE["After Effects"]
    Proxy --> Resolve["DaVinci Resolve Studio (paid)"]
```

Muse Bridge is one Python script (`bridge.py`) plus a control panel page (`panel.html`).

- It runs [mcp-proxy](https://github.com/sparfenyuk/mcp-proxy) (pinned to version 0.15.0) on `127.0.0.1`, which turns each app's local MCP server into an HTTP endpoint that requires a bearer token.

- It asks Tailscale Serve to share that endpoint over HTTPS inside your Tailscale network only.

- If the endpoint ever answers without the token, the bridge shuts it down.

- Blocked tools are filtered by a small shim that sits between mcp-proxy and the app's server.

Command line, for those who prefer it: `python3 bridge.py <command>` on Mac or `py bridge.py <command>` on Windows, where the command is one of `ui`, `setup`, `start`, `stop`, `restart`, `status`, `token`, `token --rotate`, `config`.

## Credits

Muse Bridge downloads and uses two open-source tools on first run:

- [mcp-proxy](https://github.com/sparfenyuk/mcp-proxy) by sparfenyuk

- [uv](https://github.com/astral-sh/uv) by Astral, only when the computer has no Python 3.10 or newer

## Licence

MIT. See [LICENSE](LICENSE). Provided as is, with no warranty.
