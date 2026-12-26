// The ignore-command generator (English and German page): a script that decides whether a push is built, for Vercel's Ignored
// Build Step or Netlify's `ignore`. Runs in the browser; nothing is sent anywhere. Every typed value is checked against a short
// list of characters before it goes into the script. The builder at the top has no page in it: tests/site/ignore-command.mjs
// runs what it writes.
(function (root) {
  var FOLDER = /^(?!-)[A-Za-z0-9._@\/-]{1,120}$/, BRANCH = /^(?!-)[A-Za-z0-9._\/*-]{1,80}$/, MARK = /^[A-Za-z0-9 ._\[\]-]{1,40}$/;
  var HOSTS = {
    vercel: { branch: '"${VERCEL_GIT_COMMIT_REF:-}"', prod: '[ "${VERCEL_ENV:-}" = production ]', message: '"${VERCEL_GIT_COMMIT_MESSAGE:-}"', prev: 'VERCEL_GIT_PREVIOUS_SHA' },
    netlify: { branch: '"${HEAD:-${BRANCH:-}}"', prod: '[ "${CONTEXT:-}" = production ]', message: '"$(git log -1 --format=%B)"', prev: 'CACHED_COMMIT_REF' }
  };
  function split(text) { return (text || '').split(/[\s,]+/).filter(Boolean); }
  // Where the project sits in its repository -> the folders that fit, seen from the project's root directory.
  var LAYOUTS = { root: '.', apps: '. ../../packages/ui' };
  // o: {host, folders, branches, mark, production}; gives {bad: [names of fields]} or {script, config, file}
  function build(o) {
    var h = HOSTS[o.host], bad = [], folders = split(o.folders), branches = split(o.branches), mark = (o.mark || '').trim();
    if (folders.some(function (f) { return !FOLDER.test(f); })) bad.push('folders');
    if (branches.some(function (b) { return !BRANCH.test(b); })) bad.push('branches');
    if (mark && !MARK.test(mark)) bad.push('mark');
    if (!h || bad.length) return { bad: bad };
    if (!folders.length && !branches.length && !mark && !o.production) return { bad: [], empty: true };
    var s = '#!/usr/bin/env bash\n# scripts/ignore-build.sh: exit 0 = skip this build, exit 1 = build\nset -u\n';
    if (o.production) s += '\n# Build production only.\n' + h.prod + ' || exit 0\n';
    if (branches.length) s += '\n# Branches that never get a build.\ncase ' + h.branch + ' in ' + branches.join('|') + ') exit 0 ;; esac\n';
    if (mark) s += '\n# A commit message with this text skips the build (only the newest commit of a push is read).\n' +
      'grep -qiF -- \'' + mark + '\' <<<' + h.message + ' && exit 0\n';
    var paths = folders.map(function (f) { return "'" + f + "'"; }).join(' ');
    if (folders.length) s += '\n# A folder that is not there (seen from the project\'s root directory) is named in the build log: check the spelling.\n' +
      'for d in ' + paths + '; do\n  [ -e "$d" ] || echo "ignore-build: no folder \'$d\' seen from $(pwd). Check the spelling."\ndone\n' +
      '\n# Skip when none of these folders changed since the last build. Whenever that cannot be told: build.\n' +
      'prev="${' + h.prev + ':-}"\n[ -n "$prev" ] || exit 1\n' +
      (o.host === 'netlify' ? '[ "$prev" != "${COMMIT_REF:-}" ] || exit 1\n' : '') +
      'git cat-file -e "$prev^{commit}" 2>/dev/null || git fetch --depth=1 origin "$prev" 2>/dev/null || exit 1\n' +
      'git diff --quiet "$prev" HEAD -- ' + paths + '\ncase $? in\n  0) exit 0 ;;\n  1) ;;  # something changed\n' +
      '  *) echo "ignore-build: git could not compare these folders (see the line above). Each must be inside the repository. Building." ;;\nesac\n';
    s += '\nexit 1\n';
    return {
      bad: [], script: s, file: o.host === 'netlify' ? 'netlify.toml' : 'vercel.json',
      config: o.host === 'netlify' ? '[build]\n  ignore = "bash scripts/ignore-build.sh"\n' : '{\n  "ignoreCommand": "bash scripts/ignore-build.sh"\n}\n'
    };
  }
  if (typeof module !== 'undefined' && module.exports) { module.exports = { build: build }; return; }

  var $ = function (id) { return document.getElementById(id); };
  if (!$('ig-host')) return;
  var de = (document.documentElement.lang || 'en').slice(0, 2) === 'de';
  var T = de ? { bad: 'Hier sind nur Buchstaben, Ziffern und wenige Zeichen erlaubt: ', empty: 'Wähle mindestens eine Regel.', ready: 'Das Skript ist fertig.', copied: 'Kopiert', failed: 'Kopieren fehlgeschlagen' }
    : { bad: 'Only letters, digits and a few characters are allowed here: ', empty: 'Pick at least one rule.', ready: 'The script is ready.', copied: 'Copied', failed: 'Copy failed' };
  function update() {
    var r = build({ host: $('ig-host').value, folders: $('ig-folders').value, branches: $('ig-branches').value, mark: $('ig-mark').value, production: $('ig-prod').checked });
    ['folders', 'branches', 'mark'].forEach(function (f) { $('ig-' + f).setAttribute('aria-invalid', String(r.bad.indexOf(f) >= 0)); });
    $('ig-out').hidden = !r.script;
    var note = r.bad.length ? T.bad + r.bad.map(function (f) { return document.querySelector('label[for="ig-' + f + '"]').textContent; }).join(', ') : r.empty ? T.empty : T.ready;
    if ($('ig-msg').textContent !== note) $('ig-msg').textContent = note;
    if (!r.script) return;
    $('ig-script').textContent = r.script; $('ig-config').textContent = r.config; $('ig-file').textContent = r.file;
  }
  function copy(btn, src) {
    btn.addEventListener('click', function () {
      var old = btn.dataset.label || (btn.dataset.label = btn.textContent);
      var say = function (t) { btn.textContent = t; $('ig-msg').textContent = t; setTimeout(function () { btn.textContent = old; }, 1500); };
      if (navigator.clipboard && navigator.clipboard.writeText) navigator.clipboard.writeText($(src).textContent).then(function () { say(T.copied); }, function () { say(T.failed); });
      else say(T.failed);
    });
  }
  // Before the listeners below, so update() reads the folders of the chosen layout.
  $('ig-layout').addEventListener('input', function () { $('ig-folders').value = LAYOUTS[this.value]; update(); });
  copy($('ig-copy-script'), 'ig-script'); copy($('ig-copy-config'), 'ig-config');
  ['host', 'folders', 'branches', 'mark', 'prod'].forEach(function (f) { $('ig-' + f).addEventListener('input', update); });
  update();
})(this);
