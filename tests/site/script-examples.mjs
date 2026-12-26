// Copyable script examples must not stop at the [y/N] question: a `deploys deploy` that is chained with && / || or waits
// (--wait) needs --yes, or cron and CI end with "Nothing was changed".
//   node tests/site/script-examples.mjs
import { readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
const root = fileURLToPath(new URL('../..', import.meta.url));
const pages = readdirSync(join(root, 'site'), { recursive: true }).filter(f => f.endsWith('.html') && !/^(de\/)?docs\//.test(f)).map(f => join('site', f));
const blocks = [];
for (const f of pages) for (const m of readFileSync(join(root, f), 'utf8').matchAll(/<code class="language-bash">([\s\S]*?)<\/code>/g)) blocks.push([f, m[1].replaceAll('&amp;', '&')]);
for (const f of ['docs/RECIPES.md', 'docs/RECIPES.de.md']) for (const m of readFileSync(join(root, f), 'utf8').matchAll(/```bash\n([\s\S]*?)```/g)) blocks.push([f, m[1]]);
let seen = 0, fails = 0;
for (const [f, code] of blocks) for (const line of code.split('\n')) {
  const cmd = line.split('#')[0];
  if (!/\bdeploys deploy /.test(cmd) || !/&&|\|\||--wait/.test(cmd) || /--dry-run/.test(cmd)) continue;
  seen++;
  if (!/\bdeploys deploy [^&|]*--yes\b/.test(cmd)) { fails++; console.log(`FAIL ${f}: ${cmd.trim()}`); }
}
if (!seen) { fails++; console.log('FAIL no script example found: the pattern is stale'); }
console.log(fails ? `${fails} failed` : `ok   script examples: all ${seen} deploy lines pass --yes`); process.exit(fails ? 1 : 0);
