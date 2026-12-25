// What the badge generator writes: safe in Markdown, HTML and SVG, whatever is typed.   node tests/site/badge.mjs
import { createRequire } from 'node:module';
const { build } = createRequire(import.meta.url)('../../site/js/badge.js');
let fails = 0;
const expect = (name, got, want) => { const ok = JSON.stringify(got) === JSON.stringify(want); if (!ok) fails++; console.log(ok ? `ok   ${name}` : `FAIL ${name}: expected ${JSON.stringify(want)}, got ${JSON.stringify(got)}`); };
const b = build({ label: 'builds saved', message: '~$42 a month', color: 'green' });
expect('badge: the address', b.url, 'https://img.shields.io/badge/builds%20saved-~%2442%20a%20month-brightgreen');
expect('badge: Markdown', b.markdown, `[![builds saved: ~$42 a month](${b.url})](https://deploycenter.app/)`);
expect('badge: - and _ are kept as signs', build({ label: 'a-b', message: 'c_d', color: 'blue' }).url, 'https://img.shields.io/badge/a--b-c__d-blue');
const x = build({ label: '"><script>', message: '](x) `y`', color: 'grey' });
expect('badge: markup stays text', [/<script/.test(x.html + x.svg), /\]\(x\)/.test(x.markdown.replace(/\\./g, '')), x.url.match(/[()"<> ]/)], [false, false, null]);
expect('badge: empty, too long, a hidden direction character, an unknown color', [build({ label: '', message: 'x', color: 'blue' }).bad, build({ label: 'x', message: 'y'.repeat(41), color: 'blue' }).bad, build({ label: 'x\u202ey', message: 'z', color: 'blue' }).bad, build({ label: 'x', message: 'y', color: 'red' }).svg], [['label'], ['message'], ['label'], undefined]);
process.exit(fails ? 1 : 0);
