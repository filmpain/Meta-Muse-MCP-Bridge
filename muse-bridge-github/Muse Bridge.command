#!/bin/bash
# Double-click to open the Muse Bridge control panel (macOS).
# Uses your own Python 3.10+ if there is one; otherwise fetches a private copy
# with uv (https://docs.astral.sh/uv/) into ~/.muse-bridge. Nothing else on
# the Mac is changed.
cd "$(dirname "$0")" || exit 1
echo "Starting Muse Bridge..."

ok_python() {
  local py; py="$(command -v "$1" 2>/dev/null)" || return 1
  # Apple's /usr/bin/python3 is only a stub until the developer tools are
  # installed, and running it pops up an install dialog. Skip it in that case.
  if [ "$py" = "/usr/bin/python3" ] && ! xcode-select -p >/dev/null 2>&1; then return 1; fi
  "$py" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)' 2>/dev/null
}

for py in python3.13 python3.12 python3.11 python3.10 python3 \
          /opt/homebrew/bin/python3 /usr/local/bin/python3 \
          /Library/Frameworks/Python.framework/Versions/Current/bin/python3; do
  if ok_python "$py"; then exec "$py" bridge.py ui; fi
done

UV_DIR="$HOME/.muse-bridge/bin"
UV="$UV_DIR/uv"
[ -x "$UV" ] || UV="$(command -v uv 2>/dev/null)"
if [ ! -x "$UV" ]; then
  echo "No Python 3.10+ found. Downloading a private copy (one time, about a minute)..."
  mkdir -p "$UV_DIR"
  if ! curl -LsSf https://astral.sh/uv/install.sh | env UV_UNMANAGED_INSTALL="$UV_DIR" sh; then
    echo
    echo "The download failed. Check your internet connection and double-click this file again."
    read -n 1 -s -r -p "Press any key to close."
    exit 1
  fi
  UV="$UV_DIR/uv"
fi
"$UV" run --no-project --python 3.12 bridge.py ui
status=$?
if [ $status -ne 0 ]; then
  echo
  echo "Muse Bridge stopped with an error (code $status). Copy the text above and send it to Claude."
  read -n 1 -s -r -p "Press any key to close."
fi
