# Timeglade in detail

Hours per project, split into **active** (you at the keyboard, with a project's window in front) and
**background** (Claude Code working on a project while you're away or in another app).
Background time and the Claude Code details only appear if Claude Code has been used on your Mac.

Timeglade is one native macOS menu-bar app. Its only dependency is Sparkle, for updates: no ActivityWatch, no Wakapi, no Python.

```
front app + window title + idle time (every 5 s)  ─┐
Claude Code logs  (~/.claude/projects/**/*.jsonl)  ─┴─► 30-second ticks ─► timeglade.db ─► menu bar + Details window
```

Beyond the dev lens, Timeglade is a general time tracker. The popover and Details window switch between
**Projects**, **Apps**, **Sites** (and **Pages** in Details): time at the computer per app, per website and per page title,
from the same samples (only counted while you were at the keyboard). Sites come from the browser address bar when
macOS exposes it, otherwise from the window title. Private/incognito windows are never recorded (only that a browser was open).
A daily rollup (`usage` table) is kept forever; the raw titles are deleted after 30 days.

Rows show icons: app icons from the installed apps, site icons read from your browsers' own favicon caches (nothing is
downloaded), and project icons found inside the project folder (Xcode app icon sets, Android launcher icons, web
favicons/touch icons, ...). Sites can be opened to show the pages visited on them; the Details window can group pages by site.

The **GitHub** view shows your activity (commits, pull requests opened and merged, reviews, top repositories, a
contribution heatmap, recent commits) through the GitHub CLI you are already signed in with (`gh auth login`).
Timeglade never sees or stores a token.

**Meetings** shows time in calls and meetings (Zoom, Microsoft Teams, Google Meet, FaceTime, Webex, Slack huddles),
in the calendar (Google Calendar page or app, Apple Calendar) and in messaging (WhatsApp, Telegram, Slack, ...).
A call is detected when the microphone is in use during a meeting window or while Zoom's meeting helper / FaceTime is running
(reading the microphone state needs no permission); meeting, calendar and messaging windows otherwise count while you're at the keyboard.

**Profiles** tag your time: pick the profile you're working under ("Tracking as", in the popover or the right-click menu) and
filter every view by profile ("All profiles" / a profile / "No profile"). Time is tagged when it is recorded, from a log of
when you switched, so switching is instant and earlier time keeps its profile. Claude's background "agent time" isn't profile-tagged.

**Hide tabs you don't use** (the Tabs button in the window, ⋯ menu > Tabs, or right-click > Tabs). A hidden tab also stops the
data source only it needs: Projects stops the Claude log reading and tick building (and the menu-bar time), Apps/Sites/Pages stop
their rollups (Sites and Pages also stop reading the browser address bar and favicons), Meetings stops the microphone check,
GitHub stops the `gh` calls. Window sampling stops only when every tab that uses it is hidden. Collected data is kept.

**Periods**: Day, Week, Month and Year count either calendar periods (today, this week, this month, this year;
the default) or rolling windows (today, the last 7 days, the last 30 days, the last 12 months, today included).
The line under the period tabs always says which dates are counted ("This month · Dec 1 – today"); click it to switch.
The choice is also in Settings → General, applies to every tab including GitHub, and is remembered. Comparisons follow it:
calendar compares with the same part of the previous period ("last month so far"), rolling with the previous equal
window ("previous 30 days"). Weeks start on Monday. GitHub's contribution graph always shows the last year.

There is one view: the menu-bar popover, and the same view in a resizable window ("pop out" button, or right-click >
Open in Window) that also adds the all-time period, the Pages tab, longer GitHub lists and the tab settings.

Each 30 s slot gets exactly one label, so totals never double count:

1. You're at the keyboard (input in the last 3 min) and the front window names a project (title or URL), or it's a
   dev tool (Xcode, Simulator, Ghostty, Claude, Linear, ClickUp, browsers…) used in the last 15 min on one → **active**.
   Terminals and editors follow your latest Claude prompt.
2. Otherwise, a Claude Code session is working on a project → **background**.
3. Otherwise nothing.

"Claude worked" in the app is all agent time on a project, even when it overlaps your own.

## Claude usage limits (optional)

Off by default. Turn it on in Settings › Claude. Timeglade then adds a Claude tab with a gauge per plan limit (5-hour,
weekly, weekly per model) and its reset time, when the hand-off level comes at the current pace (or that the reset
comes first), and a chart of the last hours with the projected lines toward the warn and hand-off levels, for all
limits or one. With more than one account there is an account picker; it starts on the most recently updated account,
and accounts whose latest reading is from before a limit reset are marked "old reading". The menu bar can also show the highest
limit (`5h 51%`) or only a warning sign from the warn level on.

Timeglade doesn't measure usage itself. It reads what the `claude-handoff` shell tool saves, and changes nothing:
- the data folder (default `~/.local/state/claude-handoff`): `latest/<account>.json`, the newest reading per account,
  `{updated_at, account, profile, source, windows: [{label, pct, resets_at}]}`, and `history.jsonl`, one reading per
  line, `{t, account, ...}`. Times are Unix seconds.
- the command (default `~/.local/bin/claude-handoff`): `claude-handoff project` prints the pace (% per hour), the
  estimated value now and the projected times to each threshold. Timeglade runs it once a minute per selected account,
  with `CLAUDE_HANDOFF_ACCOUNT` and `CLAUDE_HANDOFF_STATE` set.

Both paths can be changed in Settings › Claude. Without the command Timeglade shows the last readings and no pace.
When neither exists, or there are no readings yet, it says so and does nothing else.

## Install / rebuild

```bash
Timeglade/build.sh --install             # builds, makes the icon, signs, installs to /Applications and starts it
                                         # (first stops every older copy so two instances never coexist)
Timeglade/build.sh --install --no-open   # same, without starting it (then open it from Finder)
```

Logs: `/usr/bin/log show --last 1h --style compact --predicate 'subsystem == "com.chelonelabs.timeglade"'`

The first time you open Timeglade by hand, a short setup window explains what it tracks, lets you turn tabs off,
and checks the permissions live: **Window titles** (enable Timeglade under System Settings → Privacy & Security →
Accessibility; without it time is matched by app only), the menu-bar icon, and Launch at login.
The build signs with your Apple Development identity, so the permission survives rebuilds.

Opening Timeglade by hand (Finder, Spotlight) shows its window; a launch at login stays in the menu bar.

**Settings** (⌘, or the gear / ⋯ / right-click menus) has six tabs:
- **General**: Launch at login, window-title permission, calendar or rolling periods, Run Setup Again…
- **Tracking**: which tabs Timeglade shows, and so what it records.
- **Profiles**: the active profile, new ones and deleting them.
- **Shortcuts**: the shortcuts that work from any app, and the ones inside Timeglade.
- **Data**: live status (window sampling, last update, Claude logs, GitHub), the data folder and the project rules.
- **About**: version, updates, support and help.

**Shortcuts from any app:** ⌃⌥⌘T opens or closes the menu-bar panel, ⌃⌥⇧⌘T opens the window. Each can be
changed or turned off in Settings, which also warns when another app already uses the combination.

## Updates

The downloaded app checks GitHub for a new version once a day, using [Sparkle](https://sparkle-project.org). You can turn that off in Settings › About, or check by hand from the menu. Nothing about you or your Mac is sent with the check. Copies you build yourself don't check.

## Releasing

`Timeglade/build.sh --release` builds for Apple silicon and Intel, signs with the Developer ID certificate, sends the
app to Apple for notarization, and writes `build/Timeglade.zip`, the update feed `build/appcast.xml` and the Homebrew cask `build/timeglade.rb`. It needs a
`notarytool` keychain profile named `chelonelabs-notary`. Raise `VERSION` and `BUILD` in the script first, and publish
the zip and the feed as release `v` + `VERSION`.

## Where things live

`~/Library/Application Support/Timeglade/`
- `timeglade.db`: ticks, Claude spans, prompts and raw window samples (titles are deleted after 30 days).
- `config.json`: project rules. Every folder under `~/Development/{Apps,Games,Tools,Websites}` and `~/Development`
  is a project, Claude worktrees count toward their parent, and a window counts for a project when its title or URL
  contains the project name or one of its `keywords`. Edit and restart (rules also reload every 10 min).

Claude Code deletes its old logs. To keep them for longer, set `cleanupPeriodDays` in `~/.claude/settings.json`.

## Developer checks

Build the app first, then run these from the `Timeglade` folder:

```bash
alias timeglade=build/Timeglade.app/Contents/MacOS/Timeglade
TIMEGLADE_DATA_DIR=/tmp/x timeglade --test-ingest --compare old.db   # parse all logs, compare with another db
timeglade --test-live 40                                           # run the engine for 40 s and print what it recorded
timeglade --snapshot out.png week                                  # render the popover to a PNG
timeglade --snapshot-settings /tmp/settings                         # capture each Settings tab (needs Screen Recording; the folder must exist)
timeglade --snapshot-limits out.png ~/.local/state/claude-handoff ~/.local/bin/claude-handoff   # capture the Claude limits panel (Screen Recording)
timeglade --test-periods                                           # check calendar and rolling date ranges
# check the shortcut fields; runs the bare binary, so the app's own shortcuts stay as they are
DYLD_FRAMEWORK_PATH=.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64 .build/release/Timeglade --test-shortcuts
```
