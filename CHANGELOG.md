# Changelog

All notable changes to TerminalHistory are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Passwords, keys and tokens are replaced with `*` before a session is saved. Turn it off in Preferences or with `th config set hide_secrets off`. Earlier sessions are not changed. The line being typed is now saved when it is complete.
- Command history: every command with its folder, duration and exit code, in the search window and with `th commands`. Needs the updated shell hook, which `install.sh` puts in place. In fish it has not been tested.
- Delete a session from the menu or with `th delete`. Its text is also overwritten in the database file. Running sessions cannot be deleted.
- GitHub builds and tests every pull request.
- An app icon, and a menu bar icon to match.
- Contribution guide, and screenshots in the README.

### Fixed

- A pinned session left an empty row under its day in the menu.
- With a full menu bar macOS hides the icon and the app could not be reached. Opening the app again now shows the sessions in a window.
- Large output slowed the terminal down; recording is now faster and short bursts no longer wait for it.
- The last screen of tmux and similar programs could not be searched.
- "Open at login" stayed off after uninstalling and installing again.
- Tests and `TH_DATA_DIR` runs wrote to the user's own log folder.

## [0.2.0] - 2026-12-23

The recording core, command line and app were rewritten. Version 0.1 databases are converted on first use.

### Fixed

- New terminals closed at once: the settings file written by `install.sh` could not be read, so `th` tried to start itself. Installing twice also saved `th` as the shell to start.
- `th` crashed if the source folder it was built from was moved or cleaned.
- Programs that run `$SHELL -c …` (ssh, scp, editors) got a help text instead of their command.
- Typing did not work properly: the terminal was not in raw mode, and window size changes were ignored.
- Closing a window left the session "active" forever. Now it is saved, and dead sessions are detected.
- Session titles were the first key pressed. They are now the first command.
- Deleting sessions failed, so retention never worked. When over the size limit it would have tried to delete everything.
- Search failed on `-`, `:` and quotes, showed no passages, and missed coloured or edited text.
- Replay failed for most sessions, because the whole session was put into an AppleScript string. It also typed the answers to old terminal queries into the new shell.
- `.cast` exports could not be played.
- `th view` printed a shell script. `--day` was ignored. Pins on older sessions were not shown.
- Menu bar: stars could not be clicked, windows opened behind others, theme settings did nothing, and macOS could quit the app when idle.
- `th uninstall` removed `th` even if it was still the login shell, which locked the user out.

### Added

- Passwords typed at hidden prompts are not stored.
- If the database cannot be written, sessions go to files and are merged later.
- `th setup` tests `th` before making it the login shell.
- Ghostty, partial session ids, `th config set capture off`, `TH_DISABLE`.

### Changed

- Replay shows output only. Typed text is already part of the output, so printing it again doubled every command.
- Warp opens the replay script directly; it has no URL that runs a command.
- Removed the `swift-testing` package; the copy in the toolchain is used.

## [0.1.0] - 2026-06-26

Initial release. Personal OSS project, public at https://github.com/HimanshuKumar17052001/terminalhistory.

### Added

- **`THCore` SwiftPM library** (zero third-party deps):
  - `ULID` — 26-char Crockford-base32 identifier generator + parser (timestamp + 80 bits of randomness packed as a 5-bit stream).
  - `GzipCodec` — `Compression.framework` wrapper for transparent event payload compression.
  - `SessionStore` — SQLite (via `import SQLite3`) backed storage with FTS5 virtual table for full-text search over captured session text, plus automatic triggers keeping the FTS index in sync.
  - `Retention` — policy-driven pruning by age (default 90 days) and total DB size (default 5 GB), with pinned sessions exempt.
  - `Export` — writers for asciinema v2 (`.cast`) and plain text (`.txt`) formats.
  - `Search` — FTS5 query helpers with `snippet()` highlight rendering.
  - `Config` — JSON read/write of `~/.config/terminalhistory/config.json` (user shell, previous shell, default terminal, retention, theme).
  - `PTY` — `openpty(3)` pair allocator plus `forkpty`-based capturer that streams child stdout/stderr through to a callback while forwarding stdin from the parent.
  - `SessionRecorder` — buffers PTY bytes, gzips, writes events rows; captures `cwd` via a precmd-hook sidecar file in `TH_SESSION_DIR`.
  - `SessionReplayer` — produces a shell script that replays captured output (preserving ANSI escapes) and `exec`s the user shell in the original `cwd`.
  - `TerminalLauncher` — protocol + concrete launchers for Terminal.app (AppleScript), iTerm2 (AppleScript), Warp (URL scheme), and arbitrary custom commands.

- **`th` SwiftPM executable** (CLI doubling as the login shell wrapper):
  - `th setup` — detects current login shell, writes `~/.config/terminalhistory/config.json`, appends the cwd sidecar precmd hook to `~/.zshrc` / `~/.bashrc` / `~/.config/fish/config.fish`.
  - `th uninstall [--purge] [--yes]` — reverses setup: restores previous shell, removes the hook, deletes the binary and `.app`, optionally wipes data.
  - `th list [--limit N] [--day YYYY-MM-DD] [--pinned]` — recent sessions.
  - `th view <id>` — prints the replay script to stdout.
  - `th replay <id>` — opens the configured terminal (Terminal.app / iTerm2 / Warp / custom) and runs the replay followed by a fresh shell in the original cwd.
  - `th pin <id>` / `th unpin <id>`.
  - `th search <query> [--limit N]`.
  - `th export <id> --format cast|txt --out <path>`.
  - `th config get|set <key> [value]` for `default_terminal`, `user_shell`, `previous_shell`, `retention_max_days`, `retention_max_bytes`, `theme_icon`, `theme_accent`.
  - `th completions zsh|bash|fish` — emits completion scripts.
  - `th --shell <user-shell>` — login-shell mode: PTY-wraps the user shell, captures output and input to the session store, exports `TH_SESSION_DIR` and `TH_SESSION_ID` for the shell's precmd hook.

- **`TerminalHistory.app`** (Xcode project, generated programmatically via `scripts/generate-xcodeproj.rb` using the `xcodeproj` Ruby gem):
  - SwiftUI menu bar app with `LSUIElement = YES` (no Dock icon).
  - `MenuBarExtra` showing sessions grouped by day, with a Pinned section at the top.
  - Per-row star button for pin/unpin, click row to replay.
  - Search window reachable from the menu, with FTS5-backed query and snippet-highlighted results.
  - Preferences window with three tabs: General (default terminal, retention, login item toggle), Theme (icon variant + accent color), Storage (open data folder, run retention now).
  - Login item toggled via `SMAppService.mainApp`.
  - Themed menu bar label that honors the icon variant and accent color preference.

- **Install + uninstall**:
  - `install.sh` — builds `th` + `.app` from source, registers `~/.local/bin/th` in `/etc/shells` (sudo prompt once), runs `chsh`, opens the app.
  - `uninstall.sh` — shim that delegates to `th uninstall --yes`.

- **Tests** (XCTest, 13 files, ~50+ test cases across all THCore modules).

- **Documentation**:
  - Design spec at `docs/superpowers/specs/2026-06-26-terminalhistory-design.md`.
  - Implementation plan at `docs/superpowers/plans/2026-06-26-terminalhistory-impl.md`.
  - Manual smoke checklist at `App/TerminalHistory/CHECKLIST.md`.
  - App setup notes at `App/TerminalHistory/SETUP.md`.
  - This changelog.

### Notes

- Build is fully reproducible from source: `git clone` → `./install.sh`.
- The Xcode project file (`App/TerminalHistory.xcodeproj`) is generated by `scripts/generate-xcodeproj.rb`. Running that script is idempotent and re-emits the project on demand.
- The library, CLI, and tests build cleanly with only Apple SDK frameworks (no SwiftPM dependencies).
