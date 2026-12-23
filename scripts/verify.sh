#!/usr/bin/env bash
# Runs every check that needs no clicking. Uses temporary data, never your own sessions.
set -uo pipefail
cd "$(dirname "$0")/.."
logs=$(mktemp -d)
fail=0
check() { if wait "$2"; then echo "✓ $1"; else echo "✗ $1 (log: $logs/$3)"; fail=1; [ -z "${CI:-}" ] || tail -n 100 "$logs/$3"; fi; }

# The app has its own build folder, so both can run at once.
swift test >"$logs/test.log" 2>&1 & tests=$!
app=
if xcodebuild -version >/dev/null 2>&1; then
  xcodebuild -project App/TerminalHistory.xcodeproj -scheme TerminalHistory -configuration Release \
    -derivedDataPath App/build build >"$logs/app.log" 2>&1 & app=$!
fi
check "tests" "$tests" test.log
grep -E '✘|error:' "$logs/test.log"
grep -E '^✔ Test run' "$logs/test.log"
if [ -n "$app" ]; then check "app builds" "$app" app.log; grep -E 'error:' "$logs/app.log"; else echo "- app skipped: Xcode is not installed"; fi

for f in install.sh uninstall.sh scripts/verify.sh; do
  if bash -n "$f" && [ -x "$f" ]; then echo "✓ $f"; else echo "✗ $f"; fail=1; fi
done
plutil -lint -s App/TerminalHistory/Info.plist && echo "✓ Info.plist" || fail=1
exit $fail
