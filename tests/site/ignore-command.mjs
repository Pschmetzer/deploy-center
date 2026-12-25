// What the ignore-command generator writes, run in a real git repo: which pushes it skips (exit 0) and which it builds (exit 1).
//   node tests/site/ignore-command.mjs
import { createRequire } from 'node:module';
import { execFileSync, spawnSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
const { build } = createRequire(import.meta.url)('../../site/js/ignore-command.js');
const dir = mkdtempSync(join(tmpdir(), 'ignore-')); let fails = 0;
const expect = (name, got, want) => { const ok = JSON.stringify(got) === JSON.stringify(want); if (!ok) fails++; console.log(ok ? `ok   ${name}` : `FAIL ${name}: expected ${JSON.stringify(want)}, got ${JSON.stringify(got)}`); };
const git = (...a) => execFileSync('git', ['-c', 'user.name=Test', '-c', 'user.email=test@example.invalid', '-C', dir, ...a], { encoding: 'utf8' }).trim();
const commit = (file, message) => { mkdirSync(join(dir, file, '..'), { recursive: true }); writeFileSync(join(dir, file), message); git('add', '-A'); git('commit', '-qm', message); return git('rev-parse', 'HEAD'); };
try {
  git('init', '-q', '-b', 'main');
  const first = commit('apps/web/a.txt', 'start'), docs = commit('docs/b.txt', 'docs only');
  const run = (o, env) => spawnSync('bash', ['-c', build(o).script], { cwd: join(dir, 'apps/web'), env: { PATH: process.env.PATH, ...env } }).status;
  const web = { host: 'vercel', folders: '. ../../packages/ui' };
  expect('folders: only docs changed, skipped', run(web, { VERCEL_GIT_PREVIOUS_SHA: first }), 0);
  expect('folders: first deployment, built', run(web, {}), 1);
  expect('folders: an unknown old commit, built', run(web, { VERCEL_GIT_PREVIOUS_SHA: '1'.repeat(40) }), 1);
  commit('packages/ui/c.txt', 'shared button');
  expect('folders: a shared folder changed, built', run(web, { VERCEL_GIT_PREVIOUS_SHA: docs }), 1);
  expect('netlify: folders changed, built', run({ ...web, host: 'netlify' }, { CACHED_COMMIT_REF: docs, COMMIT_REF: 'x' }), 1);
  expect('netlify: nothing changed, skipped', run({ host: 'netlify', folders: 'docs' }, { CACHED_COMMIT_REF: docs, COMMIT_REF: 'x' }), 0);
  const bots = { host: 'vercel', branches: 'dependabot/* renovate/*' };
  expect('branches: a bot branch, skipped', run(bots, { VERCEL_GIT_COMMIT_REF: 'dependabot/npm/x' }), 0);
  expect('branches: main, built', run(bots, { VERCEL_GIT_COMMIT_REF: 'main' }), 1);
  expect('netlify: a bot branch, skipped', run({ ...bots, host: 'netlify' }, { HEAD: 'renovate/x' }), 0);
  const prod = { host: 'vercel', production: true };
  expect('production only: a preview, skipped', run(prod, { VERCEL_ENV: 'preview' }), 0);
  expect('production only: production, built', run(prod, { VERCEL_ENV: 'production' }), 1);
  const mark = { host: 'vercel', mark: '[skip deploy]' };
  expect('message: with the marker, skipped', run(mark, { VERCEL_GIT_COMMIT_MESSAGE: 'typo [Skip Deploy]' }), 0);
  expect('message: without it, built', run(mark, { VERCEL_GIT_COMMIT_MESSAGE: 'typo skip deploy' }), 1);
  for (const [f, v] of [['folders', "a'; touch x"], ['folders', '-x'], ['branches', 'x) exit 1;;'], ['mark', "'$(id)'"]]) expect(`refused: ${f} ${v}`, build({ host: 'vercel', [f]: v }).bad, [f]);
  expect('no rule: nothing is written', build({ host: 'vercel' }).script, undefined);
} finally { rmSync(dir, { recursive: true, force: true }); }
console.log(fails ? `${fails} failed` : 'all passed'); process.exit(fails ? 1 : 0);
