# Control the Mac from the iPhone

The iPhone app can ask this Mac to do what `deploys` does: look at Claude sessions and send them a message, merge pull
requests, and, if you switch it on, deploy and roll back. The phone never gets a shell. It signs a command from a fixed
list; the Mac checks it again and runs a fixed `deploys` command. This page is the specification; `deploys remote` is the
Mac side (`lib/x-remote.sh`).

## Transport

The iCloud Keychain, in the direction opposite to the [phone feed](IPHONE.md): the same access group as the keys and the
feed, so there is no new entitlement and no new host. The phone writes one item per command, `cmd.<uuid>`; the Mac app
looks every 5 seconds, hands the item to `deploys remote exec` on stdin and writes the answer as `ack.<uuid>` (cut,
masked). Old `cmd` and `ack` items are removed after a day. If the median delay ever passes 30 seconds, CloudKit is the
next step; nothing else changes.

## Pairing

1. The iPhone makes a P-256 key in the Secure Enclave (it never leaves) and shows its public key.
2. The Mac app shows the fingerprint of that key (`deploys remote fingerprint`): the SHA-256 of the DER form, in groups
   of four hex digits. You compare it with the phone and confirm on the Mac.
3. `deploys remote pair <device> --name <name> --fingerprint <fp>` keeps the public key in
   `<config>/remote/devices/` on this Mac only. It is not synchronised. Without the confirmed fingerprint nothing is paired.
4. `deploys remote unpair <device>` removes it. The phone is unknown from then on.

## A command

One JSON object, never a secret in it:

```
{"args":{},"dev":"phone-a","exp":1797606240,"iat":1797606000,"id":"7b2f...","pin":null,"seq":12,"v":1,"verb":"status"}
```

Canonical form: keys sorted, no spaces, UTF-8, `/` not escaped. The phone signs the SHA-256 of exactly these bytes
(ECDSA P-256, DER). The envelope that goes to the Mac is `{"c":"<the canonical text>","s":"<base64 signature>"}`; the Mac
verifies the bytes of `c` as they are, so there is nothing to normalise.

The Mac checks, in this order: signature, device, `v` is 1, `exp` in the future and at most 5 minutes after `iat`, `iat`
not more than a minute ahead, `seq` above the last of that device, an `id` it has not journalled, the class switched on,
the verb, its arguments (each of a fixed shape: no free argument, none starts with `-`), and for `live` the pin.
A command that passed the signature and the time uses its `seq` up, whatever happens next.

### Keychain items (one each, same service and group as the keys)

| Account | Written by | Content |
| --- | --- | --- |
| `pair.<device>` | phone | `{"dev","name","pem"}`: the public key to pair; the Mac works out the fingerprint itself |
| `cmd.<uuid>` | phone | the envelope `{c, s}` |
| `ack.<uuid>` | Mac | the result of `deploys remote exec --json` (first `{"state":"accepted"}`) |
| `remote.state` | Mac | `{v, at, classes}` every two minutes: "Mac last seen" |

`deploys remote exec` exits 0 whenever it printed a result; the state in the JSON says the rest. Items older than a day are removed.

### On the iPhone

Settings → Mac remote: "Pair with the Mac" writes `pair.<device>` and shows the fingerprint; the Mac shows the same one. "Test the
connection" sends `status`. The signing key is made in the Secure Enclave (a software key in the simulator, which has none) and never leaves
the device; Face ID is asked in the app before a command of the class session, ops or live is signed. Every command shows as sent, accepted,
done, failed or rejected (with the reason); an answer is masked again on the phone, searchable, copyable and shareable. "Mac last seen" comes
from `remote.state`. Sessions: load the list, swipe a row to message or stop it.

## Classes

Each is switched on or off on the Mac (`deploys remote classes set <class> on|off`, and in the Mac app's settings).

| Class | Default | What |
| --- | --- | --- |
| `read` | on | `status`, `list`, `changed`, `prs`, `speed.status`, `freeze.status`, `phone-feed`, `jobs`; troubleshooting: `doctor`, `perf.status`, `failing`, `sim.status`, `local-sessions`, `remote.journal`, `why`, `explain`, `error-kind`, `logs` (50, 100 or 200 lines), and `diagnose`, the bundle of the harmless reads in one masked answer (24000 characters) |
| `session` | on | `session.list`, `session.show`, `session.send` (text over stdin), `session.stop`, `session.archive <id>` (the app archives it later). The phone asks for Face ID from here on. |
| `start` | **off** | `session.new <repo> <place> <model> <text>`: one dictated order becomes a new Claude session, on this Mac (only while the load guard is green and fewer than `localMax` run) or in the cloud (a routine with room). It is `deploys dispatch start <repo> --place local\|cloud --model haiku\|sonnet\|opus --stdin --yes`, the text goes over stdin; the session opens a branch and a pull request and never merges or deploys. The repo is a folder name of `deploys repos`. Face ID on the phone. |
| `ops` | on | `prs.run`, `speed.on`, `speed.off`, `sim.test`, `feed.refresh` (write the phone feed now), `control.abort` (end a session's hung test), `autofix.dismiss`, `jobs.set` (only prs, prs-cloud, autofix, autofix-persist, guard, loadguard, tasks, nightly, morning, evening) |
| `dev` | **off** | `git.pull`, `git.switch <branch>`, `git.stash` (each with a pin: the commit `git.status` showed; the Mac refuses when HEAD moved), `docker.start`, `docker.stop` (OrbStack), `dev.start <repo> <port>` (runs the repo's `npm run dev` with `PORT` and `HOST=0.0.0.0`, answers the LAN and Tailscale addresses), `dev.stop`. Face ID. |
| `build` | **off** | `build.testflight` (`ios/build.sh --archive` then `--upload`) and `build.install-mac` (`./build.sh --install`), started in the background from the Deploy Center checkout, log in the remote folder; only with a pin (the checkout's commit). Face ID. |
| `live` | **off** | `deploy <project> <sha>`, `rollback <project> <id>` |
| `shell` | **off** | `shell.run <command>`: any command, as you, in the home folder, 60 seconds at most, no input, output cut at 8000 characters while it is read (so `yes` fills nothing) and masked; at the time limit the whole process group ends, children included; every command is in the journal with its text. Switched on on the Mac only on purpose (`deploys remote classes set shell on --yes`, a warning in the app). The phone asks for Face ID for each one. A command that names autoship or `speed set deploy` is refused, after the line is resolved the way the shell reads it (`auto''ship`, `"auto"ship`, `auto\ship` and `AUTOSHIP` are all autoship). So is a line that builds words while it runs (`eval`, `source`, `xargs`, a decoder such as `base64 -d`, a shell reading a pipe or `-c`, escapes such as `$'\x61'`, brace lists, `${…}` operations, an expansion glued to letters), and a `deploys` command with `$`, a backtick or a wildcard in it. Still a best-effort rule, not a wall: a free command has your rights, and two commands in a row (a script written first, run next) get past any check of one line. |

A `live` command carries `pin: {project, sha}` (for a rollback the sha is the deploy id) that must equal its arguments. The Mac asks
again, never trusting the phone: is the deploy window open (`deploys freeze status`), and do the waiting lines look like a
secret (`deploys secrets`). A difference means the command is rejected.

Never over the channel, whatever is sent: `speed set deploy on`, `autoship on`, `readonly off`, a free `deploys` command. They
are not verbs. `deploys remote verbs` lists every verb with its class and arguments.

## What runs

A fixed argv for `deploys`, no shell (`status` is `deploys status --json --no-github`). The text of a message goes over stdin.
Every command leaves a line in `<config>/remote/journal.jsonl` (time, id, device, verb, state, reason; no text). Observer
mode (`deploys readonly on`) still applies: the child command refuses.

`deploys remote exec --json` answers `{id, state, reason, exit, argv, output}` with `state` one of `done`, `failed`,
`rejected`, `dry-run` (`--dry-run` checks and runs nothing, and does not use the `seq` up). The output is masked and cut at 4000 characters.

The phone shows each command as sent, accepted, done or rejected (with the reason), and when the Mac was last seen.

## What is not tested here

The hand-over through iCloud between a real Mac and a real iPhone cannot be tested without both. The tests cover the Mac
side with fake keys and a stand-in for `deploys`.

## Status and hand-over (for the next session)

Done and merged or open as pull requests: packages 1 to 6 (CLI, shared Swift format with test vectors, Mac app mailbox with pairing and class
switches, iPhone key, pairing, outbox, sessions, troubleshooting verbs with the diagnostic bundle, ops, the live form with pin, the searchable
list of all commands), package 8 (class `shell`, terminal) and package 7 (the Mac screen).

Open:

- **Package 7, the Mac screen on the iPhone**: built (`shared/ScreenLink.swift`, `app/RemoteScreen.swift`, `ios/App/RemoteScreenView.swift`, the
  classes `screen` and `control`), see "How the screen works" below. Never run for real: it needs Screen Recording (and for control
  Accessibility) granted to Deploy Center, a real phone on the same network or Tailscale, and the installed Mac app. Frames are JPEG at
  5 per second, at most 1280 wide; H.264 is a possible later step.
- Never looked at in a simulator or on a device: the iPhone screens (Settings → Mac remote). Run `deploys sim ensure`, the clone
  `xcrun simctl clone "Deploy Center iPhone" "Deploy Center iPhone R"` and `ios/build.sh --run`.
- Never tried over a real iCloud Keychain between a Mac and an iPhone: the first real pairing may show problems in the item sizes,
  the delay or the access group; the journal (`deploys remote journal`) and the phone's outbox show what arrived.
- Restarting the Deploy Center app from the phone has no CLI verb yet (the Mac app would have to do it itself).
- The phone's Face ID is a policy of the phone: the Mac cannot check it. The signing key has no biometry binding.

Rules that stay: no verb for `speed set deploy on`, `autoship on`; `live` and `shell` off by default; the public key never leaves the Mac;
no secret in a command or an answer. Each new verb goes into `rm_verb_info`, `rm_argv`, `RemoteVerb.all`, the words in
`ios/App/RemoteCommandsView.swift` and the verbs fixture together, with a test.

### Wanted by the user: an area "Troubleshooting" on the phone (packages 4–6)

Fixed, harmless verbs, no free shell command. Output cut and masked (`err_mask`), searchable, copyable and shareable on the phone (masked).

- Class `read`: `deploys doctor`, `perf status`, `failing`, `why <project>`, `why-not-live <project>`, `explain` / `error-kind`,
  `logs <project>` (last N lines, N fixed to a few sizes), `status`, `sim status`, `local-sessions`, `control list`, the last lines of a
  session log, and the state of the Mac app and of this channel itself (last poll, last error, the journal of the last commands).
- Class `ops`: restart the Deploy Center app, end a hung test (`control abort`), `sim test`, write the phone feed now.
- One emergency button, "diagnostic bundle": one verb that collects the read items above into one masked answer.

Each new verb goes into `rm_verb_info`, `rm_argv`, `RemoteVerb.all` and the verbs fixture together, with a test.

### How the screen works (package 7)

1. Class `screen` (and `control`) are off on the Mac by default. `screen.open` (signed, Face ID on the phone) runs `deploys remote screen grant`,
   which only writes a request that holds 60 seconds (`remote/screen.json`: device, control yes or no). Nothing listens from the CLI.
2. The Mac app sees the accepted command, checks the request, and opens an `NWListener` with TLS 1.3 only and a certificate made for this
   session (one day, key never kept). It writes `screen.info` to the channel: addresses of its own network, port, the certificate's
   fingerprint, a one-time token, 60 seconds. Addresses outside the own network or Tailscale (100.64.0.0/10) are never offered; a peer outside is
   dropped on connect.
3. The phone connects and trusts exactly that fingerprint (no CA). The Mac sends 16 random bytes; the phone signs
   `token + challenge + fingerprint` with its Secure Enclave key; the Mac checks it against the stored public key. The token works once.
   Until a connection has signed in it holds no place: each gets its own challenge and 15 seconds (at most 4 wait at a time), may send
   one sign-in message and nothing else, and a wrong message, a bad answer or silence closes that connection only, never the session.
   Someone else on the same network can neither end the session nor take the phone's place. If no phone signs in within 75 seconds,
   the session ends.
4. Then JPEG frames. A tap, drag, scroll or typed text comes back only when `control` is on and Accessibility is granted; positions are
   fractions of the screen, text is cut at 200 characters.
5. The menu bar shows "iPhone is watching" with Disconnect now. A session ends after 30 minutes, when the phone goes or is removed, or on
   `deploys remote screen revoke`. Every start and end is a journal line (`screen: ...`).

### Later packages wanted by the user (after 6, one pull request each)

7. **Mac screen on the iPhone.** The Mac app streams the screen (ScreenCaptureKit, H.264 or MJPEG, adaptive) through a small listener
   (Network.framework). Security model: TLS 1.3 only, with a certificate the Mac makes itself; its fingerprint reaches the paired phone
   through this channel (pinned, no CA, no plain text). Access only for the paired device: a one-time session token, valid 60 s, bound to
   the phone's Secure Enclave key (challenge and response), plus Face ID before every open. The listener binds only to LAN or Tailscale
   interfaces (100.64.0.0/10), never a public address, and only while a session is requested. Away from home: Tailscale (WireGuard),
   explained in the app; no port forwarding, no relay of ours. Address, port and token come through the channel, not the network.
   On the Mac: the switch "Share screen" is off by default, a menu bar notice "iPhone is watching" with Disconnect now, a time limit
   (for example 30 minutes), a journal line per session. Control (tap = click, drag, keyboard, scroll through CGEvent) has its own switch.
   The person grants Screen Recording and Accessibility on the Mac. iOS may need `NSLocalNetworkUsageDescription` and an exception for
   private addresses in `ios/Tests/check-hosts.py`, with its reason.
8. **Class `shell`** (free commands): off by default, switched on deliberately on the Mac, Face ID for every command, run as the user with
   a time limit, output through LogMask, every command in the journal; a simple terminal with history on the phone. This is the one class
   without a fixed argv: it needs its own review before it is built.

Whatever is added: `speed set deploy on` and `autoship on` are never remote-controllable (a standing rule of the user).

## Further functions (packages 10 to 20)

Built: `session.counts`, `session.waiting`, `session.today` (what works, waits or hangs; what finished today), `git.*`, `docker.*`, `dev.*`, `pr.show` (checks and the first 150 diff lines, read) and `pr.merge` (class `ops`, squash), `build.*`, `session.archive`. Docker logs are `docker.logs` (the server log of a container).

Not built, with the reason:

- **A notice on the phone when a session has a question** (10): needs a push from the Mac to the phone; the channel only answers commands. The phone shows `session.waiting` when opened.
- **Answering a session's question** (11): a text question is answered with `session.send`; a permission question is never answered by Deploy Center (see `deploys control`).
- **Model and effort of a session** (13): only the Claude app can change them; Deploy Center has no way in.
- **Tokens and cost of the day** (14): the Mac keeps no token count for sessions; `prs-usage` covers only the conflict fixes of `deploys prs`.
- **A simulator screenshot** (15): `sim.test` runs the checks and the pictures stay in the cache folder of the Mac; an answer holds 4000 characters of text, no image.
- **The live build log and the console** (17): `logs <project>` shows the end of a build log (masked); a continuous tail needs a streaming answer, which the channel does not have.

Untested on a real Mac: the dev server start (frameworks that ignore `PORT`), `pr.show`, TestFlight and Mac install; the shapes and the pin are tested.
