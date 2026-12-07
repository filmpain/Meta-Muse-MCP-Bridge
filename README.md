# Muse Bridge

Lets Muse control apps on your computer (for example DaVinci Resolve) over a private, token-protected connection. Works on macOS and Windows.

Muse Bridge is an independent, unofficial project. It is not made, endorsed or supported by Muse, Blackmagic Design or Tailscale.

![The Muse Bridge control panel](docs/panel.png)

## Status: early version

- Tested on one Mac (Apple silicon) with DaVinci Resolve Studio.
- Windows support is written but has not been tested yet.
- Tailscale's first-time approval step has not been tested on a brand-new Tailscale account.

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
- The app you want Muse to control, installed on that computer
- A Muse account where you can add connectors
- A Tailscale account (free for personal use)
- An internet connection

You do not need to install Python. If the computer has no suitable copy, Muse Bridge fetches a private one on first run.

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

### If it will not open

- **Mac, "cannot be opened" or "cannot verify the developer":** right-click `Muse Bridge.command`, choose **Open**, then **Open** again.
- **Mac, "you do not have permission":** open Terminal, type `bash ` (with a space after it), drag `Muse Bridge.command` into the window, and press Return.
- **Windows, blue "Windows protected your PC" box:** click **More info**, then **Run anyway**.

## Adding apps

DaVinci Resolve Studio on a Mac is filled in already. In Resolve, set **Preferences > System > General > External scripting using** to **Local**, and keep Resolve open.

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
