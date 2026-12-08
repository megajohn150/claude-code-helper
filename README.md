# Claude Code Helper

A native macOS app that shows what Claude Code is doing on your Mac: how much of your limits is used, what your work would cost at API prices, and which skills and connectors your sessions have. It can also plan when your 5-hour windows should open.

Early version. Not affiliated with Anthropic.

## Features

- **Limits:** 5-hour and weekly windows, with reset times. Live percentages are optional (see below). With a percentage, the weekly card also says how much of the week has passed and a daily budget: the percent left, divided by the calendar days left with today counted as a whole day. The budget is fixed when the day starts and does not shrink as you use it; if you go over it the card says so. The day's starting percent is the last one seen yesterday (or the first one seen today if the app was off), and on the day the week renews there is no budget until the next day. The app keeps that one small record in its settings. The sidebar shows how many sessions are waiting for you next to Overview, and the 5-hour limit with its reset time at the bottom.
- **What to do now (Overview):** up to three short tips at the top, shown only when there is something to say: a prompt cache that expires within 5 minutes (sessions over 50k tokens), a limit at 80% or more, and an enabled plugin that was never used but costs context. Computed from data the app already has.
- **History (Overview):** a cost chart over the whole recorded history by day, week or month that scrolls back in time. The bars are stacked by model family (Opus, Sonnet, Haiku, other; each has one colour in the whole app, also as a dot in Statistics) and the hover label gives the split. Hover a bar for its value; click it, or step with the arrows, to see that period's cost, how it compares with the one before, and its most expensive sessions; click a session to open it. The Today, This month and All recorded cards show yesterday, last month and the first recorded day. The session cards under "Live now" open their session too, and show the tool being run; when a tool has run for over 5 minutes with nothing new in the log, the line turns red (it may be stuck or waiting for your approval, which the logs cannot tell apart).
- **Live now:** the sessions active in the last hour on the Overview, with whether each is working or waiting for you, the tool it is running, its cost, context size and the time its prompt cache has left. Updates every 15 seconds, judged from the session log.
- **Schedule:** pick, for each weekday, when work starts (the reset comes 1.5 h later unless you change that) or when you want the reset, and one to four windows in a row, set separately for each day. The app works out when the opening message has to go out, warns about times that would open nothing, and copies a request that you paste into Claude Code to create the scheduled cloud tasks. "Tomorrow only" gives the next day different hours or no messages without changing the weekly plan; the same request then takes that weekday out of the recurring tasks and adds one-time ones, and you copy it again afterwards to put them back (the page says so, and the notification can remind you). The app cannot create, read or remove those tasks itself. Each run uses a little of your limit. A notification (off by default) about a finished one-off day or, with live limits, a window that did not open. A one-off cloud task has been seen to open a window; recurring ones have not been tried.
- **Forecast:** when the weekly limit will be full if you keep the current window's average pace. There is none for the 5-hour window: over 5 hours it is mostly noise.
- **Costs:** per project, session, message and model, today, this month and all recorded history, and how that compares with your plan price.
- **Handoff note:** copies a summary of a session's latest requests, to paste into a fresh one.
- **Statistics:** one page for everything, for one project or for one session (by default the one working now), over all time, the last 7 or 30 days or this month, split into tabs (Cost, Context, Activity, Tools, Files; Activity is left out for one session, and the Trends card for a chosen period). With a period chosen, tools and files cover the whole of every session active in it. Contents: cost and tokens by model, the share of subagents and the advisor, working time, messages and the most expensive ones, week and month against the previous ones, use of 5-hour windows, Opus against Sonnet and Haiku prices, context size and where messages became expensive, activity by hour and weekday, plugins, skills, connectors and tools with how often each was used, and files changed. Window use and cost per file are approximations from this Mac's logs; tool use and file changes are missing for sessions whose logs were deleted before this page existed. The hour and context-growth charts show their value when you hover a bar or point.
- **This week (tab of Statistics, only for all projects and all time):** the last seven days against the seven before, cost by model, what the same tokens would cost on Sonnet, the dearest sessions, and all-time records. It used to be a page of its own; ⌘1-⌘7 now follow the sidebar (Settings is ⌘7).
- **Open a window now:** starts a cloud task you made yourself, through its API trigger. You paste the trigger address and its token once (see "Open a window now" below). Not yet tried against the real service.
- **Task after the reset:** write what Claude should do, pick a folder, and copy a request for a one-time task in the Claude app, timed a few minutes after the open window ends. The app runs nothing itself.
- **Open a session:** a button asks Claude Code's command line tool, if installed, to open a session in the desktop app (`claude --desktop --resume`, run through `/usr/bin/script` because the tool insists on a terminal). A session the desktop app already has open brings the Claude app to the front instead; it opens on the session it last showed, as the app offers no way to pick one.
- **Search:** sessions by title, project or the start of any prompt. A button searches the full text of prompts and answers in the transcripts still on disk; tool output is left out.
- **Skills and connectors:** what each project and session had available, what was used, what each skill does, plugin versions and sign-in or connection problems. A button copies a skill's command to paste into Claude. Skills that do not come from a plugin can be switched on and off, unless set to another mode such as `name-only` (see "Changing your settings"); new sessions in the desktop app have been seen to follow a switch to `off`.
- **Context:** what a session loaded besides the conversation (system prompt, tool definitions, instruction and memory files, skill, agent and connector lists), measured at the first and latest reply, with each item's size estimated from its text. Sessions logged by older Claude Code versions show only part of this.
- **Plugins:** switch installed plugins on and off, and see claude.ai account plugins, with the size of their skill, agent and tool lists and whether they were ever used. Whether the desktop app follows a switch has not been confirmed yet. See "Changing your settings" below. A "Worth a look" card at the top names up to three enabled plugins that were never used but put 3k or more tokens into every session.
- **Notifications (off by default, each with its own switch):** a session that has become expensive or long (you set both thresholds: $1 to $20, and 100k to 750k tokens of context), a prompt cache about to expire, a limit at 80% and its renewal, a reply that has just finished, a session that has asked a question or offered a plan and waited 2 minutes (permission prompts are not detected). Those last two are not sent while the Claude desktop app is in front, nor when you looked at it after the session stopped (the app only notes when Claude was in front; it reads nothing from it). Notifications are removed from the Notification Centre after 5 minutes, and the "ready" and "waiting" ones as soon as you go to the Claude app. Clicking a notification about a session opens that session in the Claude app, like the "Open in the Claude app" button (or on the Sessions page if the `claude` tool is not found). The app has to be running.
- **Keep awake (off by default):** holds off idle sleep while Claude Code is working. A closed lid still sleeps.
- **Views:** main window, optional menu bar item, optional always-on-top mini window. Light and dark.
- **About window:** "About Claude Code Helper" in the app menu shows the version, the licence and a link to the repository.
- **Working time per project (Projects):** each project card shows the time worked today, this month and in all, with pauses over 10 minutes left out and counted by the day of the prompt. Sessions running side by side count separately.
- **Live updates:** the app watches `~/.claude/projects` (FSEvents) and reads new log lines about a second after Claude Code writes them, so "answer ready" and "waiting" arrive sooner; a slow check every 30 seconds covers missed events and the clocks.
- **Buttons:** actions that remove or revert something (Forget the token, Remove, Undo the last change) have red text and outline; disabled buttons are greyed out and dimmed.
- **Appearance (Settings):** theme System, Light or Dark (the app's windows, panels and menu bar cards follow it), text size Small, Normal or Large (0.9, 1 and 1.15 times) and density Comfortable or Compact (tighter cards and page spacing). Text size and density apply to the app's windows; the menu bar items and their cards keep their own sizes. All default to the earlier look.
- **Floating window (Settings):** choose its figures from the same 12 as the menu bar (on or off, Short/Normal/Full, order; the 5-hour and weekly percentages carry a bar), its opacity (30-100%), whether clicks pass through it (then it cannot be moved or closed with the mouse, only from Settings or the menu bar panel; off by default) and whether it hides while the Claude app is in front (off by default). It keeps its own choice, separate from the menu bar's, and starts with the 5-hour and weekly limit, today's cost and the context. It does not detect other apps in full screen, only the Claude app being in front.
- **Overview layout:** the 5-hour and weekly limits come first as two large rings (red from 85%), in two equal cards, each with the ring on the left, the countdown, reset time and (for the week) pace and budget on the right and the cost line underneath; Live now follows, then smaller cost cards and the history chart. Without a known percentage the card shows the countdown only.
- **Money format:** amounts show thousands separators ($1,836.71); the menu bar's Short detail, chart axes and the "All recorded" card from $10,000 use a compact form ($1.8k, $12.3k, $1.2M).
- **Notes behind "?":** longer explanations in Settings and Schedule sit behind a small "?" next to the control they belong to; warnings, errors and the notes on what is read or sent stay on the page.
- **Search in lists:** a dropdown with more than 25 entries (sessions, projects) has a search field at the top, active when it opens; every word you type must appear in the entry, Enter picks the first match.
- **First read:** while the history is read for the first time (or after the index format changed) the window shows a bar and "Reading 412 of 1,280 files". Totals so far are not shown until the read is finished.
- **Toolbox:** one page with three tabs: Plugins (switches, context cost, unused ones worth a look), Skills (per project, used markers, switches, copy command) and Connectors & MCP servers. The tab is remembered.
- **Sidebar:** pages grouped under Monitor (Overview, Statistics), Work (Projects, Sessions), Plan (Schedule) and Setup (Toolbox), with Settings and the 5-hour limit pinned at the bottom; ⌘1-⌘9 follow that order. The list scrolls when the window is low.
- **Menu bar (Settings):** every figure you switch on is its own item in the menu bar, and clicking it opens a card for that topic (the 5-hour or weekly limit, the costs, the latest session or its context, the sessions in use) with an "Open in app" button that opens the main window on the right page. The cards also open over a full-screen app, and open without bringing the main window forward and close by themselves when you click anywhere else, switch app or Space, press Esc or open another pill, and each has a Quit button. The Claude icon is an item too and opens the summary panel. Closing the main window leaves the app running in the menu bar; the Dock icon or "Open in app" brings the window back, and Quit (in any card, or ⌘Q) ends the app. Choose from 12 figures (5-hour and weekly limit used and time to reset; today's share of the weekly limit used, as 10/16%, the same figures as "a day today" on the Overview; cost today, this month, this week, in this window and of the latest session; context size of the latest session; sessions working or waiting), put them in any order, give each Short, Normal or Full detail (the room it takes), pick the icon (the Claude one is read from your installed Claude app; the Ring one draws the 5-hour use as a circle that turns red from 85%) and the mark between items, and set a left and a right margin of up to 24 points. A preview shows the result and the bar follows each change within a second. The items are created once and only hidden or shown when a figure appears or goes (for example a reset time), so they keep their place in the bar when another app adds or removes its own item; they are rebuilt only when you change the order. The session cards (latest session, context, sessions in use) also carry quick actions: open the session in the Claude app, copy its handoff note and, on the sessions card, switch keep awake. Items are drawn as pictures, so their text does not adapt to a very narrow bar.

### Planned

- Waking the Mac as an alternative to cloud tasks.

## Requirements

- macOS 14 or newer
- Xcode (to build)
- Claude Code, from the Claude desktop app or the command line

## Install

There is no download yet; build it from source:

```bash
sh scripts/build.sh
```

```bash
open "dist/Claude Code Helper.app"
```

The app is ad-hoc signed, not notarized.

## Data and privacy

Read on your Mac:

| What | Why |
|---|---|
| `~/.claude/projects` | session history: costs, messages, skills, connectors, names of the tools called and paths of the files they edited |
| `~/.claude` settings, skills and plugins | skill descriptions and plugin state |
| `~/.claude.json` | plan type and the last saved limit values |
| Claude desktop app session files | connector names only |

The app keeps an index, including short previews of your prompts and the paths of edited files, in `~/Library/Application Support/ClaudeCodeHelper`, readable only by your user. Notifications, when switched on, show session titles, which can contain the start of a prompt. With live limits off and no trigger saved, the app sends nothing. It never reads your Claude Code login.

### Changing your settings

The app writes to one file of Claude Code, only when you click a switch under the Toolbox (Plugins or Skills tab): `~/.claude/settings.json`. It changes that plugin's value under `enabledPlugins`, or that skill's value under `skillOverrides` (`off` or `on`), and leaves the other bytes as they were. First it saves a copy to `~/Library/Application Support/ClaudeCodeHelper/backups` (the newest 20 are kept, readable only by your user; the file can contain secrets you put there). An undo button reverts the last change. If the file cannot be read as plain JSON, nothing is written. Plugins installed only for single projects can be switched off for your user but not on, and plugins from your claude.ai account have no switch, because the desktop app loads them whatever the local setting says. New sessions pick a change up (the page says so after each switch; running sessions keep what they started with); project settings can override it.

### Open a window now (off until you save a trigger)

The address and token you paste are stored in the app's own Keychain item, `io.github.claude-code-helper.trigger`, written through the `security` tool; other programs running as you can read it the same way. The app accepts only `https://api.anthropic.com/v1/claude_code/routines/…/fire` addresses, sends the token only there and only when you click the button, and follows no redirects. "Forget the token" deletes the item. The token starts that one task; revoke it on claude.ai.

### Live limits (off by default)

Every 10 minutes (or every 5 or 30, as you choose in Settings), and every 90 seconds while a session is working, the app runs Claude Code's command line tool, if installed, with `-p /usage` and reads the 5-hour and weekly percentages and reset times from its answer. The tool uses your Claude Code login and talks to Anthropic; the app reads no login, but running the tool may renew that login, which the Claude desktop app may share. The question uses none of your limit (no model call). It runs in `~/Library/Application Support/ClaudeCodeHelper/usage` with customisations, tools and session saving switched off, and switches itself off if an answer ever involves a model. Each run takes a few seconds and about 200 MB of memory. The tool must be signed in (`claude auth login`) and may update its own files.

This use of `/usage` is undocumented, so an update of Claude Code can break it; the app then falls back to estimates. Anthropic has not said whether it allows other apps to run the tool this way. Use it at your own risk.

## Accuracy

- Costs are estimates from a built-in price table (November 2026). Calls that Claude Code does not log are missing, so totals tend to be slightly low. They are API list prices, not what you pay on a subscription.
- Without live limits, percentages come from what Claude Code last saved. When that is out of date, the app shows an estimated reset time marked `~` and no percentage. Estimates only see Claude Code activity on this Mac.

## Development

```bash
swift test
```

Optional checks: `CCH_REAL=1` reads your real history, `CCH_KEYCHAIN=1` uses a temporary Keychain item, `CCH_LIVE=1` asks the installed tool for your real limits.

`Sources/Core` holds parsing, pricing, limits, the schedule and every write (settings and Keychain); `Sources/ClaudeCodeHelper` holds the app.

## License

MIT, see `LICENSE`.
