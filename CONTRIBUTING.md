# Contributing

Thanks for helping. Small fixes can go straight to a pull request; for a new feature, please open an issue first.

## Set up

You need macOS 13 or later and Xcode 16 or later. [Fork the repo](https://github.com/HimanshuKumar17052001/terminalhistory/fork), then:

```sh
git clone https://github.com/<your-name>/terminalhistory.git
cd terminalhistory
scripts/verify.sh         # tests, app build and script checks
```

You do not need to install anything, or change your login shell, to work on it. This records into a throwaway folder:

```sh
export TH_DATA_DIR=/tmp/th-dev TH_CONFIG_DIR=/tmp/th-dev
unset TH_SESSION_ID               # only matters if this terminal is already being recorded
swift run th --shell /bin/zsh     # a recorded shell; type exit to finish
swift run th list
```

For the app, open `App/TerminalHistory.xcodeproj` and press ⌘R. It uses your real sessions unless you set the same two variables in the scheme.

## Where things are

| Folder | What it does |
|---|---|
| `Sources/CTHPty` | starts a shell in a pseudo-terminal (C) |
| `Sources/THCore` | recording, database, search, replay |
| `Sources/th` | the `th` command |
| `App/TerminalHistory` | the menu bar app (SwiftUI) |
| `Tests/THCoreTests` | tests |

## Pull requests

1. Branch from `main`: `git checkout -b fix/short-name`
2. Add a test for changes to `THCore` or `th`.
3. Run `scripts/verify.sh`.
4. Add a line under *Unreleased* in `CHANGELOG.md`, and a screenshot if the interface changed. Use made-up sessions, not your own.

Two rules matter most, because `th` is people's login shell:

- **A terminal must always open.** If recording fails, start the real shell without it.
- **Nothing leaves the Mac.** No network calls, and no third-party packages.

## Things to work on

**Good first issues**
- Filter the list by folder, or show only failed sessions
- Delete a single session from the menu, or with `th delete`
- Recognise more kinds of secrets in `SecretScanner.swift`
- Replay in Alacritty, kitty or WezTerm

**Bigger**
- Leave out chosen folders or commands
- Play a session back at its original speed
- Search each command on its own, with its exit code and duration
- Homebrew formula and a signed, notarised download
- GitHub Actions running `scripts/verify.sh`

## Reporting a bug

[Open an issue](https://github.com/HimanshuKumar17052001/terminalhistory/issues/new) with your macOS version, terminal app, shell, `th --version`, and what you expected. Logs are in `~/Library/Logs/TerminalHistory/`. Remove anything private first.
