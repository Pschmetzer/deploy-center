# The chat in the Mac app

Write what should be done. The chat finds the project and hands the work to Claude Code sessions in the cloud. It also answers questions, for example what is waiting to go live.

## Where to find it

**Windows → Chat** in the main window, or **All Sessions …** in the menu. In that window, pick **New chat** or an earlier chat in the list on the left.

The chat needs the Claude Code CLI and at least one saved Claude account that is signed in (`deploys prs claude add work`, see [PRS.md](PRS.md)). The CLI's own login alone is not used.

## Keys

- Return sends, ⇧Return starts a new line.
- Esc or the stop button ends the running answer.
- ⌘N opens a new chat.
- ⌘V adds a copied picture or file; dropping a file on the field does the same. The chat sees pictures. Any other file comes in as a path; the chat may ask you to let it read that file. Pasted pictures are kept in `~/.config/deploys/chat-images` and go when you delete the chat.

## Sidebar

- At the foot: how much of the week all accounts together have free (the average, whatever their plan). A click shows each account and when its new quota starts.

## Model

The **Model** menu in the input field offers Haiku, Sonnet (the default) and Opus. Your choice answers in the chat and is passed to the sessions it starts. If your message names another model, the chat is told to use that one for the sessions. A session started through a [Claude routine](TASKS.md) runs on the model of that routine.

## Several Claude accounts

The chat hands work out with `deploys dispatch start`. Each session goes to the account with the fewest sessions out for the quota it has left. A saved account starts sessions itself once you have allowed it: **Hand out tasks > Allow accounts …** (`deploys dispatch approve`). An account with a [Claude routine](TASKS.md) gets sessions through the routine, without this step.

The chat itself is not tied to one account: when its account is full or signed out, the next one goes on with the newest part of the conversation.

A task that finds no room waits. **Hand out tasks** lists it, and you can take it back there. It goes out the next time the dispatcher runs: when you hand out more tasks, with `deploys dispatch tick --yes`, or every 10 minutes after `deploys dispatch schedule on`. Both commands also start sessions for the open items of your backlog files.

Rules that hold for every task go into `~/.config/deploys/dispatch-rules.md` (`deploys dispatch rules edit`), for example "- Keep pull requests small.". Their text is added to the brief of every session, on every account. Never put secrets there: such a text is refused, and nothing starts until it is gone.

## Cloud sessions without a sign-in

For a session that Deploy Center handed out, the window shows its tasks and the pull requests it opened, with what Claude wrote into them. This is read from GitHub with `gh`, so no sign-in at claude.ai is needed. It is not the session's conversation.

**Write to this session** opens the page on claude.ai, which asks for a sign-in once per account. Cloud sessions that Deploy Center did not start can be in the list too, but their tasks and pull requests are not shown this way.

## What it may do

By itself the chat hands out or takes back tasks and reads: the state of your projects (for example `deploys status`, `changed`, `why`, `logs`) and pull requests and issues on GitHub (`gh pr view`, `gh issue list`).

For everything else a card shows the exact command or path, and the chat goes on after your answer:

- **Allow**: this one time.
- **Always allow**: this very command, or reading in this project. The **Model** menu lists these under **Always allowed**; a click there makes the chat ask again.
- **Decline**: nothing runs.

There is no **Always allow** for commands that go live, roll back, merge, push, delete or send, or that start a script. The chat asks for these every time. A command inside a script does not show on the card, so read what you allow. Files with keys (`.env`, `*.pem`, `~/.ssh` and others) are refused without a question. This covers the chat's reading and commands such as `cat`, not a script you allow.

It starts sessions without asking first, and they use your quota. The sessions are told to open pull requests and never to deploy or merge. Where auto-deploy is still on, or a pull request is merged by the [PR watcher](PRS.md) you turned on, a merge can go live without you: see [AUTO-DEPLOY.md](AUTO-DEPLOY.md).
