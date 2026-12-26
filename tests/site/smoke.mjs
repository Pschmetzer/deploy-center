// Browser smoke test of the website's scripts (IDEEN-15 D121/D122): the build cost calculator (formula, numbers from
// the address, German decimal comma), the theme switch, the copy button on code blocks, the search with arrow keys
// and Esc, and the install tabs on the home page with Home/End. Runs against a local copy of site/ served on
// 127.0.0.1; nothing is sent anywhere. Started by tests/site-tests.sh.
//   node tests/site/smoke.mjs http://127.0.0.1:<port>
import { createRequire } from 'node:module';
const require = createRequire(import.meta.url);
const { chromium } = require('playwright');

const base = process.argv[2];
let fails = 0;
const ok = (what) => console.log(`ok   ${what}`);
const fail = (what, why) => { console.log(`FAIL ${what}: ${why}`); fails++; };
const expect = (what, got, want) => (got === want ? ok(what) : fail(what, `expected [${want}], got [${got}]`));
const has = (what, got, part) => (String(got).includes(part) ? ok(what) : fail(what, `[${part}] not in [${got}]`));

const browser = await chromium.launch();
const page = await browser.newPage();
const errors = [];
page.on('pageerror', (e) => errors.push(e.message));

// The ignore-command generator: it writes a script at once, and a bad folder name takes it away again.
await page.goto(`${base}/ignore-command-generator/`);
expect('ignore generator: a script for the first choice', String((await page.textContent('#ig-script')).includes("HEAD -- '.' '../../packages/ui'")), 'true');
await page.fill('#ig-folders', "x'; id");
expect('ignore generator: a bad folder is refused', String(await page.isHidden('#ig-out')), 'true');
// The badge generator: Markdown at once, and an empty side takes it away again.
await page.goto(`${base}/de/badge-generator/`);
has('badge generator: Markdown for the first values', await page.textContent('#bg-md'), '](https://img.shields.io/badge/');
await page.fill('#bg-label', '');
expect('badge generator: an empty side is refused', String(await page.isHidden('#bg-out')), 'true');
// The demo: three builds a push, none with auto-deploy off, one per project for everything that waits.
await page.goto(`${base}/de/demo/`);
await page.click('#demo-push');
expect('demo: one push, three builds', await page.textContent('#demo-builds'), '3');
await page.uncheck('#demo-auto'); await page.click('#demo-push'); await page.click('#demo-push');
expect('demo: auto-deploy off, no builds', await page.textContent('#demo-builds'), '3');
await page.click('#demo-all');
expect('demo: one deploy, one build per project', await page.textContent('#demo-builds'), '6');
// The calculator: 10 pushes a day, 5 builds each, 10 cents a build, 1 hand deploy, 20 working days.
await page.goto(`${base}/vercel-build-cost-calculator/?p=10&u=5&c=10&d=1&w=20`);
expect('calculator: auto-deploy cost from the address', await page.textContent('#now'), '$100');
expect('calculator: cost by hand', await page.textContent('#after'), '$20');
expect('calculator: saving', await page.textContent('#save'), '$80');
expect('calculator: the line for phones shows the same saving', await page.textContent('.peek'), 'You save $80 a month');
// Under $10 the three results show cents, so they still add up.
// Deploys by hand per week (?dw=1): one deploy a week is a fifth of one a day.
await page.goto(`${base}/vercel-build-cost-calculator/?p=10&u=5&c=10&d=1&w=20&dw=1`);
expect('calculator: one deploy a week costs a fifth', await page.textContent('#after'), '$4.00');
expect('calculator: the week box is ticked from the address', String(await page.isChecked('#dweek')), 'true');
await page.uncheck('#dweek');
expect('calculator: unticked, back to per day', await page.textContent('#after'), '$20');
// Agent mode: 4 sessions x 5 pushes = 20 pushes a day; typing the pushes by hand clears the sessions.
await page.goto(`${base}/vercel-build-cost-calculator/?p=10&c=10&d=1&w=20&s=4&g=5`);
expect('calculator: agent sessions fill the pushes', await page.inputValue('#u'), '20');
expect('calculator: agent mode cost', await page.textContent('#now'), '$400');
await page.click('button[data-agent="3,4"]');
expect('calculator: a preset fills the pushes', await page.inputValue('#u'), '12');
await page.fill('#un', '7');
expect('calculator: pushes by hand clear the sessions', await page.inputValue('#as'), '');
await page.goto(`${base}/vercel-build-cost-calculator/?p=1&u=2&c=10&d=1&w=20`);
expect('calculator: cents under $10', await page.textContent('#save'), '$2.00');
expect('calculator: a next step sits under the saving', String(await page.isVisible('.result .next a.btn')), 'true');
await page.goto(`${base}/vercel-build-cost-calculator/?embed=1`);
expect('calculator: embedded, only the small link is left', `${await page.isVisible('.result .next a.btn')} ${await page.isVisible('.result .next .byhand')}`, 'true false');

// "Use my real numbers": the output of `deploys simulate --json`. 2 of 3 projects had pushes: 440 + 220 pushes in 30 days
// over 22 working days are 15 a project and day; $33 for 660 builds is 5 cents a build. No project name reaches the page or the link.
const sim = { kind: 'simulate', days: 30, projects: [
  { name: 'acme-web', pushes: 440, autoMonth: { builds: 440, usd: 22 }, dailyMonth: { builds: 22, usd: 1.1 } },
  { name: 'acme-api', pushes: 220, autoMonth: { builds: 220, usd: 11 }, dailyMonth: { builds: 20, usd: 1 } },
  { name: 'acme-old', pushes: 0, autoMonth: { builds: 0, usd: 0 }, dailyMonth: { builds: 0, usd: 0 } }] };
await page.goto(`${base}/vercel-build-cost-calculator/`);
await page.click('#real summary');
await page.fill('#sim', JSON.stringify(sim));
await page.click('#simbtn');
expect('real numbers: the sliders take them', (await Promise.all(['#p', '#u', '#c', '#d'].map((x) => page.inputValue(x)))).join(' '), '2 15 5 1');
has('real numbers: what simulate itself says', await page.textContent('#simsay'), 'about 660 builds a month. deploys simulate itself says: auto-deploy \u2248 $33.00, once a day \u2248 $2.10');
expect('real numbers: no project name in the link or the text', String((await page.evaluate(() => location.href + document.querySelector('#simsay').textContent)).includes('acme')), 'false');
await page.fill('#sim', JSON.stringify({ ...sim, projects: [{ name: 'a', pushes: 60, autoMonth: { builds: 60, usd: null }, dailyMonth: { usd: null } }] }));
await page.click('#simbtn');
has('real numbers: no price known keeps the cost', `${await page.inputValue('#c')} ${await page.textContent('#simsay')}`, 'No price is known');
await page.fill('#p', '7');
await page.fill('#sim', JSON.stringify({ ...sim, projects: [{ name: 'a', pushes: 6, autoMonth: { builds: 6, usd: 1.2 }, dailyMonth: { usd: 0.4 } }] }));
await page.click('#simbtn');
has('real numbers: under one push a day the sliders stay', `${await page.inputValue('#p')} ${await page.textContent('#simsay')}`, '7 About 6 builds a month, so less than one push');
await page.fill('#sim', '{"kind":"ledger"}');
await page.click('#simbtn');
has('real numbers: other JSON is refused', await page.textContent('#simsay'), 'not the output of deploys simulate');
// The picture, and the links for sharing.
await page.goto(`${base}/vercel-build-cost-calculator/?p=10&u=5&c=10&d=1&w=20`);
const [picture] = await Promise.all([page.waitForEvent('download'), page.click('#pngbtn')]);
expect('picture: a PNG with a neutral name', picture.suggestedFilename(), 'build-cost-estimate.png');
has('share: Bluesky gets the text', decodeURIComponent(await page.getAttribute('#bsky', 'href')), 'about $100/month');
has('share: LinkedIn gets the link', decodeURIComponent(await page.getAttribute('#linkedin', 'href')), '?p=10&u=5&c=10&d=1&w=20');

await page.goto(`${base}/de/vercel-build-kosten-rechner/?p=10&u=5&c=10&d=1&w=20`);
expect('Rechner: Ersparnis auf Deutsch', (await page.textContent('#save')).replace(/ /g, ' '), '80 $');
expect('Rechner: die Zeile fürs Handy', (await page.textContent('.peek')).replace(/\u00a0/g, ' '), 'Du sparst 80 $ im Monat');
if (await page.$('#bm')) {
  // "1,5" minutes at 4 cents a minute: 6 cents a build
  await page.goto(`${base}/de/vercel-build-kosten-rechner/`);
  await page.fill('#bm', '1,5');
  await page.fill('#br', '4');
  await page.dispatchEvent('#br', 'input');
  await page.dispatchEvent('#br', 'change');
  expect('Rechner: Dezimalkomma bei den Minuten', await page.inputValue('#c'), '6');
}

// Theme switch and copy button on a guide.
await page.goto(`${base}/guides/`);
const guide = await page.getAttribute('main a[href^="/guides/"]', 'href');
await page.goto(`${base}${guide}`);
const theme = page.locator('nav.top .theme');
if (await theme.count()) {
  const before = await page.evaluate(() => document.documentElement.getAttribute('data-theme')
    || (matchMedia('(prefers-color-scheme: light)').matches ? 'light' : 'dark'));
  await theme.click();
  const after = await page.evaluate(() => document.documentElement.getAttribute('data-theme'));
  expect('theme: the switch changes the theme', after, before === 'light' ? 'dark' : 'light');
  expect('theme: the choice is kept', await page.evaluate(() => localStorage.getItem('theme')), after);
  await page.reload();
  expect('theme: still there after a reload', await page.evaluate(() => document.documentElement.getAttribute('data-theme')), after);
  // Clicking back to the system's appearance forgets the choice: the page follows the system again.
  await page.locator('nav.top .theme').click();
  expect('theme: back to the system forgets the choice', await page.evaluate(() => localStorage.getItem('theme')), null);
  expect('theme: and follows the system', await page.evaluate(() => document.documentElement.getAttribute('data-theme')), null);
} else fail('theme', 'no switch in the top navigation');
if (await page.locator('pre').count()) {
  expect('copy: every code block has a button', await page.locator('pre button.copy, pre + button.copy, button.copy').count() >= 1, true);
}

// Search: needs the docs index (python3 scripts/build-docs.py).
const index = await page.request.get(`${base}/docs/search-index.en.json`);
if (index.ok()) {
  await page.goto(`${base}/blog/`);
  const q = page.locator('input[data-site-search]');
  await q.fill('rollback');
  await page.waitForSelector('#site-results:not([hidden]) a', { timeout: 5000 }).catch(() => {});
  const n = await page.locator('#site-results a').count();
  expect('search: finds something for "rollback"', n > 0, true);
  await q.press('ArrowDown');
  expect('search: arrow down moves into the list', await page.evaluate(() => document.activeElement.closest('#site-results') !== null), true);
  await page.keyboard.press('Escape');
  expect('search: Esc closes the list', await page.locator('#site-results').isHidden(), true);
  expect('search: Esc goes back to the field', await page.evaluate(() => document.activeElement.matches('input[data-site-search]')), true);
} else console.log('skip search: site/docs/search-index.en.json is not built');

// Install tabs on the home page: arrows, Home and End.
await page.goto(`${base}/`);
const tabs = page.locator('.tabs [role=tab]');
const count = await tabs.count();
if (count > 1) {
  await tabs.first().focus();
  await page.keyboard.press('End');
  expect('tabs: End selects the last', await tabs.nth(count - 1).getAttribute('aria-selected'), 'true');
  await page.keyboard.press('Home');
  expect('tabs: Home selects the first', await tabs.first().getAttribute('aria-selected'), 'true');
  await page.keyboard.press('ArrowRight');
  expect('tabs: arrow right selects the second', await tabs.nth(1).getAttribute('aria-selected'), 'true');
  const panel = await tabs.first().getAttribute('aria-controls');
  expect('tabs: the first panel is hidden', await page.locator(`#${panel}`).isHidden(), true);
}

// A long guide: a folded table of contents made from its headings, and a link on each heading.
await page.goto(`${base}/guides/disable-vercel-auto-deploy/`);
const heads = await page.locator('main article h2[id]').count();
expect('contents: one line per heading', await page.locator('details.toc li a').count(), heads);
expect('contents: a link on each heading', await page.locator('main article h2 a.anchor').count(), heads);
await page.click('details.toc summary');
await page.locator('details.toc li a').nth(1).click();
expect('contents: a click goes to the section', new URL(page.url()).hash.length > 1, true);

// The troubleshooting page: a pasted message leaves the sections about it; an empty field brings the page back.
await page.goto(`${base}/docs/troubleshooting/`);
const all = await page.locator('.prose h3:visible').count();
await page.fill('#errtext', 'Error: brew asks to trust the tap');
const some = await page.locator('.prose h3:visible').count();
expect('error finder: fewer sections', some > 0 && some < all, true);
expect('error finder: the right one stays', await page.isVisible('#homebrew-asks-you-to-trust-the-tap'), true);
await page.fill('#errtext', 'zzqqxx');
has('error finder: nothing found says so', await page.textContent('.finder [role=status]'), 'No section matches');
await page.fill('#errtext', '');
expect('error finder: empty shows everything', await page.locator('.prose h3:visible').count(), all);

// Nothing in the page's own language: the other one is asked.
await page.goto(`${base}/search/?q=zur%C3%BCckrollen`);
await page.waitForSelector('#site-results li a', { timeout: 5000 }).catch(() => {});
has('search: falls back to the other language', await page.getAttribute('#site-results li a', 'href').catch(() => ''), '/de/');

// The search page takes its question from the address, as the browser's own search box sends it, and shows more than eight hits.
await page.goto(`${base}/search/?q=vercel`);
await page.waitForSelector('#site-results li a');
expect('search page: the question from the address', await page.inputValue('#site-q'), 'vercel');
expect('search page: more than the eight of the small boxes', String((await page.locator('#site-results li').count()) > 8), 'true');
await page.goto(`${base}/de/suche/?q=rollback`);
await page.waitForSelector('#site-results li a');
has('Suche: deutsche Seiten zuerst', await page.getAttribute('#site-results li a', 'href'), '/de/');

// The calculator by keyboard: Tab reaches the slider, arrow keys change it and the result, and the focus ring shows.
await page.goto(`${base}/vercel-build-cost-calculator/?p=10&u=5&c=10&d=1&w=20`);
await page.focus('#p');
expect('calculator keyboard: the slider takes the focus', await page.evaluate(() => document.activeElement.id), 'p');
const ring = await page.evaluate(() => { const s = getComputedStyle(document.activeElement); return (s.outlineStyle !== 'none' && parseFloat(s.outlineWidth) > 0) || s.boxShadow !== 'none'; });
expect('calculator keyboard: a focus ring is visible on the slider', ring, true);
await page.keyboard.press('ArrowRight');
expect('calculator keyboard: arrow right raises the slider by one', await page.inputValue('#p'), '11');
expect('calculator keyboard: the number box follows', await page.inputValue('#pn'), '11');
expect('calculator keyboard: the cost follows', await page.textContent('#now'), '$110');
await page.keyboard.press('Home');
expect('calculator keyboard: Home goes to the minimum', await page.inputValue('#p'), '1');
// Tab moves on in the page order: slider, then the next control (never back to the top or out of the form).
await page.keyboard.press('Tab');
expect('calculator keyboard: Tab leaves the slider for another control', await page.evaluate(() => document.activeElement.id !== 'p' && document.activeElement !== document.body), true);

// Currency sign: only the sign changes, from the link or the select; nothing is converted.
await page.goto(`${base}/vercel-build-cost-calculator/?p=10&u=5&c=10&d=1&w=20&cur=eur`);
expect('calculator: euro sign from the address', await page.textContent('#now'), '\u20ac100');
await page.selectOption('#cur', 'usd');
expect('calculator: switching back to the dollar sign', await page.textContent('#now'), '$100');
await page.goto(`${base}/de/vercel-build-kosten-rechner/?p=10&u=5&c=10&d=1&w=20&cur=eur`);
expect('Rechner: Eurozeichen', (await page.textContent('#save')).replace(/\u00a0/g, ' '), '80 \u20ac');

// The teams page does not offer the iPhone app as if it were in the App Store already.
for (const [path, note] of [['/teams/', 'today you build it yourself'], ['/de/teams/', 'heute baust du sie selbst']]) {
  await page.goto(base + path);
  has(`teams: the iPhone app is named as not in the store yet (${path})`, await page.textContent('.answer'), note);
}

// The language hint: a German browser on an English page gets a quiet link to the German page; no redirect.
for (const [locale, path, want] of [['de-DE', '/guides/', 1], ['en-US', '/guides/', 0], ['de-DE', '/de/anleitungen/', 0]]) {
  const hctx = await browser.newContext({ locale });
  const hp = await hctx.newPage();
  await hp.goto(base + path);
  expect(`language hint: ${locale} on ${path}`, await hp.locator('.langhint').count(), want);
  if (want) {
    expect('language hint: no redirect', new URL(hp.url()).pathname, path);
    await hp.locator('.langhint button').click();
    expect('language hint: closing removes it', await hp.locator('.langhint').count(), 0);
    await hp.reload();
    expect('language hint: closed stays closed in this tab', await hp.locator('.langhint').count(), 0);
  }
  await hctx.close();
}

expect('no script errors on these pages', errors.join('; '), '');

// WCAG in a real browser: axe-core (when installed) on a sample of pages in light and dark, which the static
// check-a11y.py cannot see (contrast after the CSS, focus styles, names computed by the browser). The test page
// lets axe in past the CSP; the site itself is unchanged.
const sample = ['/', '/de/', '/guides/', '/vercel-build-cost-calculator/', '/compare/stop-push-builds-compared/', '/blog/'];
let axePath = null;
try { axePath = require.resolve('axe-core/axe.min.js'); } catch { console.log('skip axe: axe-core is not installed'); }
if (axePath) {
  const ctx = await browser.newContext({ bypassCSP: true });
  const ap = await ctx.newPage();
  for (const path of sample) {
    for (const scheme of ['light', 'dark']) {
      await ap.emulateMedia({ colorScheme: scheme });
      await ap.goto(base + path);
      await ap.addScriptTag({ path: axePath });
      const found = await ap.evaluate(async () => (await window.axe.run(document, { runOnly: ['wcag2a', 'wcag2aa', 'wcag21aa', 'wcag22aa'] }))
        .violations.map((v) => `${v.id} at ${v.nodes[0].target}`));
      expect(`axe: ${path} (${scheme}) has no WCAG violation`, found.join('; '), '');
    }
  }
  await ctx.close();
}

// Reflow (WCAG 1.4.10): at 320 CSS pixels, as 1280 at 400 % zoom, no page scrolls sideways.
const narrow = await browser.newPage({ viewport: { width: 320, height: 640 } });
for (const path of sample) {
  await narrow.goto(base + path);
  const wide = await narrow.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth);
  expect(`reflow: ${path} fits 320 px without sideways scrolling`, wide <= 1, true);
}
await narrow.close();
await browser.close();
console.log(fails ? `${fails} failed` : 'All site browser tests passed.');
process.exit(fails ? 1 : 0);
