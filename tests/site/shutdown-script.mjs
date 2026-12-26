// What the shut-off script generator writes, run with stand-ins for curl and aws: nothing leaves the machine.
//   node tests/site/shutdown-script.mjs
import { createRequire } from 'node:module';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, writeFileSync, readFileSync, existsSync, rmSync, chmodSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
const HOSTS = createRequire(import.meta.url)('../../site/js/shutdown-script.js');
const dir = mkdtempSync(join(tmpdir(), 'shutdown-')); let fails = 0;
const expect = (name, got, want) => { const ok = JSON.stringify(got) === JSON.stringify(want); if (!ok) fails++; console.log(ok ? `ok   ${name}` : `FAIL ${name}: expected ${JSON.stringify(want)}, got ${JSON.stringify(got)}`); };
// The stand-in: notes every call and what was sent; a GET answers with $FAKE_GET.
writeFileSync(join(dir, 'curl'), `#!/bin/bash
method=GET url="" body=""
while [ $# -gt 0 ]; do case "$1" in -X) method="$2"; shift ;; -d) body="$2"; shift ;; -H) shift ;; http*) url="$1" ;; esac; shift; done
case "$body" in @*) body="$(cat "\${body#@}")" ;; esac
printf '%s %s %s\\n' "$method" "$url" "$body" >> calls
[ "$method" != GET ] || printf '%s' "$FAKE_GET"
`);
chmodSync(join(dir, 'curl'), 0o755);
// Runs one written script in dir; returns the exit code and the calls that change something.
const run = (script, get) => {
  rmSync(join(dir, 'calls'), { force: true });
  const env = { PATH: `${dir}:${process.env.PATH}`, FAKE_GET: JSON.stringify(get ?? {}), VERCEL_TOKEN: 't' };
  const r = spawnSync('bash', ['-c', script], { cwd: dir, env });
  const calls = existsSync(join(dir, 'calls')) ? readFileSync(join(dir, 'calls'), 'utf8').trim().split('\n') : [];
  return [r.status, calls.filter(c => !c.startsWith('GET ')).map(c => c.trim())];
};
try {
  const v = { name: 'shop' }, file = join(dir, 'vercel-shop.before.json'), url = 'https://api.vercel.com/v9/projects/shop/link';
  const linked = { link: { type: 'github', org: 'example-org', repo: 'shop-web' } };
  expect('vercel: no repo field any more', HOSTS.vercel.fields.map(f => f.id), ['name', 'team']);
  expect('vercel undo: without the file nothing is connected', run(HOSTS.vercel.undo(v)), [1, []]);
  expect('vercel off: a project without a repo is left alone', run(HOSTS.vercel.off(v), { link: null }), [0, []]);
  expect('vercel off: a GitLab link stays connected', run(HOSTS.vercel.off(v), { link: { type: 'gitlab' } }), [1, []]);
  expect('vercel off: disconnects', run(HOSTS.vercel.off(v), linked), [0, [`DELETE ${url}`]]);
  expect('vercel off again: the file stays', [run(HOSTS.vercel.off(v), { link: null }), existsSync(file)], [[0, []], true]);
  expect('vercel undo: connects the repo that was read', run(HOSTS.vercel.undo(v)), [0, [`POST ${url} {"type":"github","repo":"example-org/shop-web"}`]]);
  expect('vercel undo: the file is gone', existsSync(file), false);
} finally { rmSync(dir, { recursive: true, force: true }); }
console.log(fails ? `${fails} failed` : 'all passed'); process.exit(fails ? 1 : 0);
