# TerminalHistory

Native macOS menu bar app + CLI that captures every terminal session automatically and lets you replay any past session into your preferred terminal, with a fresh shell in the original working directory.

- **Capture**: `th` becomes your login shell and starts your real shell inside it, so Terminal, iTerm2, VS Code, JetBrains IDEs, Ghostty, Alacritty, Warp and incoming SSH sessions are recorded without setting up each app.
- **Replay**: click a session in the menu bar. A new terminal window prints it and leaves you in a fresh shell in the same directory.
- **Search**: finds any session by what was on screen.
- **Private**: everything stays on your Mac. There are no network calls and no third-party packages.

## Install

Requires macOS 13 or later and the Xcode Command Line Tools (`xcode-select --install`). The menu bar app also needs the full Xcode.

```sh
./install.sh
```

This builds everything, adds a small block to your shell's startup file, tests `th`, and only then makes it your login shell. macOS asks for your password for `/etc/shells` and for `chsh`. Open a new terminal window afterwards. Run it again to update.

To try it without changing your login shell, run `./install.sh --no-chsh` and then `th --shell /bin/zsh` in any terminal.

## Use

```sh
th list                      # recent sessions
th search k8s rollout        # find by content
th replay 4JM                # the last few characters of an id are enough
th view 4JM                  # print here instead of in a new window
th pin 4JM                   # never delete
th export 4JM --format cast --out demo.cast
th config                    # show settings
```

`default_terminal` can be `auto`, `terminal`, `iterm`, `warp`, `ghostty`, or a command containing `{script}`.

## What is recorded

Everything shown in the terminal, and what you type. **Output that contains secrets is stored as it appeared**, in files only your user can read. Passwords typed at a hidden prompt (`sudo`, `ssh`, `read -s`) are not stored.

| Path | Content |
|---|---|
| `~/Library/Application Support/TerminalHistory/store.sqlite` | sessions |
| `~/Library/Application Support/TerminalHistory/wal/` | sessions waiting because the database could not be written |
| `~/.config/terminalhistory/config.json` | settings |
| `~/Library/Logs/TerminalHistory/` | errors |

Sessions older than 90 days are deleted, and the oldest go first above 5 GB. Pinned sessions are kept.

To pause recording: `th config set capture off`. For one shell: `TH_DISABLE=1 th -l`.

## Troubleshooting

- **A terminal does not open.** Set your shell back from any other terminal, or with Terminal → Shell → New Command → `/bin/zsh`: `chsh -s /bin/zsh`.
- **The menu bar icon is missing.** The menu bar is probably full, and macOS hides what does not fit, often behind the notch. Open TerminalHistory from Spotlight or Applications to get the same list in a window. Quitting another menu bar app makes room; hold ⌘ and drag icons to choose which stay visible.
- **VS Code opened with `code .` is not recorded.** It inherits `SHELL=/bin/zsh` from the recorded shell. Open it from the Dock, or set `terminal.integrated.profiles.osx` to use `~/.local/bin/th`.
- **Full-screen programs** (vim, k9s, tmux) are left out of replays, and only their last screen can be searched. To record each tmux pane as its own session, add `set -g default-shell ~/.local/bin/th` to `~/.tmux.conf`.
- **Replay asks to control iTerm or Terminal.** Allow it, or change it later in System Settings → Privacy & Security → Automation.

## Uninstall

```sh
./uninstall.sh            # asks before each step; --yes skips the questions, --purge deletes sessions
```

## Develop

```sh
swift test                # library and command
scripts/verify.sh         # the above, plus the app
```

`TH_DATA_DIR` and `TH_CONFIG_DIR` point `th` at other folders, so you can experiment without touching your own sessions.

## Documentation

- [Design spec](docs/superpowers/specs/2026-06-26-terminalhistory-design.md)
- [Implementation plan](docs/superpowers/plans/2026-06-26-terminalhistory-impl.md)
- [App setup notes](App/TerminalHistory/SETUP.md)
- [Manual smoke checklist](App/TerminalHistory/CHECKLIST.md)
- [Changelog](CHANGELOG.md)

## License

MIT
