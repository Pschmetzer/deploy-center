// integrations/discord-command: only signed and listed requests are answered, only reading commands run. No Discord.
import { generateKeyPairSync, sign } from "node:crypto";
import { chmodSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { register, reply, server } from "../discord-command/discord.mjs";

const check = (name, good, got) => console.log(good ? `ok   discord: ${name}` : `FAIL discord: ${name}: ${got}`);
const dir = mkdtempSync(join(tmpdir(), "dc-discord-"));
process.env.DEPLOYS = join(dir, "deploys");
writeFileSync(process.env.DEPLOYS, '#!/bin/sh\necho "ran $* @everyone"\n');
chmodSync(process.env.DEPLOYS, 0o755);

const { publicKey, privateKey } = generateKeyPairSync("ed25519");
const hex = publicKey.export({ format: "der", type: "spki" }).subarray(-32).toString("hex");
let posted;
const done = new Promise((resolve) => {
  posted = resolve;
});
const app = server(hex, "111, 222", async (url, options) => posted({ url, options }));
await new Promise((resolve) => app.listen(0, "127.0.0.1", resolve));
const call = async (body, { time = Math.floor(Date.now() / 1000), key = privateKey, raw } = {}) => {
  const text = raw ?? JSON.stringify(body);
  const answer = await fetch(`http://127.0.0.1:${app.address().port}/`, {
    method: "POST",
    body: text,
    headers: { "x-signature-timestamp": String(time), "x-signature-ed25519": sign(null, Buffer.from(`${time}${text}`), key).toString("hex") },
  });
  return { status: answer.status, json: await answer.json() };
};
const command = (name, user = "111") => ({ type: 2, application_id: "123456", token: "tok.en-1", data: { name }, member: { user: { id: user } } });

try {
  let got = await call({ type: 1 });
  check("a ping is answered", got.status === 200 && got.json.type === 1, JSON.stringify(got));
  got = await call({ type: 1 }, { key: generateKeyPairSync("ed25519").privateKey });
  check("a foreign signature is refused", got.status === 401, got.status);
  got = await call({ type: 1 }, { time: Math.floor(Date.now() / 1000) - 600 });
  check("an old request is refused", got.status === 401, got.status);
  got = await call(null, { raw: "{nope" });
  check("a body that is no JSON gets a 400", got.status === 400, got.status);
  got = await call({ type: 3 });
  check("another kind of interaction gets a 400", got.status === 400, got.status);
  got = await call(command("waiting", "999"));
  check("someone not listed gets no data", got.json.type === 4 && !got.json.data.content.includes("ran"), JSON.stringify(got));
  got = await call(command("deploy"));
  check("another command runs nothing", got.json.type === 4 && got.json.data.flags === 64, JSON.stringify(got));
  got = await call(command("waiting"));
  check("/waiting is deferred and private", got.json.type === 5 && got.json.data.flags === 64, JSON.stringify(got));
  const { url, options } = await done;
  const sent = JSON.parse(options.body);
  check("the answer goes to Discord", url === "https://discord.com/api/v10/webhooks/123456/tok.en-1/messages/@original" && options.method === "PATCH", url);
  check("it ran only `changed` and pings nobody", sent.content.includes("ran changed") && sent.allowed_mentions.parse.length === 0, options.body);
  writeFileSync(process.env.DEPLOYS, '#!/bin/sh\nif [ "$1" = list ]; then echo \'[{"platform":"vercel","name":"shop"}]\'; exit 0; fi\necho "ran $*"\n');
  const why = [];
  const third = server(hex, "111", async (url, options) => why.push(JSON.parse(options.body).content));
  await new Promise((resolve) => third.listen(0, "127.0.0.1", resolve));
  for (const project of ["shop", "other", "--yes"]) {
    const text = JSON.stringify({ ...command("why"), data: { name: "why", options: [{ name: "project", value: project }] } });
    const time = Math.floor(Date.now() / 1000);
    const before = why.length;
    await fetch(`http://127.0.0.1:${third.address().port}/`, {
      method: "POST",
      body: text,
      headers: { "x-signature-timestamp": String(time), "x-signature-ed25519": sign(null, Buffer.from(`${time}${text}`), privateKey).toString("hex") },
    });
    if (project !== "--yes") for (let i = 0; i < 200 && why.length === before; i += 1) await new Promise((resolve) => setTimeout(resolve, 25));
  }
  third.closeAllConnections();
  third.close();
  check("/why runs for a listed project only", why.length === 2 && why[0].includes("ran why shop") && why[1].includes("No project") && !why[1].includes("ran"), JSON.stringify(why));
  writeFileSync(process.env.DEPLOYS, '#!/bin/sh\necho "half"\nexit 1\n');
  const answers = [];
  const second = server(hex, "111", async (url, options) => answers.push(JSON.parse(options.body).content));
  await new Promise((resolve) => second.listen(0, "127.0.0.1", resolve));
  for (const name of ["waiting", "failing"]) {
    const text = JSON.stringify(command(name));
    const time = Math.floor(Date.now() / 1000);
    await fetch(`http://127.0.0.1:${second.address().port}/`, {
      method: "POST",
      body: text,
      headers: { "x-signature-timestamp": String(time), "x-signature-ed25519": sign(null, Buffer.from(`${time}${text}`), privateKey).toString("hex") },
    });
    for (let i = 0; i < 200 && answers.length < (name === "waiting" ? 1 : 2); i += 1) await new Promise((resolve) => setTimeout(resolve, 25));
  }
  second.closeAllConnections();
  second.close();
  check("a partly read answer says it is incomplete", answers[0]?.includes("Incomplete") && answers[0].includes("half"), answers[0]);
  check("`failing` exiting 1 is its normal answer", answers[1]?.includes("half") && !answers[1].includes("Incomplete"), answers[1]);
  check("a long answer stays under Discord's limit", reply("x".repeat(9000)).content.length < 2000, "too long");
  let registered;
  await register("123456", "t0ken", async (to, opts) => {
    registered = { to, opts };
    return { ok: true };
  });
  check("register sends four commands, /why with its project", JSON.parse(registered.opts.body).length === 4 && JSON.parse(registered.opts.body)[3].options[0].required && registered.to.endsWith("/applications/123456/commands"), registered.to);
  const refused = await register("123456", "t0ken", async () => ({ ok: false, status: 401 })).then(() => "", (error) => error.message);
  check("register says what Discord answered", refused.includes("401"), refused);
} finally {
  app.closeAllConnections();
  app.close();
  rmSync(dir, { recursive: true, force: true });
}
