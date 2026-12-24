// The pictures link previews show (Slack, X, LinkedIn), one per part of the website and language:
// site/img/og-<part>.png and og-<part>-de.png, 1200 x 630. scripts/build-docs.py puts them into each page's og:image.
// Needs node and Playwright with Chromium; run it by hand after a change to the texts below.
//   node scripts/og-images.mjs            writes the pictures
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
const require = createRequire(import.meta.url);
const { chromium } = require('playwright');

const img = join(dirname(fileURLToPath(import.meta.url)), '..', 'site', 'img');
const icon = 'data:image/png;base64,' + readFileSync(join(img, 'icon-192.png')).toString('base64');
// The same texts are the pictures' alt text: OG_PARTS in scripts/build-docs.py.
const PARTS = {
  guides: ['Guides', 'Stop builds nobody asked for.', 'Vercel, Render, Netlify, Cloudflare and more: step by step, with the way back.',
    'Anleitungen', 'Builds stoppen, die keiner wollte.', 'Vercel, Render, Netlify, Cloudflare und mehr: Schritt für Schritt, mit Rückweg.'],
  compare: ['Comparisons', 'Which way fits your setup?', 'Switches, scripts, schedules and tools side by side, with what each leaves out.',
    'Vergleiche', 'Welcher Weg passt zu dir?', 'Schalter, Skripte, Zeitpläne und Tools nebeneinander, mit dem, was jeweils fehlt.'],
  blog: ['Blog', 'Deploying on purpose.', 'Longer pieces on builds, coding agents, freezes and rollbacks.',
    'Blog', 'Mit Absicht deployen.', 'Längere Texte über Builds, Coding-Agenten, Sperrzeiten und Rollbacks.'],
  docs: ['Docs', 'The app, the CLI and every host.', 'Install, commands, settings, integrations and troubleshooting.',
    'Doku', 'Die App, die CLI und jeder Host.', 'Installation, Befehle, Einstellungen, Integrationen und Fehlerbehebung.'],
  calculator: ['Calculator', 'What does auto-deploy cost you?', 'Projects, pushes and price per build in, dollars a month out.',
    'Rechner', 'Was kostet dich Auto-Deploy?', 'Projekte, Pushes und Preis pro Build rein, Dollar im Monat raus.'],
};
const esc = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;');
const html = (label, head, sub, lang) => `<!doctype html><html lang="${lang}"><meta charset="utf-8"><style>
body{margin:0;width:1200px;height:630px;box-sizing:border-box;padding:64px;color:#fff;background:#12172b;border-left:18px solid #4f7cff;
font-family:-apple-system,BlinkMacSystemFont,Inter,"Segoe UI","Liberation Sans",Arial,sans-serif;display:flex;flex-direction:column}
.b{display:flex;align-items:center;gap:22px;font-size:38px}.b img{width:84px;height:84px}
.l{margin:auto 0 0;font-size:30px;color:#9db4ff;font-weight:600}h1{margin:10px 0 18px;font-size:76px;line-height:1.08;letter-spacing:-.02em;font-weight:700}
p{margin:0 0 auto;font-size:32px;line-height:1.35;color:#b8bfd0;max-width:960px}.f{font-size:26px;color:#8f9bbd}</style>
<div class="b"><img src="${icon}" alt="">Deploy Center</div><div class="l">${esc(label)}</div><h1>${esc(head)}</h1><p>${esc(sub)}</p><div class="f">deploycenter.app</div></html>`;

const browser = await chromium.launch();
const page = await browser.newPage({ viewport: { width: 1200, height: 630 } });
for (const [part, t] of Object.entries(PARTS)) {
  for (const [lang, at] of [['en', 0], ['de', 3]]) {
    await page.setContent(html(t[at], t[at + 1], t[at + 2], lang));
    await page.screenshot({ path: join(img, `og-${part}${lang === 'de' ? '-de' : ''}.png`) });
  }
}
await browser.close();
