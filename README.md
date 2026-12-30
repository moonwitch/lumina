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

| Permission    | Used for                                          |
| ------------- | ------------------------------------------------- |
| Accessibility | Window management, pasting into the frontmost app |
| Calendar      | Upcoming meetings, My Schedule (optional)         |
| Automation    | Empty Trash, Toggle Dark Mode, Eject, Restart…    |

Ad-hoc signed builds change signature on every rebuild, so macOS forgets the Accessibility grant.
The build script signs with your "Apple Development" identity when one is in the keychain;
override with `SIGN_IDENTITY="…" make app`.

## Features

Everything can be switched on or off in **Settings → Features**. Extras start off.

**Core**

- **Apps** — fuzzy search (prefix, word, initials like `vsc`), ranked by frecency; System Settings panes;
  hide individual apps from search and suggestions in Settings → Apps or with the app's “Hide from Lumina” action;
  use “Uninstall with Pearcleaner” in an app's actions to send it to Pearcleaner (requires Pearcleaner)
- **Calculator** — `2^10/3`, `sqrt(2)*pi`, `20% of 150`, `0xff`; units `10 km to mi`, `72 f in c`; currency `100 usd to eur`
- **Clipboard history** — text, images and files with preview; skips password-manager items
- **Snippets** (paste from the launcher) and **Quicklinks** (`gh swiftui`, `yt …`, `tr …`, `ai …`)
- **Emoji picker**, **Scratchpad** (a floating, resizable note saved locally), **Calendar** (Google Calendar or macOS Calendar; next meeting in suggestions, My Schedule)
- **Shell commands** — `> brew install wget`, `$ ls`, or anything starting with `brew `; output streams into
  the panel (⌃C stops, ⌘R reruns, ⌘↵ runs in Ghostty/Terminal instead). History of recent commands.
- **Script commands** — Raycast-compatible scripts in `~/Library/Application Support/Lumina/Scripts`
- **System commands** — lock, sleep, restart, shut down, log out, empty trash, dark mode, hidden files, eject, mute, Wi-Fi
- **Focus** — timed sessions with Do Not Disturb, hidden distracting apps, menu bar countdown, optional Slack status;
  Toggle Do Not Disturb

**Extensions** (set up in Settings → Extensions). To enable or disable Jira or Linear independently,
use **Settings → Features → Extensions**. Turning one off hides its launcher commands and stops its
issue-key lookups without removing its saved credentials.

- **Homebrew** — search/install, installed, outdated, upgrade all
- **GitHub** — my PRs, review requests, my issues, my repos, repo search (uses your `gh auth login`)
- **Linear** — my issues, search, create (personal API key)
- **Jira** — my issues, search, create; type a key like `ENG-123` anywhere to open it (Linear too)
- **Slack** — jump to channels/DMs, set status with presets and durations (user token)
- **Gmail** — unread and search with preview (your own Google OAuth desktop client, read-only)
- **Google Tasks** — incomplete tasks across your lists; due and overdue tasks in My Schedule (optional, read-only)
- **Meetings** — new Google Meet, new Zoom, join next meeting from your calendar

**Extras** (off by default): window management, file search, quit applications, utilities
(color picker, screenshot, UUID, keep awake, IP), inline `:emoji`.

Hotkeys can be bound to any command in Settings → Hotkeys. Tokens are stored in the login keychain.
Disabled features release their command hotkeys; the saved bindings return when the feature is enabled again.
Window management starts off and only moves/resizes windows when you explicitly run a window command.
Focus sessions can separately hide apps you selected in Settings → Focus, after you start a session.

### Google Calendar and Tasks setup

1. In [Google Cloud](https://console.cloud.google.com/apis/library), enable the Google Calendar API,
   Google Tasks API and/or Gmail API for the services you want to use.
2. Configure the OAuth consent screen and add your Google account as a test user if the app is in testing.
   Create an OAuth client of type **Desktop app** in [Credentials](https://console.cloud.google.com/apis/credentials).
3. In **Settings → Extensions → Google Calendar, Tasks & Gmail**, select **Google Calendar** as the schedule source,
   optionally turn on Google Tasks, and turn off Gmail if you do not want mail access.
4. Enter the client ID and secret, then choose **Sign In with Google** and approve the selected services.
   Existing Gmail connections need **Reconnect Google** to grant Calendar or Tasks access.

Google Calendar supplies **Upcoming**, **My Schedule**, and **Join Next Meeting** directly; macOS Calendar permission
is only needed for the macOS source. Lumina reads your primary calendar and other selected visible calendars,
expands recurring meetings, and opens Google events in the browser. Selecting one source avoids showing the same
Google calendar twice when it is also synced to macOS. Events and tasks are cached in memory for up to a minute;
press **⌘R** in My Schedule to reload. Connection failures are shown with a link back to settings.

With Google Tasks enabled, **My Google Tasks** shows incomplete tasks including ones without due dates.
My Schedule includes tasks due within the next seven calendar days, plus overdue tasks. Due dates are shown as dates,
not appointments. These integrations use read-only scopes and never edit your events or complete your tasks.
See Google's [desktop OAuth guide](https://developers.google.com/identity/protocols/oauth2/native-app),
[Calendar events API](https://developers.google.com/workspace/calendar/api/v3/reference/events/list), and
[Tasks API](https://developers.google.com/workspace/tasks/reference/rest/v1/tasks/list).

### Do Not Disturb setup

macOS has no public API for Focus, so Lumina runs two Shortcuts. In Shortcuts, create **Lumina DND On**
(action: Set Focus → Do Not Disturb → Turn On) and **Lumina DND Off** (Turn Off). Names are configurable.

## Keyboard

| Key         | Action                        |
| ----------- | ----------------------------- |
| ↑ ↓ / ⌃N ⌃P | Move selection                |
| ↵           | Primary action                |
| ⌘↵          | Secondary action              |
| ⌘K          | All actions for the selection |
| ⌘1–9        | Run result by position        |
| ⌫ (empty)   | Back                          |
| esc         | Clear query → back → close    |
| ⌘,          | Settings                      |

## Script commands

Run **Open Script Commands Folder** in Lumina, then drop your scripts there. Add a title and any
other metadata near the top of each script. Lumina uses `/bin/zsh` by default; executable scripts
with a shebang use the interpreter they declare. Inline shell commands (`> …`) run in non-interactive
login zsh, so they don't automatically load `.zshrc`.

```sh
#!/bin/zsh
# @lumina.title Say Hello
# @lumina.icon 👋
# @lumina.mode compact          # silent | compact (HUD) | fullOutput
# @lumina.argument1 { "placeholder": "Name" }
echo "Hello, ${1:-world}!"
```

`@raycast.*` keys work too, so most existing Raycast script commands drop in. To reuse a zsh function,
put its definition in the script (or explicitly `source` the file containing it), then call it with `my_function "$@"`.

### Freshservice quick ticket

From the repository root, copy [`scripts/freshticket.zsh`](scripts/freshticket.zsh) into Lumina's scripts folder:

```sh
mkdir -p "$HOME/Library/Application Support/Lumina/Scripts"
cp -n scripts/freshticket.zsh "$HOME/Library/Application Support/Lumina/Scripts/"
```

The script needs `jq`. It uses `FS_DOMAIN` and `FS_API_KEY` from its environment if both are set;
otherwise it loads them from `~/.env_secrets` without loading `.zshrc`. Keep this file private and out of Git:

```zsh
FS_DOMAIN='your-company.freshservice.com'
FS_API_KEY='your-api-key'
```

Search for **Freshservice: Create and Close Ticket** without a `>` prefix, then enter a subject. The script uses your
existing requester and routing defaults, uses the subject as the description, logs 15 billable
minutes, and closes the ticket. For a separate description, run `/bin/zsh scripts/freshticket.zsh 'Subject' 'Description'`
from the repository root. Omit both arguments for “Quick Ad-Hoc Support.” If logging time or closing
fails, check the reported ticket before retrying; running the script again creates a new ticket.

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
