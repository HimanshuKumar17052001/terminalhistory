<p align="center"><img src="docs/images/icon.png" width="128" alt=""></p>

# TerminalHistory

Never lose a terminal session again. TerminalHistory records every terminal window on your Mac, and lets you search and replay any of them.

<p align="center">
  <img src="docs/images/menu.png" width="380" alt="The session list, with pinned sessions at the top">
  <img src="docs/images/search.png" width="480" alt="Searching for the word timeout across all sessions">
</p>

- **Records by itself** in Terminal, iTerm2, VS Code, JetBrains IDEs, Ghostty, Alacritty, Warp and incoming SSH sessions.
- **Replays** a session in a new window, then leaves you in a fresh shell in the same folder.
- **Searches** everything that was on screen.
- **Lists every command** you ran, with its folder, how long it took and whether it failed.
- **Hides secrets** such as passwords and API keys before saving.
- **Stays on your Mac.** No network calls, no third-party packages.

## Install

You need macOS 13 or later and Xcode 16 or later. With only the Command Line Tools you get the `th` command, without the menu bar app.

```sh
git clone https://github.com/HimanshuKumar17052001/terminalhistory.git
cd terminalhistory
./install.sh
```

1. Enter your password when asked. This makes `th` your login shell; it starts your usual shell inside and records it.
2. Open a **new** terminal window and run something.
3. Click the TerminalHistory icon in the menu bar. Your session is there.

To update, run `git pull && ./install.sh`. To look around first without changing your login shell, run `./install.sh --no-chsh`, then `~/.local/bin/th --shell /bin/zsh`.

## Use

Click a session to replay it, the star to keep it forever, or the bin to delete it. The same from the command line:

```sh
th list                      # recent sessions
th search k8s rollout        # find by content
th commands docker --failed --dir . --days 7   # failed docker commands in this folder, last 7 days
th replay 4JM                # the last few characters of an id are enough
th view 4JM                  # print here instead of in a new window
th pin 4JM                   # keep forever
th delete 4JM                # delete for good
th export 4JM --format cast --out demo.cast
th config set capture off    # pause recording; "on" resumes
```

<p align="center"><img src="docs/images/commands.png" width="480" alt="The commands list, with failed commands marked"></p>

Commands are listed for zsh and bash, from the first terminal opened after installing. Fish support is new and untested. In bash, a command your history settings leave out, such as a repeated one, is not listed.

<p align="center"><img src="docs/images/preferences.png" width="440" alt="Preferences"></p>

## Privacy

Sessions are stored in files only your user can read. Passwords typed at a hidden prompt (`sudo`, `ssh`, `read -s`) are not stored, and secrets on screen are replaced with `*` before anything is saved:

```
$ export GITHUB_TOKEN=****************************************
$ psql postgres://me:******@db.local/app
```

This covers values named like a password, token or key, well-known token formats (GitHub, AWS, OpenAI, Anthropic, Slack, Stripe and others), passwords in URLs, `Authorization` headers and private keys. **It goes by shape, so it cannot catch everything**, and it does not change sessions recorded before this was added; remove those with `th delete`. For sensitive work, start a shell without recording: `TH_DISABLE=1 th -l`. To turn hiding off: `th config set hide_secrets off`.

Sessions older than 90 days are deleted, and the oldest go first above 5 GB. Pinned sessions are kept.

<details>
<summary>Where files are kept</summary>

| Path | Content |
|---|---|
| `~/Library/Application Support/TerminalHistory/store.sqlite` | sessions |
| `~/Library/Application Support/TerminalHistory/wal/` | sessions waiting because the database could not be written |
| `~/.config/terminalhistory/config.json` | settings |
| `~/Library/Logs/TerminalHistory/` | errors |

</details>

<details>
<summary>Troubleshooting</summary>

- **A terminal does not open.** Set your shell back from any other terminal, or with Terminal → Shell → New Command → `/bin/zsh`: `chsh -s /bin/zsh`.
- **The menu bar icon is missing.** The menu bar is probably full, and macOS hides what does not fit, often behind the notch. Open TerminalHistory from Spotlight or Applications to get the same list in a window. Quitting another menu bar app makes room; hold ⌘ and drag icons to choose which stay visible.
- **VS Code opened with `code .` is not recorded.** It inherits `SHELL=/bin/zsh` from the recorded shell. Open it from the Dock, or set `terminal.integrated.profiles.osx` to use `~/.local/bin/th`.
- **Full-screen programs** (vim, k9s, tmux) are left out of replays, and only their last screen can be searched. To record each tmux pane as its own session, add `set -g default-shell ~/.local/bin/th` to `~/.tmux.conf`.
- **Replay asks to control iTerm or Terminal.** Allow it, or change it later in System Settings → Privacy & Security → Automation.

</details>

## Uninstall

```sh
./uninstall.sh            # asks before each step; --yes skips the questions, --purge deletes sessions
```

Do not just delete `th`: it is your login shell, and this sets the old one back first.

## Contribute

Bug reports, ideas and pull requests are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) has the setup and a list of things to work on. See also the [design spec](docs/superpowers/specs/2026-06-26-terminalhistory-design.md) and the [changelog](CHANGELOG.md).

## License

[MIT](LICENSE)
