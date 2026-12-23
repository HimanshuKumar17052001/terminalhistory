#!/usr/bin/env bash
# Asks before each step that cannot be undone. Pass --yes to skip the questions
# (keeps your sessions), and --purge to delete recorded sessions as well.
set -euo pipefail
exec "$HOME/.local/bin/th" uninstall "$@"
