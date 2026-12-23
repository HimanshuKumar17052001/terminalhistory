#!/usr/bin/env bash
# Builds and installs th and TerminalHistory.app. Safe to run again to update.
#   ./install.sh             everything, including making th your login shell
#   ./install.sh --no-chsh   install, but leave the login shell alone
set -euo pipefail
cd "$(dirname "$0")"
xcode-select -p >/dev/null 2>&1 || { echo "Run: xcode-select --install"; exit 1; }

have_xcode=false
if xcodebuild -version >/dev/null 2>&1; then have_xcode=true; fi

echo "Building th..."
swift build -c release --product th
if $have_xcode; then
  echo "Building TerminalHistory.app..."
  mkdir -p App/build
  if ! xcodebuild -project App/TerminalHistory.xcodeproj -scheme TerminalHistory \
       -configuration Release -derivedDataPath App/build build >App/build/build.log 2>&1; then
    grep -E "error:" App/build/build.log || tail -20 App/build/build.log
    echo "The app did not build. Full log: App/build/build.log"
    exit 1
  fi
fi

# Everything is built. Replace files by renaming, so that shells that are running keep the old one.
bin="$HOME/.local/bin"
mkdir -p "$bin"
install -m 0755 "$(swift build -c release --show-bin-path)/th" "$bin/.th.new"
mv -f "$bin/.th.new" "$bin/th"
echo "✓ Installed $bin/th"

app=/Applications/TerminalHistory.app
if $have_xcode; then
  pkill -x TerminalHistory 2>/dev/null || true
  rm -rf "$app"
  ditto App/build/Build/Products/Release/TerminalHistory.app "$app"
  echo "✓ Installed $app"
else
  echo "! Skipped the menu bar app: it needs the full Xcode from the App Store. The th command does not."
fi

"$bin/th" setup "$@"
if [ -d "$app" ]; then open "$app"; fi
