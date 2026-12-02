# Claude Code Helper: agreed intent (2026-11-29)

## Goal
See what is going on in Claude Code, what it costs, and use the plan limits better.

- For: the author, but good enough for a stranger to download from GitHub and use.
- Success: without typing commands you know how much of the limit is left and when it returns; the window opens at a good time; you are warned before a session gets expensive.
- Language: the app, the code and every file in the repository are in English only.
- Look: native macOS app in Claude's style (cream `#f5f0eb`, dark `#1a1a1a`–`#262220`, borders `#3a3633`, accent `#d97757`, greys `#a8a29e`/`#78716c`; serif headings, monospace numbers), light and dark following the system.
- Data stays local. Every automation has its own switch and is off by default.
- RAM: never above 400 MB; background target below 100 MB.
- Out of scope: selling it, a website, notarization, other systems, switching models or clearing sessions on its own.

## Stage 1: limits, costs, views (built)
- Main window with a Dock icon; optional menu bar item (percentage, time to reset, cost, icon); optional floating window.
- 5-hour and weekly limits; cost per project, session and message; comparison with the plan price.
- Skills, plugins and connectors per project and per session, with what each skill does (read-only).

## Stage 2: scheduler and notifications (built)
- Start-of-work or reset time, per weekday, "open a window now", window chaining.
- Changed on 2026-11-30: scheduled cloud tasks are the only delivery; waking the Mac and catch-up are dropped for now. The user pastes the app's request into Claude, which creates the tasks.
- Added on 2026-11-30: the reset comes 1.5 h after work starts by default (work 15:00, reset 16:30), and a one-off plan for the next day that leaves the weekly schedule unchanged.
- Changed on 2026-11-30: the number of windows in a row (1-4) is set for each day separately.
- Notifications: expensive session, expiring cache, low and renewed limit, session waiting for an answer.

## Stage 3: the rest
- Queued task, handoff note, weekly report with model advice, keep the Mac awake.
- Pace forecast, live sessions, what eats the context, statistics and records.
- Plugin, MCP and hook manager (backup before every change), conversation search.

## Added on 2026-11-29
- Run a skill in the current session from the app: no documented way (checked 2026-11-30); the command can be copied.
- Disable individual skills: built for skills that do not come from a plugin.
- Proposed, not confirmed: move the live view of the current session into stage 2.

## Status of stage 3 (2026-11-30)
- Queued task: the app composes a request for a one-time task; it runs nothing itself.
- Per-server MCP and per-hook switches: not built; there is no documented, reliable way.

## Design decision
The whole interface uses the app's own style; the author rejected mixing it with native controls.

## Consent
Reading the Claude Code login, calling the undocumented usage endpoint, and renewing the login and saving it back to the Keychain: approved by the author on 2026-11-29. Renewal sits behind its own switch, off until the author confirms, because it may sign out Claude Code in the desktop app.

On 2026-11-30 the author told the work on the remaining features to continue: single-skill switches and "open a window now" with a per-task trigger token were built on that.

Changed on 2026-11-30: the app no longer reads or renews the login. Live limits run Claude Code's own tool with `/usage` instead (approved by the author), behind a new switch that starts off.
