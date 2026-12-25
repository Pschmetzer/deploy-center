// The demo page (English and German): made-up projects, pushes and builds, all in this tab. Nothing is sent, nothing is saved.
(function () {
  var $ = function (id) { return document.getElementById(id); };
  if (!$('demo-rows')) return;
  var de = (document.documentElement.lang || 'en').slice(0, 2) === 'de';
  var CENTS = 6;   // an example price per build, named on the page
  var NAMES = ['shop-web', 'shop-api', 'docs'];
  var COMMITS = de ? ['Tippfehler', 'Farbe des Knopfs', 'Test ergänzt', 'Pakete aktualisiert', 'Agent: Schritt 3', 'Text gekürzt']
    : ['fix typo', 'button colour', 'add test', 'bump packages', 'agent: step 3', 'shorten text'];
  var T = de ? {
    live: 'alles live', one: '1 Commit wartet', many: ' Commits warten', deploy: 'Deployen', auto: 'Push deployt', hand: 'Von Hand',
    pushOn: function (c, n) { return 'Push „' + c + '“: ' + n + ' Builds gestartet.'; },
    pushOff: function (c) { return 'Push „' + c + '“: kein Build, der Commit wartet.'; },
    done: function (n, c) { return n + ' deployt: 1 Build für ' + (c === 1 ? '1 Commit' : c + ' Commits') + '.'; },
    all: function (n) { return n === 1 ? '1 Projekt deployt: 1 Build.' : n + ' Projekte deployt: ' + n + ' Builds.'; },
    off: 'Auto-Deploy ist aus. Pushes starten nichts mehr.', on: 'Auto-Deploy ist an. Jeder Push baut alle drei Projekte.',
    reset: 'Von vorn.', money: function (v) { return '≈ ' + v.toFixed(2).replace('.', ',') + ' $'; }
  } : {
    live: 'all live', one: '1 commit waiting', many: ' commits waiting', deploy: 'Deploy', auto: 'Push deploys', hand: 'By hand',
    pushOn: function (c, n) { return 'Push "' + c + '": ' + n + ' builds started.'; },
    pushOff: function (c) { return 'Push "' + c + '": no build, the commit waits.'; },
    done: function (n, c) { return n + ' deployed: 1 build for ' + (c === 1 ? '1 commit' : c + ' commits') + '.'; },
    all: function (n) { return n === 1 ? '1 project deployed: 1 build.' : n + ' projects deployed: ' + n + ' builds.'; },
    off: 'Auto-deploy is off. Pushes start nothing now.', on: 'Auto-deploy is on. Every push builds all three projects.',
    reset: 'Starting over.', money: function (v) { return '≈ $' + v.toFixed(2); }
  };
  var auto = true, pushes = 0, builds = 0, waiting = [0, 0, 0], rows = [];
  NAMES.forEach(function (n, i) {
    var tr = document.createElement('tr'), name = document.createElement('th'), mode = document.createElement('td'), wait = document.createElement('td'), act = document.createElement('td');
    name.scope = 'row'; name.textContent = n;
    var b = document.createElement('button'); b.type = 'button'; b.className = 'btn'; b.textContent = T.deploy; b.setAttribute('aria-label', T.deploy + ': ' + n);
    b.addEventListener('click', function () { if (!waiting[i]) return; var c = waiting[i]; waiting[i] = 0; builds++; draw(T.done(n, c)); });
    act.appendChild(b); [name, mode, wait, act].forEach(function (c) { tr.appendChild(c); });
    $('demo-rows').appendChild(tr); rows.push({ mode: mode, wait: wait, button: b });
  });
  function draw(say) {
    rows.forEach(function (r, i) {
      r.mode.textContent = auto ? T.auto : T.hand;
      r.wait.textContent = !waiting[i] ? T.live : waiting[i] === 1 ? T.one : waiting[i] + T.many;
      r.button.setAttribute('aria-disabled', String(!waiting[i]));   // not `disabled`: the keyboard focus would be lost
    });
    var any = waiting.some(Boolean);
    $('demo-all').setAttribute('aria-disabled', String(!any));
    $('demo-pushes').textContent = pushes; $('demo-builds').textContent = builds; $('demo-cost').textContent = T.money(builds * CENTS / 100);
    if (say) $('demo-say').textContent = say;
  }
  $('demo-auto').addEventListener('change', function () { auto = $('demo-auto').checked; draw(auto ? T.on : T.off); });
  $('demo-push').addEventListener('click', function () {
    var c = COMMITS[pushes % COMMITS.length]; pushes++;
    // A build takes everything that waits with it.
    if (auto) { builds += NAMES.length; waiting = [0, 0, 0]; draw(T.pushOn(c, NAMES.length)); }
    else { waiting = waiting.map(function (w) { return w + 1; }); draw(T.pushOff(c)); }
  });
  $('demo-all').addEventListener('click', function () {
    var n = waiting.filter(Boolean).length; if (!n) return;
    builds += n; waiting = [0, 0, 0]; draw(T.all(n));
  });
  $('demo-reset').addEventListener('click', function () { auto = true; $('demo-auto').checked = true; pushes = builds = 0; waiting = [0, 0, 0]; draw(T.reset); });
  $('demo-auto').checked = true; draw();
})();
