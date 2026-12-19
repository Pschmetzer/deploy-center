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

## Classes

Each is switched on or off on the Mac (`deploys remote classes set <class> on|off`, and in the Mac app's settings).

| Class | Default | What |
| --- | --- | --- |
| `read` | on | `status`, `list`, `changed`, `prs`, `speed.status`, `freeze.status`, `phone-feed`, `jobs` |
| `session` | on | `session.list`, `session.show`, `session.send` (text over stdin), `session.stop`. The phone asks for Face ID from here on. |
| `ops` | on | `prs.run`, `speed.on`, `speed.off`, `sim.test`, `autofix.dismiss`, `jobs.set` (only prs, prs-cloud, autofix, autofix-persist, guard, loadguard, tasks, nightly, morning, evening) |
| `live` | **off** | `deploy <project> <sha>`, `rollback <project> <id>` |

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
