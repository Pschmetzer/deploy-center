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

## Does the model fit the task?

Your rule as a default: Haiku for small things (looking up, formatting, a status, a simple fix), Sonnet for normal
implementation, Opus for architecture and hard or repeated errors. `deploys model-check` finds the sessions that do
not follow it.

```bash
deploys model-check                  # today's sessions with a hint: Opus to look something up, Haiku editing many files
deploys model-check --days 3 --all   # every session of three days, the fitting ones too
deploys model-check rule             # the rule in force
deploys model-check --json           # {rule, hints, sessions: [{session, project, model, size, why, verdict, suggest, ...}]}
```

Each session's main transcript is read (subagents choose their own model and are left out): the model most of its
answers came from, its first prompt (only matched against the rule's words, never shown or kept), the answers, the
tools it used, the files it edited and its failed tool calls. That gives a size:

| Size | When | Fits |
| --- | --- | --- |
| hard | the first prompt has a word of `hardWords` (architecture, migration, security, "schon wieder" …) or `hardMinErrors` (6) failed tool calls | Opus |
| large | `largeMinFiles` (8) edited files or `largeMinAnswers` (80) answers | Sonnet |
| small | at most `smallMaxFiles` (2) files and `smallMaxAnswers` (25) answers, and a word of `smallWords` or no edit at all | Haiku |
| normal | anything else | Sonnet |

Opus on small, normal or large work and Haiku on large or hard work are a **hint** (`use …`, with the model the size fits); Sonnet on small
work (`maybe haiku`) and on hard work (`maybe opus`) only a note. Change any key in `~/.config/deploys/model-rule.json`;
the others keep their default:

```json
{ "large": "opus", "smallWords": ["look up", "format", "status"], "hardMinErrors": 4 }
```

Nothing is switched: a session changes its own model with `/model`. MCP: `deploys_model_check(days?, all?)`.

## Sessions that turn in circles

A session that runs the same failing test again and again, or makes the same call over and over, burns tokens and
time without getting anywhere. Deploy Center marks it:

```bash
deploys control loops                # every session, with or without the plugin: the same error or call 3 times in 10 min
deploys control loops --n 4 --min 30 # stricter or wider
deploys control list                 # plugin sessions: ↻ in front and an "in circles: …" line under it
deploys control list --loops         # only those; exit 1 while one turns in circles (for a script)
deploys control alert                # one notification per loop (watch --notify runs it every round)
```

It reads the last 600 lines of each transcript written in the window (subagents left out) and counts:

- **the same error**: tool results marked as errors with the same text, numbers and spaces aside (`expected 200 got
  501` and `… got 502` are one error);
- **the same call**: tool calls with the same name and the same input. Read, Grep, Glob and the to-do tools do not
  count: reading one file three times is no loop.

The defaults are 3 times (`DEPLOYS_CONTROL_LOOP_N`) within 10 minutes (`DEPLOYS_CONTROL_LOOP_MIN`). What came again is
cut to 100 characters, with keys masked. The Mac app shows the hint on the session's row, lists it in the menu and
sends one notification per loop (quiet hours and muted sessions as for stuck ones). Nothing is stopped; to change a
session's course, send it a word: `deploys control send <session> "stop and rethink"`. This is separate from
`control nudge`, which acts only when you ask with `--yes`. MCP: `deploys_control_loops(n?, min?)`, and `loop` in
`deploys_control_list`.

## Sessions that grew too long

One task, one session, then archive it: a session that goes on and on carries a huge context into every answer and
mixes tasks. `deploys long-sessions` names the ones to archive and start anew:

```bash
deploys long-sessions                # sessions of the last two days over a limit, with the reasons
deploys long-sessions --all --json   # every session, with context, tokens, answers, prompts, tasks and reasons
deploys long-sessions limits         # the limits in force
```

| Limit | Default | Counts |
| --- | --- | --- |
| `contextMax` | 200000 | the context of the last answer (input, cache read and write) |
| `tokensMax` | 40000000 | all tokens of the session |
| `answersMax` | 400 | answers of Claude |
| `promptsMax` | 30 | prompts you typed (tool results do not count) |
| `compactionsMax` | 1 | how often it was compacted |
| `branchesMax` | 1 | git branches it ran on: more is more than one task |
| `prsMax` | 1 | pull requests it linked |
| `taskGapMin` | 45 | a prompt of 40 characters or more after this many quiet minutes counts as a new task |

Change any of them in `~/.config/deploys/long-sessions.json` (`{"contextMax": 300000}`). The advice is always the same:
archive it and start a new session with a short handover. Nothing is archived or ended here.
MCP: `deploys_long_sessions(days?, all?)`.

## The daily report

```bash
deploys claude-report               # today
deploys claude-report --yesterday   # yesterday
deploys claude-report --push        # and the one line to your phone (deploys notify)
```

```
Claude Code, today (2027-01-05)
  Sessions: 2, 6k tokens, $0.06 (estimate, API list prices)
  Models: claude-opus-5-5 5k ($0.05), claude-sonnet-5-5 1k ($0.01)
  Pull requests: 2 linked, 1 merged
  Failed builds: 1
    shop (vercel): Build failed
  Waited for you: 4 h 30 min
  Top wasters:
    1. shop s1-opus  $0.05  5k tokens  claude-opus-5-5
       Opus for a small task (the task names "status"): Haiku would do
Only a report: nothing was stopped, switched or archived.
```

| Line | From |
| --- | --- |
| Tokens, cost, models | the same reading as `deploys claude-usage` (an estimate at API list prices) |
| Pull requests | the pull requests the sessions linked that day; whether each is merged is asked with `gh api` (20 at most; `--offline` leaves it out) |
| Failed builds | the journal lines of that day with the result `failed` |
| Waited for you | the time between a session's last step and your next prompt; one pause counts up to 4 hours, so a night away is not waiting |
| Top wasters | the sessions of that day by cost; first those with a hint: the model does not fit the task (`model-check`), too long or several tasks (`long-sessions`), 20 answers or more with no file edited and no pull request |

`deploys morning` adds yesterday's line ("Claude Code yesterday: ..."), and `deploys digest` the Claude Code tokens of
its days. `--push` sends the line through `deploys notify` (the Mac, `DEPLOYS_NOTIFY_CMD` and the push webhook,
whichever is set up). The report starts, stops and archives nothing. MCP: `deploys_claude_report(yesterday?, offline?)`.

Tests use made-up transcripts (`DEPLOYS_CLAUDE_PROJECTS`) and a fixed clock (`DEPLOYS_CLAUDE_USAGE_NOW`, for loops `DEPLOYS_CONTROL_LOOP_NOW`, epoch seconds).
