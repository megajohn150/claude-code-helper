# Statistics page: agreed intent (2026-11-30)

- Outcome: a new **Statistics** page with a scope choice: All, or one session (by default the one working now).
- User: the author, later people who get the app from GitHub.
- Why: everything about Claude Code use in one place.

## Content, for both scopes
- Cost and tokens (input, output, cache), by model.
- Messages: count, average cost, most expensive.
- Plugins, skills, connectors and tools: available, used, how many times.
- Working time and context size.
- All only: sessions, days, projects, activity by hour.

## Chosen extras
- Use of 5-hour windows by session and model (approximate, by cost).
- Opus compared with cheaper models (same tokens, their prices).
- Context growth, and where messages became expensive.
- Subagents and advisor share of cost.
- Hour by weekday map.
- Week and month trends against the previous ones.
- Files changed per session and their cost (approximate).

In the session scope, extras that span sessions show the session's share, or are left out where that means nothing.

## Success
Choosing a session narrows every number to it; All agrees with the Overview.

## Constraints
Only this Mac's logs; English; the app's own style; no new permissions. Numbers may be missing for sessions whose logs are gone.

## Out of scope
Separate extras for cache efficiency, skill and plugin cost, and tool errors; export; comparing two sessions; changes to Report and Sessions.
