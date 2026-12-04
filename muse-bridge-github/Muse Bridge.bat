@echo off
rem Double-click to open the Muse Bridge control panel (Windows).
rem Uses your own Python 3.10+ if there is one; otherwise fetches a private
rem copy with uv (https://docs.astral.sh/uv/) into %USERPROFILE%\.muse-bridge.
setlocal
cd /d "%~dp0"
echo Starting Muse Bridge...
set "CHECK=import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)"

py -3 -c "%CHECK%" >nul 2>nul
if not errorlevel 1 (
  py -3 bridge.py ui
  goto done
)
python -c "%CHECK%" >nul 2>nul
if not errorlevel 1 (
  python bridge.py ui
  goto done
)

set "UV_DIR=%USERPROFILE%\.muse-bridge\bin"
set "UV=%UV_DIR%\uv.exe"
if exist "%UV%" goto run_uv
echo No Python 3.10+ found. Downloading a private copy (one time, about a minute)...
set "UV_UNMANAGED_INSTALL=%UV_DIR%"
powershell -NoProfile -ExecutionPolicy Bypass -Command "irm https://astral.sh/uv/install.ps1 | iex"
if not exist "%UV%" (
  echo.
  echo The download failed. Check your internet connection and run this file again.
  pause
  exit /b 1
)

:run_uv
"%UV%" run --no-project --python 3.12 bridge.py ui

:done
if errorlevel 1 (
  echo.
  echo Muse Bridge stopped with an error. Copy the text above and send it to Claude.
  pause
)
