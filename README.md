# Lumina

A fast, native Spotlight alternative for macOS, in the spirit of Sol, TinyCast and Raycast.
Swift + AppKit/SwiftUI, no dependencies, macOS 14+.

## Build & run

```sh
make run        # build build/Lumina.app and launch it
make install    # copy to /Applications and launch
make test       # unit tests
```

Default hotkey: **⌥Space** (change it in Settings → General). To use ⌘Space, first turn off
the Spotlight shortcut in System Settings → Keyboard → Keyboard Shortcuts → Spotlight.

### Permissions

| Permission    | Used for                                           |
|---------------|----------------------------------------------------|
| Accessibility | Window management, pasting into the frontmost app |
| Calendar      | Upcoming meetings, My Schedule (optional)          |
| Automation    | Empty Trash, Toggle Dark Mode, Eject, Restart…     |

Ad-hoc signed builds change signature on every rebuild, so macOS forgets the Accessibility grant.
The build script signs with your "Apple Development" identity when one is in the keychain;
override with `SIGN_IDENTITY="…" make app`.

## Features

Everything can be switched on or off in **Settings → Features**. Extras start off.

**Core**
- **Apps** — fuzzy search (prefix, word, initials like `vsc`), ranked by frecency; System Settings panes
- **Calculator** — `2^10/3`, `sqrt(2)*pi`, `20% of 150`, `0xff`; units `10 km to mi`, `72 f in c`; currency `100 usd to eur`
- **Clipboard history** — text, images and files with preview; skips password-manager items
- **Snippets** (paste from the launcher) and **Quicklinks** (`gh swiftui`, `yt …`, `tr …`, `ai …`)
- **Emoji picker**, **Scratchpad**, **Calendar** (next meeting in suggestions, My Schedule)
- **Shell commands** — `> brew install wget`, `$ ls`, or anything starting with `brew `; output streams into
  the panel (⌃C stops, ⌘R reruns, ⌘↵ runs in Ghostty/Terminal instead). History of recent commands.
- **Script commands** — Raycast-compatible scripts in `~/Library/Application Support/Lumina/Scripts`
- **System commands** — lock, sleep, restart, shut down, log out, empty trash, dark mode, hidden files, eject, mute, Wi-Fi
- **Focus** — timed sessions with Do Not Disturb, hidden distracting apps, menu bar countdown, optional Slack status;
  Toggle Do Not Disturb

**Extensions** (set up in Settings → Extensions)
- **Homebrew** — search/install, installed, outdated, upgrade all
- **GitHub** — my PRs, review requests, my issues, my repos, repo search (uses your `gh auth login`)
- **Linear** — my issues, search, create (personal API key)
- **Jira** — my issues, search, create; type a key like `ENG-123` anywhere to open it (Linear too)
- **Slack** — jump to channels/DMs, set status with presets and durations (user token)
- **Gmail** — unread and search with preview (your own Google OAuth desktop client, read-only)
- **Meetings** — new Google Meet, new Zoom, join next meeting from your calendar

**Extras** (off by default): window management, file search, quit applications, utilities
(color picker, screenshot, UUID, keep awake, IP), inline `:emoji`.

Hotkeys can be bound to any command in Settings → Hotkeys. Tokens are stored in the login keychain.

### Do Not Disturb setup

macOS has no public API for Focus, so Lumina runs two Shortcuts. In Shortcuts, create **Lumina DND On**
(action: Set Focus → Do Not Disturb → Turn On) and **Lumina DND Off** (Turn Off). Names are configurable.

## Keyboard

| Key           | Action                          |
|---------------|---------------------------------|
| ↑ ↓ / ⌃N ⌃P   | Move selection                  |
| ↵             | Primary action                  |
| ⌘↵            | Secondary action                |
| ⌘K            | All actions for the selection   |
| ⌘1–9          | Run result by position          |
| ⌫ (empty)     | Back                            |
| esc           | Clear query → back → close      |
| ⌘,            | Settings                        |

## Script commands

```sh
#!/bin/zsh
# @lumina.title Say Hello
# @lumina.icon 👋
# @lumina.mode compact          # silent | compact (HUD) | fullOutput
# @lumina.argument1 { "placeholder": "Name" }
echo "Hello, ${1:-world}!"
```

`@raycast.*` keys work too, so most existing Raycast script commands drop in.

## Layout

```
Sources/LuminaKit/
  App/       entry point, menu bar, snapshot dev hook
  Core/      Launcher (panel state + keys), modes, providers, fuzzy matching, frecency, hotkeys, settings
  UI/        panel, launcher view, settings window
  Features/  one folder per feature
```

Add a root search source by implementing `ResultProvider` and listing it in `RootMode`.
Add a screen (like Clipboard History) by implementing `LauncherMode` and pushing it from a `Command`.

`LUMINA_SNAPSHOT=/tmp/snaps build/Lumina.app/Contents/MacOS/Lumina` renders a set of screens to PNG and quits,
handy for checking layout changes.
