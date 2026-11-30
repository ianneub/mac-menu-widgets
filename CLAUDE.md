# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

MenuWidgets is a native Swift (SwiftPM, no Xcode project) macOS 15+ menu-bar app with five widgets: Time, Weather, Reminders, Claude usage ("agents"), and Mail (HEY + Gmail). Many widgets are ports of the Omarchy (Linux) bar's widgets, and comments and commit messages often compare against Omarchy's behavior.

## Commands

```sh
scripts/test.sh                        # unit tests (wraps `swift test`)
scripts/test.sh --filter partialConfigKeepsDefaults   # one test (args pass through to swift test)
scripts/test.sh --filter MailTests     # one test file
swift build                            # debug build
scripts/build-app.sh                   # release build → build/MenuWidgets.app (ad-hoc signed)
scripts/install.sh                     # build, copy to ~/Applications, (re)start under launchd
sample $(pgrep -x MenuWidgets) 10      # profile the installed app (lldb can't attach: hardened runtime)
swift scripts/make-icon.swift Assets/AppIcon.png   # redraw the app icon
```

Use `scripts/test.sh`, not plain `swift test`: with only the Command Line Tools installed, Swift Testing's macro plugin must be loaded explicitly. Tests use Swift Testing (`@Test`, `#expect`), not XCTest.

The installed app runs as LaunchAgent `com.ianneub.menu-widgets`; its log is `~/Library/Logs/MenuWidgets.log`. Rebuilding with an ad-hoc signature makes macOS ask for Reminders and Calendars permission again (a stable identity can be set in `~/.config/menu-widgets/sign-identity` or `MENU_WIDGETS_SIGN_IDENTITY`).

### Development env vars

Set these when launching the binary to check UI without clicking. Stop the installed copy first (`launchctl bootout gui/$(id -u)/com.ianneub.menu-widgets`), or every status item shows twice, and start it again afterwards (`launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.ianneub.menu-widgets.plist`). The unbundled `.build/debug/MenuWidgets` crashes at launch while Mail is enabled, because notifications need an app bundle, so either turn `mail.enabled` off for the run or launch `build/MenuWidgets.app/Contents/MacOS/MenuWidgets` (a release build, so without the debug-only `MENU_WIDGETS_SNAPSHOT`).
- `MENU_WIDGETS_OPEN=<widget id>` opens that widget's popup at launch.
- `MENU_WIDGETS_TIME_DETAIL=<n>` (`-1` local time, `-3` moon phases, `0…` zones), `MENU_WIDGETS_WEATHER_DETAIL=<n>` (day row), `MENU_WIDGETS_REMINDERS_EDIT=<row>[,<preset>]` open a popup with a specific side pane/form. `MENU_WIDGETS_TIME_SHIFT=<steps>` opens the time popup with its slider moved that many quarter hours (negative for earlier), alone or with `MENU_WIDGETS_TIME_DETAIL`.
- `MENU_WIDGETS_TIME_SNAPSHOT=<dir>` renders the time panel and panes to PNGs (light and dark) and quits. `MENU_WIDGETS_SNAPSHOT=<dir>` (debug builds only) writes the agents panel and label to PNGs, in the current appearance, after every refresh, and the app keeps running.
- `MENU_WIDGETS_CALENDAR_DEMO=1` fills the time popup's month calendar with made-up events instead of reading EventKit.
- `MENU_WIDGETS_AGENTS_DEMO=1` (or `=running`) swaps in fake Claude limits, one per style; `=tight` and `=fine` drop the ones worse than that, for the label's orange and plain states.
- `MENU_WIDGETS_REMINDERS_DEMO=1` (`=ontime` without the past-due ones) and `MENU_WIDGETS_MAIL_DEMO=1` (`=empty`, or `=attention` for an inbox needing sign-in) swap in made-up reminders and inboxes. `MENU_WIDGETS_WEATHER_DEMO=<WMO code>[,night]` overrides the current conditions.
- `MENU_WIDGETS_LABEL_SNAPSHOT=<dir>` writes each menu-bar label to `<dir>/<id>.png` (2x, current appearance) whenever it changes. With the demo variables, this and `screencapture -l<window id>` on an open popup make the README's screenshots in `Assets/screenshots/`. Popup windows can be captured even when macOS hides the status item for lack of room and the popup lands off-screen.
- `MENU_WIDGETS_NO_KEYCHAIN=1` skips reading Claude Code's Keychain credentials.
- `MENU_WIDGETS_MAIL_TEST=1` posts a sample new-mail banner.

## Architecture

Two targets (see `Package.swift`):
- **`WidgetsCore`**: logic with no AppKit/SwiftUI: config, hotkey parsing (`KeyCombo`), time zones and astronomy, the month calendar's event layout, weather parsing, Claude usage limits and transcript scanning, the reminders agenda, repeat rules and "when" parsing, mail diffing and Gmail/HEY parsing. Everything tested lives here; put new testable logic here and keep it `public`. Plain file I/O is fine here (config, the transcript scan and its cache). One exception to the split below: `ClaudeUsageCollector` (Agents) reads Claude Code's credentials (a file, or the Keychain through `/usr/bin/security`) and calls the usage endpoint itself.
- **`MenuWidgets`**: the AppKit/SwiftUI executable. Untested; everything else touching EventKit, Keychain, Core Location, child processes, or the network is here.

To run a child process and wait for it, use `Process.runSignalingExit()` (`Sources/WidgetsCore/ProcessExit.swift`) and wait on the semaphore it returns. Don't use `waitUntilExit()`: on a background thread it can miss the exit and block forever, which once stopped the HEY list from updating.

Both use Swift 5 language mode under the Swift 6 toolchain. Source folders mirror each other per widget (`Time/`, `Weather/`, `Reminders/`, `Agents/`, `Mail/` in both targets).

### App shell (`Sources/MenuWidgets/Shell/`)
- `MenuWidget` protocol (`Widget.swift`): each widget provides an `id`, a menu-bar `label()`, a `panel(host:)` view, and optional lifecycle hooks (`popupWillOpen`, `popupDidClose`, `handleEscape`, `shutdown`). `shutdown()` must stop timers, watchers, and child processes, because a widget disabled in config is torn down live.
- `StatusPanel` owns one `NSStatusItem`, its borderless popup, and an optional side pane floating to the left of the popup for hover detail. Widgets drive this through `PanelHost` (`showSidePane`, `hideSidePane`, `close`).
- Labels are drawn into the status button's image by `LabelImage` (`StatusPanel.swift`). Any `objectWillChange` from an object a label observes re-renders it at 1x and 2x, and a changed image makes AppKit re-snapshot the item for every screen's menu bar, which costs CPU in MenuBarAgent and WindowServer too. Don't react right away to the button's own state (appearance, frame) there: AppKit changes it while snapshotting, and reacting to that once looped at ~90% CPU. Idle, the app should sit near 0% CPU; a label changing too often logs `labels: <id> changed its image …`.
- A right-click or Control-click on any item shows `AppMenu` (open the config file, the GitHub page, or restart: `launchctl kickstart -k` under the LaunchAgent, otherwise re-exec after exit). It's set as the item's own menu while it's up, and on macOS 27 the item's expanded interface delegate is detached meanwhile, or the click would begin a popup session instead. Right-clicks reach the app as local events in the status bar window even on 27.
- `WidgetRegistry.all` lists every widget. Status items are created in that order and placed right to left. To add a widget, add an entry there plus an `enabled` setting in config.
- `AppDelegate` subscribes to `ConfigStore.shared.$config` and creates or removes widgets as their `enabled` flags change. It also owns `HotkeyCenter`, which registers the config's `hotkeys` through Carbon's RegisterEventHotKey (no permission needed) and runs the command. A hotkey with no `apps` is always registered; one with `apps` is registered only while one of those apps is frontmost, so in other apps the key works as usual. SIGTERM (from launchd) is routed through `NSApp.terminate` so widgets can kill child processes such as `hey watch`. It also installs a hidden Edit menu, without which ⌘C/⌘V/⌘Z don't reach text fields in an accessory app's popups.

### Config
`~/.config/menu-widgets/config.json`, modeled by `WidgetsConfig` in `Sources/WidgetsCore/Config.swift`. `ConfigStore` watches both the directory and the file, and reloads live. On a live reload, an invalid file keeps the current settings. At launch, an invalid file means all defaults, and a later `ConfigStore.update` saves them over it. `ConfigStore.update` writes the whole in-memory config back (pretty-printed, sorted keys, defaults filled in); the weather location search uses it. Each settings struct has a hand-written `init(from:)` that falls back to the default for any missing or mistyped key. Array elements are stricter: a `Hotkey` needs `key` and `command` (a bad one is dropped alone, through `Lenient`), and a `Zone` without `tz` sends the whole `zones` list back to the defaults. `mail.gmail` is a Bool now, but older configs have an account list there, which decodes as on when non-empty. **When adding a config field, add it to the struct, its `init(from:)`, and the README's Configuration section** (the README documents the full default JSON).

### Notable data sources
- **Agents**: reads Claude Code's OAuth token read-only (never refreshes it) to probe usage limits: from `$CLAUDE_CONFIG_DIR/.credentials.json` (default `~/.claude`) if present, else the Keychain item `Claude Code-credentials` through `/usr/bin/security`, which needs no prompt. `TranscriptScanner` incrementally scans `~/.claude/projects/**/*.jsonl` (honors `CLAUDE_CONFIG_DIR`) with a persisted per-file offset cache.
- **Mail**: `MailSource` subclasses (`HeySource` runs the `hey` CLI's `watch` as a child process; `GmailSource` is one account of `GmailHub`, which asks PIM Bridge (github.com/ianneub/pim-bridge, which owns the Google sign-in) over its Unix socket for the account list, each account's unread inbox, sign-in and sign-out, and thread trash/untrash). `BridgeClient` speaks the socket's line-delimited JSON-RPC; `PIMBridge` in WidgetsCore builds and parses the messages. The bridge checks the caller's signature (identifier, signing certificate, hardened runtime) before every request and hangs up on anything else, which `BridgeClient` reports as "refused", distinct from "not running" (nothing at the socket). In turn `BridgeIdentity` checks the listener's signature on every connect (PIM Bridge's identifier, MenuWidgets' own Team ID or certificate, hardened runtime, no get-task-allow), so a process squatting on the socket gets nothing ("impostor"). So `build-app.sh` signs with `--options runtime` and `Assets/MenuWidgets.entitlements`; a new capability that the hardened runtime blocks (camera, contacts, …) needs its entitlement added there. Bridge-side changes belong in the pim-bridge repo, not here. `MailModel` diffs successive reads to post or withdraw notification banners. Sender, subject and snippet are from strangers: they go through `MailText.plain` (no bidi controls or invisible characters) and are shown only as verbatim text, and every URL the widget opens must pass `MailLinks.opens` (https to HEY or Google). The app runs under launchd with a short PATH, so `hey` is also looked up in mise/Homebrew/`~/.local/bin` paths.
- **Time**: the month calendar reads events through EventKit (`TimeCalendarModel`), asking for access the first time the popup opens.
- **Reminders**: EventKit, plus the private ReminderKit framework (`ReminderStore.swift`) only for the URL field.
- **Weather**: Open-Meteo always (current conditions, and days past NWS's seven), plus NWS for US forecasts; Core Location for the Mac's location when `weather.useLocation` is on. Location goes through `SharedLocation` (`WeatherLocator.swift`), which runs one locator while any widget follows it (`weather.useLocation`, and `time.useLocation` for the time pane's local row) and stops it when none does.

## Conventions

- Commit messages: an imperative, sentence-case subject with no prefix, then a body explaining the why in plain prose. User-facing strings and comments follow the same plain, concrete style.
- User-visible behavior changes generally come with a README update.
