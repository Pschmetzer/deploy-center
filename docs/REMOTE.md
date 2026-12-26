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

With several Macs on one iCloud account, the app of a Mac that never paired the phone leaves its commands alone: no answer,
so it cannot stand in the way of the Mac that did. A command names no Mac, so pair a phone with one Mac only: two paired
Macs would both run it.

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
| `read` | on | `status`, `list`, `changed`, `prs`, `speed.status`, `freeze.status`, `phone-feed`, `jobs`, `deploy-at.list` (planned deploys); troubleshooting: `doctor`, `perf.status`, `failing`, `sim.status`, `local-sessions`, `remote.journal`, `why`, `explain`, `error-kind`, `logs` (50, 100 or 200 lines), and `diagnose`, the bundle of the harmless reads in one masked answer (24000 characters) |
| `session` | on | `session.list`, `session.show`, `session.send` (text over stdin), `session.stop`, `talk.open <key>`, `talk.close` (see Talk). The phone asks for Face ID from here on. |
| `ops` | on | `prs.run`, `speed.on`, `speed.off`, `sim.test`, `feed.refresh` (write the phone feed now), `control.abort` (end a session's hung test), `autofix.dismiss`, `deploy-at.cancel` (take back a planned deploy; nothing starts), `todo.tick` (tick off a point of your list), `jobs.set` (only prs, prs-cloud, autofix, autofix-persist, guard, loadguard, tasks, nightly, morning, evening) |
| `live` | **off** | `deploy <project> <sha>`, `rollback <project> <id>` |
| `shell` | **off** | `shell.run <command>`: any command, as you, in the home folder, 60 seconds at most, no input, output cut at 8000 characters while it is read (so `yes` fills nothing) and masked; at the time limit the whole process group ends, children included; every command is in the journal with its text. Switched on on the Mac only on purpose (`deploys remote classes set shell on --yes`, a warning in the app). The phone asks for Face ID for each one. A command that names autoship or `speed set deploy` is refused, after the line is resolved the way the shell reads it (`auto''ship`, `"auto"ship`, `auto\ship` and `AUTOSHIP` are all autoship). So is a line that builds words while it runs (`eval`, `source`, `xargs`, a decoder such as `base64 -d`, a shell reading a pipe or `-c`, escapes such as `$'\x61'`, brace lists, `${…}` operations, an expansion glued to letters), and a `deploys` command with `$`, a backtick or a wildcard in it. Still a best-effort rule, not a wall: a free command has your rights, and two commands in a row (a script written first, run next) get past any check of one line. |
| `mac` | **off** | `app.list`, `app.open|front|quit <app>`, `volume.set <0-100>`, `brightness.set <0-100>` (needs `brew install brightness`), `dnd.set on|off` (runs the Shortcuts "Deploy Center DND on" / "Deploy Center DND off" that you create), `awake.set on|off` (caffeinate, 8 hours at most), `awake.status`. Each becomes `deploys mac …`, one fixed command; the app name is one argument (letters, digits, space, `. _ + & -`). |
| `power` | **off** | `mac.lock` (display off; locks at once when macOS asks for the password immediately), `mac.sleep`, `mac.restart`, `mac.shutdown`. The phone asks "Do this on the Mac now?" and then Face ID. Restart and shutdown may be held back by an app that asks to save. |
| `mac` (more) | **off** | `clip.get`, `clip.set <text>` (2000 characters), `sys.stats` (CPU, memory, swap, disk, battery, top processes), `proc.kill <pid>` (only your own processes, from id 100), `shortcut.list`, `shortcut.run <shortcut>` (only Shortcuts you put on the list: `deploys mac shortcuts add <name>`). |
| `files` | **off** | `file.find <name>`, `file.get <label/path>`, `file.put <label/path> <base64>` in the folders you share (`deploys mac folders add <label> <folder>`; none at first). No `..`, no link out of the folder, a file is never overwritten. The channel carries text: a file up to 12 KB comes to the phone, up to 6 KB goes to the Mac. Bigger files: ⏭, they need a second transport. `video.export <cut>`: exports one of the Mac's recent video cuts; see below. |
| `screen` (more) | **off** | `screenshot`: one small JPEG (up to 16 KB) of the screen; needs Screen Recording for Deploy Center. |
| `panic` | **on** | `panic`: lock the display, ask every Claude session to stop, switch every class off but `read` and `panic`. The phone asks first, then Face ID. Switch the classes on again on the Mac. |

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

## Talk

Settings → Mac remote → **Talk** on the phone: put it in your pocket, headphones on. The play button records, the chat of Deploy
Center on the Mac answers, and the phone reads the answer and every notification of the Mac out. The Mac has to be awake with
Deploy Center open.

The paired key cannot sign while the phone is locked. So `talk.open` (signed with it, after Face ID, class `session`) tells the
Mac the public half of a second key that is made for this session and stays in the phone's memory. What was said travels as
`say.<uuid>`: `{"c","s"}` like a command, with `c` = `{"at","lang","n","session","text"}`, signed with that key. The Mac takes it
only for the open session, with `n` above the last one and at most 5 minutes old, and deletes it. Answers and updates are the
last 20 lines of one item, `talk.feed`. A session ends after 6 hours, when the Mac app quits, when the phone is unpaired and when the
class `session` is switched off. By voice from the phone nothing goes live: that needs the signed `deploy` command with its pin.

The microphone stays open during a session, because iOS lets no app start recording in the background; what is heard is
used only after a press. iOS turns it into text on the device where it can do the
language there, otherwise Apple does; no recording is kept. With "Keep my music playing" the play button belongs to the music: speak with the shortcut "Talk to Claude".

## Videos from the Mac

Settings → Mac remote → **Videos** on the phone lists the last video cuts of the Mac (up to twelve, by folder name) with an
**Export** button. It needs the class `files`; while that is off, the Mac tells the phone no names. The command carries an id,
never a path, and only a recent cut can be exported. The Mac writes the cut as last saved, in the quality chosen there, and
lays the finished video into iCloud Drive, folder `Deploy Center`, with the date in its name; nothing is overwritten. **Open
Files** on the phone leads there. The video goes to your own iCloud and counts against its storage; delete it there when you
are done. Deploy Center has to be open on the Mac and iCloud Drive switched on. macOS may ask once on the Mac whether Deploy
Center may use iCloud Drive; until you allow it, the export fails.

## Siri, waking the Mac, widgets, watch

- **Siri and Shortcuts** (`ios/App/RemoteIntents.swift`): "How is the Mac in Deploy Center" (`perf.status`, a read), "Stop all sessions in Deploy Center" (`session.stopall`, class session, Face ID) and "Lock the Mac with Deploy Center" (`mac.lock`, class power, Face ID). Each waits up to 24 seconds for the Mac and says what it answered; a class that is off on the Mac says so. Nothing deploys.
- **Wake-on-LAN**: the Mac app puts the card's address and the network's broadcast address (`deploys mac wolinfo`) into `remote.state`; the phone's "Wake the Mac" button sends the magic packet (UDP, ports 9 and 7) to that broadcast address. It works on the same network when the Mac's "Wake for network access" is on. Over Tailscale alone a sleeping Mac cannot be woken: a sleeping Mac has no Tailscale. The phone says "Sent" or shows the system's error. iOS allows a broadcast only to apps with Apple's multicast permission (`com.apple.developer.networking.multicast`, asked for from Apple); the project does not carry it, so on a real iPhone the button is expected to report an error until it does. Not run for real (it needs a sleeping Mac).
- **Widgets and Live Activity**: the build widgets and the Live Activity of a running build exist already (`DeployCenterWidgets`, `Common/DeployActivity.swift`). ⏭ A Live Activity for a running Claude *session*: a Live Activity updates only from the app in the foreground or by push, and this channel has no push server (nothing outside iCloud, by design). The sessions list and the answers stay in the Remote screen.
- **Apple Watch**: ⏭ A watch companion is a second app target with its own signing and provisioning; it cannot be built and checked here without a watch. The Not-Stop works from the phone (the `panic` command and the Siri phrase, which the Watch's Siri also speaks to the phone's shortcuts).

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
4. Then JPEG frames. On the phone two fingers zoom and move the picture and one finger taps and drags. A tap, drag, scroll, typed text or one of the keys Return, Delete, Esc and Tab comes back only when `control` is on and Accessibility is granted; positions are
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
