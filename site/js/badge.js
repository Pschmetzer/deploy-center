// The badge generator (English and German page): a README badge that says what deploying on demand saved, as Markdown, as HTML and
// as an SVG file of your own. Runs in the browser; nothing is sent anywhere, the preview is drawn here. The builder at the top has
// no page in it: tests/site/badge.mjs runs it.
(function (root) {
  var COLORS = { green: ['brightgreen', '#2da44e'], blue: ['blue', '#0969da'], grey: ['lightgrey', '#6e7781'] }, TEXT = /^[^\u0000-\u001f\u007f-\u009f\u202a-\u202e\u2066-\u2069]{1,40}$/;
  var HOME = 'https://deploycenter.app/';
  function esc(t) { return t.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;'); }
  // shields.io reads - and _ in a path as separators: doubled they are themselves.
  function part(t) { return encodeURIComponent(t.replace(/-/g, '--').replace(/_/g, '__')).replace(/[()'*!]/g, function (c) { return '%' + c.charCodeAt(0).toString(16).toUpperCase(); }); }
  function wide(t) { return Math.round(Array.from(t).reduce(function (n, c) { return n + (/[ilj.,:;'|!() ]/.test(c) ? 4 : /[mwMW@%]/.test(c) ? 10 : c.charCodeAt(0) > 0x2e80 ? 12 : 7); }, 0)) + 10; }
  // o: {label, message, color}; gives {bad: [names of fields]} or {url, markdown, html, svg}
  function build(o) {
    var c = COLORS[o.color], label = (o.label || '').trim(), message = (o.message || '').trim(), bad = [];
    if (!TEXT.test(label)) bad.push('label');
    if (!TEXT.test(message)) bad.push('message');
    if (!c || bad.length) return { bad: bad };
    var url = 'https://img.shields.io/badge/' + part(label) + '-' + part(message) + '-' + c[0], alt = label + ': ' + message;
    var a = wide(label), b = wide(message), w = a + b;
    return {
      bad: [], url: url,
      markdown: '[![' + alt.replace(/[\\\[\]`*_<>]/g, '\\$&') + '](' + url + ')](' + HOME + ')',
      html: '<a href="' + HOME + '"><img src="' + url + '" alt="' + esc(alt) + '"></a>',
      svg: '<svg xmlns="http://www.w3.org/2000/svg" width="' + w + '" height="20" role="img" aria-label="' + esc(alt) + '"><title>' + esc(alt) + '</title>' +
        '<clipPath id="r"><rect width="' + w + '" height="20" rx="3"/></clipPath><g clip-path="url(#r)"><rect width="' + a + '" height="20" fill="#444"/><rect x="' + a + '" width="' + b + '" height="20" fill="' + c[1] + '"/></g>' +
        '<g fill="#fff" text-anchor="middle" font-family="Verdana,Geneva,DejaVu Sans,sans-serif" font-size="11"><text x="' + a / 2 + '" y="14">' + esc(label) + '</text><text x="' + (a + b / 2) + '" y="14">' + esc(message) + '</text></g></svg>'
    };
  }
  if (typeof module !== 'undefined' && module.exports) { module.exports = { build: build }; return; }

  var $ = function (id) { return document.getElementById(id); };
  if (!$('bg-label')) return;
  var de = (document.documentElement.lang || 'en').slice(0, 2) === 'de';
  var T = de ? { bad: 'Hier fehlt ein Text, oder er ist länger als 40 Zeichen: ', ready: 'Das Badge ist fertig.', copied: 'Kopiert', failed: 'Kopieren fehlgeschlagen' }
    : { bad: 'A text is missing here, or it is longer than 40 characters: ', ready: 'The badge is ready.', copied: 'Copied', failed: 'Copy failed' };
  function update() {
    var r = build({ label: $('bg-label').value, message: $('bg-message').value, color: $('bg-color').value });
    ['label', 'message'].forEach(function (f) { $('bg-' + f).setAttribute('aria-invalid', String(r.bad.indexOf(f) >= 0)); });
    $('bg-out').hidden = !r.svg;
    var note = r.bad.length ? T.bad + r.bad.map(function (f) { return document.querySelector('label[for="bg-' + f + '"]').textContent; }).join(', ') : T.ready;
    if ($('bg-msg').textContent !== note) $('bg-msg').textContent = note;
    if (!r.svg) return;
    $('bg-img').src = 'data:image/svg+xml,' + encodeURIComponent(r.svg); $('bg-img').alt = $('bg-label').value.trim() + ': ' + $('bg-message').value.trim();
    $('bg-md').textContent = r.markdown; $('bg-html').textContent = r.html; $('bg-svg').textContent = r.svg;
  }
  function copy(btn, src) {
    btn.addEventListener('click', function () {
      var old = btn.dataset.label || (btn.dataset.label = btn.textContent);
      var say = function (t) { btn.textContent = t; $('bg-msg').textContent = t; setTimeout(function () { btn.textContent = old; }, 1500); };
      if (navigator.clipboard && navigator.clipboard.writeText) navigator.clipboard.writeText($(src).textContent).then(function () { say(T.copied); }, function () { say(T.failed); });
      else say(T.failed);
    });
  }
  copy($('bg-copy-md'), 'bg-md'); copy($('bg-copy-html'), 'bg-html'); copy($('bg-copy-svg'), 'bg-svg');
  ['label', 'message', 'color'].forEach(function (f) { $('bg-' + f).addEventListener('input', update); });
  update();
})(this);
