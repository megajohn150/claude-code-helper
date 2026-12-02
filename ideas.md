# Ideas to build

Picked by the author on 2026-12-02 from two reviews of the app: one written as the head of a web agency with ten Max plans ("agency"), one as a solo freelancer ("solo"). Numbers in brackets are the numbers in those reviews. Nothing here is built yet.

Rules that apply to every item: English only in the app and the repository; use and extend the app's own controls in `Controls.swift` and colours in `Theme.swift` (no stock `Picker`, `List`, `Form`, toggles or buttons); every automation has its own switch and starts off; update `README.md` in the same commit as the change; one change per commit. Size: S is about an hour or two, M about a day.

## From the agency review

### Limits and live sessions

- **Weekly pace (agency 19, solo 17), S.** On the weekly limit card (and optionally as a menu bar figure): how much of the week has passed against how much of the limit is used, and what is left per day, e.g. "61% used, 45% of the week gone, about 8% a day left". Needs the weekly reset time (`Limits.week`) and a percentage, so it only shows with live limits or a fresh cached figure.
- **Clicking a notification opens its session (31), S.** `Notifier` has no `userNotificationCenter(_:didReceive:)` handler, so a click only brings the app forward. Put the session id in the notification's `userInfo`, and on click open that session in the Claude app (the same path as the "Open in the Claude app" button, which switches to Claude when the desktop app already has the session). Add notification actions: "Open", "Remind me in 10 min", "Mute this session".
- **Detect permission prompts (30), M.** Permission prompts leave nothing in the transcripts, so a session waiting for approval looks like "working". Claude Code's documented `Notification` hook fires with `notification_type: "permission_prompt"` after a prompt has waited about 6 seconds; its input has `session_id` (the transcript's id), `cwd`, `message` and `notification_type`, its exit code is ignored and it cannot change anything. Plan:
  - A switch "Detect permission prompts", off by default, that adds one entry to `hooks.Notification` in `~/.claude/settings.json` (matcher `""`), shown to the user before it is written. Command: append stdin plus a newline to `~/Library/Application Support/ClaudeCodeHelper/events.jsonl`, silence errors and always `exit 0`, so a removed app never causes a "hook error". Create the file first with mode 0600.
  - Extend `PluginSettings` to insert and remove one element of a nested array, keeping the other bytes, with backup, re-parse check and undo. Recognise our entry by `ClaudeCodeHelper` in its command; never touch other hooks.
  - Read `events.jsonl` incrementally like the transcripts; trim it after reading. A prompt counts as answered once the session's transcript has any entry newer than the event, so no second hook is needed. New `Session.permissionSince`; "Needs your permission" on Live now cards, in the activity menu bar figure and as a notification (same rules as "waiting").
  - Show "Hooks are disabled by your settings" when `disableAllHooks` is set. The same events also report `idle_prompt`, `elicitation_dialog`, `agent_needs_input` and sign-in problems.
  - Unverified: whether the desktop app's own permission dialog fires this hook (the docs say hooks fire in Desktop). Test before building the UI. Edits the user's config: needs the author's consent and an Opus review.
- **Sidebar badges (33), S.** "2 waiting" on the page that shows live sessions, and a small 5-hour limit bar at the bottom of the sidebar.
- **Stuck session (34), S.** A session whose same tool has been running for more than N minutes (`Session.runningTool` with no newer log entry) gets a mark on its card, and optionally a notification.

### Advice

- **Unused plugins and bloated start context (45), S.** Concrete tips from data the app already has (`Snapshot.pluginUsage`, `Session.loaded`, `startContext`): "plugin X adds about 12k tokens to every session and was never used", with a button that leads to its switch.
- **"What to do now" card (50), S.** One to three current tips at the top of the Overview, e.g. a prompt cache that expires in 3 minutes, a limit at 80% with time left, an unused plugin. Hidden when there is nothing to say.

### Menu bar and floating window

- **Ring icon (70, and solo 3), S.** A menu bar icon option that draws the 5-hour use as a ring, red from 85%. Keep separate clickable items for each figure: the author chose those on purpose over one combined item.
- **Quick actions in the cards (71), S.** In the menu bar cards: open the latest or waiting session in the Claude app, copy its handoff note, switch keep awake.
- **Configurable floating window (73), M.** Choose its figures (reuse `MenuBarConfig` and the menu bar editor), opacity, click-through, and hide it while the Claude app is in front or full screen.

### Layout and design

- **Grouped sidebar (76), S.** Section headings, e.g. Monitor (Overview, Statistics), Work (Projects, Sessions), Plan (Schedule), Setup (Skills, Plugins), with Settings pinned at the bottom. Keep ⌘1–⌘9 working.
- **Overview with hierarchy (77), M.** Two large ring gauges for the 5-hour and weekly limits with countdowns first, Live now above the history, smaller cost cards. Today every card has the same weight.
- **Statistics in tabs (78), M.** The page is one long scroll of eleven cards. Pinned tabs or anchors (Cost, Models, Context, Activity, Tools, Files), and a scope of All, Project, Session or a date range (today only All or one session).
- **Number formatting (80), S.** `Format.money` gives `$12345.67`. Use thousands separators (`$12,345.67`), a short form on cards (`$12.3k`) and on chart axes (`$1k`).
- **Less grey text (81), S.** Settings and Schedule are walls of explanation. Move most of it behind small "?" popovers in the app's own style.
- **Dropdown with search (82), S.** `Dropdown` lists everything; the session dropdown on Statistics has hundreds of rows. Add a search field and type-to-select.
- **Progress while reading the history (83), S.** The first run shows a spinner for about 25 s. Show "Reading 412 of 1,280 files" and the figures that are already known.
- **One Toolbox page (85), M.** Merge "Skills & Connectors" and "Plugins" into one page with tabs (Plugins, Skills, Connectors).
- **Report inside Statistics (86), M.** Make the Report a "This week" tab of Statistics, or a printable weekly digest.
- **Values on hover (88), S.** History and Statistics charts show a value only after a click; show it on hover too.
- **Colours per model (90), S.** A fixed colour for each model family on every chart and bar, so cost can be split by model at a glance (for example History bars stacked by model).
- **Appearance setting (93), S.** System, Light or Dark, density and text size. Colours stay in `Theme`.
- **Button hierarchy (94), S.** Destructive actions ("Forget the token", "Remove", undo) in the danger colour, clearer disabled states.
- **About window (95), S.** Version, licence, link to the repository.
- **Consistent type and spacing (97), S.** Card titles are 13, 14 or 15 pt in different places; add size and spacing tokens to `Theme` and use them.
- **Distinct page icons (98), S.** Report and Statistics look alike in the sidebar.
- **After a switch (99), S.** After a plugin or skill switch, say "Applies to new sessions".

### Release

- **Licence (100), S.** The repository has no LICENSE file, so strangers may not legally use it. The author picks the licence.
- **Signed and notarized release (103), M.** Needs the paid Apple Developer Program (99 USD a year), a Developer ID Application certificate and a notarization password the author stores in the Keychain themselves. Then `scripts/build.sh` signs with the hardened runtime, makes a DMG with `hdiutil`, notarizes with `notarytool` and staples. Check that running `claude`, `/usr/bin/script`, the Keychain and notifications still work under the hardened runtime. GitHub Releases needs a remote (there is none yet); a Homebrew tap is a small extra repository. Notarization is "out of scope" in `docs/intent/claude-code-helper.md`: update that first. Free fallback: publish the ad-hoc signed build with "Open Anyway" instructions in the README.
- **Screenshots and changelog (106), S.** Screenshots in the README (never ones showing real prompts) and a CHANGELOG.

### Performance

- **FSEvents instead of polling (111), M.** `TranscriptStore.refresh` walks the folder every 15 s (marked `shortcut:`). Watch `~/.claude/projects` with FSEvents for instant "answer ready" and less CPU; keep a slow poll as a fallback.
- **Cache the statistics (113), S.** `StatisticsView` computes `snapshot.statistics(...)` in `body` on every render. Compute it once per snapshot and scope.
- **Live limits interval (114), S.** Let the user pick 5, 10 or 30 minutes (now fixed at 10 in `AppModel.askForLimits`).

## From the solo review

- **Ring icon (solo 3).** Same as the ring icon above.
- **Time per project (solo 25), S.** Working time per project per day and month, shown on the project and in Projects. No export. The data exists (`Message.worked`, pauses over 10 minutes left out).

## Maybe (the author is not sure yet)

- **Update check (agency 104), M.** "A new version is available" from GitHub Releases. Network use, so a switch that starts off. Sparkle would add a dependency; a plain check of the latest release does not. Needs GitHub Releases first.
- **CI (agency 108), S.** GitHub Actions running `swift build` and `swift test` on every push. Needs a GitHub remote.
- **Git link (agency 115), L.** Commits made during a session and the cost per commit ("this landing page took 4 h and $38"). Needs project folders, which the app deliberately does not read (macOS permission prompts): ask for each folder with `NSOpenPanel` and keep a security-scoped bookmark. Branch names are already in the transcripts (`gitBranch`), which could be a cheaper first step.
