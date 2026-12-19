# Watching Claude Code sessions

What the Claude Code sessions on this Mac use, and which of them need a look. Everything here only reads the local
transcripts (`~/.claude/projects`, or `DEPLOYS_CLAUDE_PROJECTS`) and shows or tells: nothing is capped, blocked, ended
or archived. No message text is shown or kept, only numbers, models, folders and times.

German: [CLAUDE-WATCH.de.md](CLAUDE-WATCH.de.md)

## Tokens and cost per session

```bash
deploys claude-usage                 # the last 7 days: per model, project, day and the dearest sessions
deploys claude-usage --today         # since midnight (the menu bar's daily sum)
deploys claude-usage --days 30 --project shop-web --top 5
deploys claude-usage --session 3f2a  # one session (its id or the start of it)
deploys claude-usage --today --json  # {days, from, to, priced, answers, total, byDay, byModel, byProject, sessions}
```

Each answer of Claude carries its token counts in the transcript: input, output, cache write and cache read. One answer
written as several lines (streaming) counts once. Subagent transcripts count for the session that started them. The
numbers are as current as the transcripts, so a session that is still working shows what it has used so far.

The cost is an **estimate at API list prices** in USD per million tokens. A Claude subscription does not bill per
token, so read it as the weight of a session, not as a bill. The built-in table knows the current Opus, Sonnet, Haiku
and Fable models and falls back to the family for others. Your own prices go into `~/.config/deploys/claude-prices.json`;
the longest key that starts the model id wins:

```json
{ "claude-opus-5-5": { "in": 4, "out": 20, "cacheWrite": 5, "cacheRead": 0.2 } }
```

A model with no price shows `-` and `priced` is `false` in the JSON.

- **Mac app:** in the menu, "Menu bar shows" → "Claude tokens today" puts the day's sum next to the icon; the
  menu has a line with tokens and the estimate.
- **MCP:** `deploys_claude_usage(days?, today?, project?, top?)`.

Tests use made-up transcripts (`DEPLOYS_CLAUDE_PROJECTS`) and a fixed clock (`DEPLOYS_CLAUDE_USAGE_NOW`, epoch seconds).
