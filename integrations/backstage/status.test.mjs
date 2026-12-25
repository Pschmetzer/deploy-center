import assert from 'node:assert/strict';
import { projectOf, summarize } from './status.mjs';

const st = { schema: 1, projects: [
  { name: 'web', state: 'live', at: 1000, next: ['a', 'b'], check: { up: true } },
  { name: 'api', state: 'failed', at: 900, next: [] },
  { name: 'old', state: 'live', at: 1000, next: ['x'] },
  { name: 'busy', state: 'live', at: 1000, next: ['1', '2', '3', '4', '5'] },
  { name: 'down', state: 'live', at: 1000, next: [], check: { up: false } },
  { name: 'new', state: 'never' },
] };
const ok = (m) => console.log('ok - ' + m);

assert.equal(projectOf({ metadata: { annotations: { 'deploycenter.app/project': ' web ' } } }), 'web');
assert.equal(projectOf({ metadata: {} }), null); ok('annotation read');
const web = summarize(st, 'web', 2000);
assert.deepEqual([web.waiting, web.lastLiveAt, web.risk], [2, 1000, 'low']); ok('web: waiting, last live, low');
assert.equal(summarize(st, 'api', 2000).risk, 'high'); ok('failed is high');
assert.deepEqual(summarize(st, 'down', 2000).reasons, ['site-down']); ok('site down is high');
assert.equal(summarize(st, 'busy', 2000).risk, 'medium'); ok('many waiting is medium');
assert.equal(summarize(st, 'old', 1000 + 31 * 86400).risk, 'medium'); ok('stale with waiting is medium');
assert.equal(summarize(st, 'new', 2000).risk, 'unknown'); ok('never deployed is unknown');
const unlisted = { schema: 1, projects: [{ name: 'web', state: 'live', at: 1000, waiting: true, next: [] }] };
assert.equal(summarize(unlisted, 'web', 2000).waiting, 1); ok('waiting with no commits listed is not 0');
assert.equal(summarize(st, 'nope', 2000).found, false);
assert.equal(summarize({ schema: 2, projects: [] }, 'web').reason, 'schema'); ok('unknown schema and project are said');
