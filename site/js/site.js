// Every page but the docs: a theme switch (same choice as the home page, kept in this browser
// only) and a copy button on every code block. Nothing is sent anywhere.
(function () {
  var root = document.documentElement;
  // German pages get German labels and messages (the visible ones and those for screen readers)
  var tr = root.lang === 'de' ? function (en, de) { return de; } : function (en) { return en; };
  var current = function () {
    return root.getAttribute('data-theme') || (matchMedia('(prefers-color-scheme: light)').matches ? 'light' : 'dark');
  };

  // The browser bar follows a manual choice too: once the visitor picks a theme, one meta tag without a media query replaces the two.
  var COLORS = { dark: '#0b0d12', light: '#fbfbfd' };
  var paintBar = function (theme) {
    var metas = document.querySelectorAll('meta[name="theme-color"]');
    if (!metas.length || !COLORS[theme]) return;
    for (var i = 1; i < metas.length; i++) metas[i].remove();
    metas[0].removeAttribute('media');
    metas[0].setAttribute('content', COLORS[theme]);
  };
  // a choice saved on an earlier page: the bar follows it from the start, not only after the next click
  if (root.getAttribute('data-theme')) paintBar(root.getAttribute('data-theme'));
  // The home page shows its app pictures in the chosen theme (data-dark, data-light).
  var swapImages = function () {
    document.querySelectorAll('img[data-light]').forEach(function (img) {
      var pic = img.parentElement;
      if (pic && pic.tagName === 'PICTURE') pic.querySelectorAll('source').forEach(function (s) { s.remove(); });
      img.src = img.dataset[current()];
    });
  };
  if (root.hasAttribute('data-theme')) swapImages();
  var label = function () {
    document.querySelectorAll('.theme').forEach(function (b) {
      b.setAttribute('aria-label', current() === 'light' ? tr('Switch to dark mode', 'Zum dunklen Modus wechseln') : tr('Switch to light mode', 'Zum hellen Modus wechseln'));
    });
  };
  // another tab changed the theme: follow it without a reload
  window.addEventListener('storage', function (e) {
    if (e.key !== 'theme' || (e.newValue !== 'light' && e.newValue !== 'dark' && e.newValue !== null)) return;
    // null: the other tab went back to the system's appearance
    if (e.newValue === null) root.removeAttribute('data-theme'); else root.setAttribute('data-theme', e.newValue);
    paintBar(current()); swapImages(); label();
  });

  // theme switch in the top navigation; the home page has its own buttons in the page
  var links = document.querySelector('nav.top .links');
  if (links && !links.querySelector('.theme')) {
    var btn = document.createElement('button');
    btn.className = 'theme';
    btn.type = 'button';
    btn.innerHTML = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><circle cx="12" cy="12" r="4.5"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/></svg>';
    var dl = links.querySelector('a.dl');
    if (dl) links.insertBefore(btn, dl); else links.appendChild(btn);   // before "Download", as on the home page
  }
  label();
  matchMedia('(prefers-color-scheme: light)').addEventListener('change', label);
  document.querySelectorAll('.theme').forEach(function (b) {
    b.addEventListener('click', function () {
      var next = current() === 'light' ? 'dark' : 'light';
      // Back to what the system shows: the choice is forgotten and the page follows the system again.
      var system = matchMedia('(prefers-color-scheme: light)').matches ? 'light' : 'dark';
      if (next === system) root.removeAttribute('data-theme'); else root.setAttribute('data-theme', next);
      try { if (next === system) localStorage.removeItem('theme'); else localStorage.setItem('theme', next); } catch (e) { /* private window: the choice lasts for this page */ }
      paintBar(next); swapImages(); label();
    });
  });

  // copy button on code blocks; a fallback for browsers without the clipboard API, and a message for screen readers
  var live = document.createElement('div');
  live.className = 'sr'; live.setAttribute('role', 'status'); live.setAttribute('aria-live', 'polite');
  document.body.appendChild(live);
  var say = function (msg) { live.textContent = ''; setTimeout(function () { live.textContent = msg; }, 60); };
  var fallback = function (text) {
    var ta = document.createElement('textarea');
    ta.value = text; ta.setAttribute('readonly', ''); ta.style.position = 'fixed'; ta.style.opacity = '0';
    document.body.appendChild(ta); ta.select();
    var ok = false;
    try { ok = document.execCommand('copy'); } catch (e) { /* no copy command here */ }
    ta.remove();
    return ok;
  };
  window.dcCopyFallback = fallback;   // home.js uses it for its own copy buttons
  document.querySelectorAll('article pre').forEach(function (pre) {
    var b = document.createElement('button'), timer;
    b.className = 'copy';
    b.type = 'button';
    b.textContent = tr('Copy', 'Kopieren');
    b.setAttribute('aria-label', tr('Copy this code', 'Diesen Code kopieren'));
    b.addEventListener('click', function () {
      var code = pre.querySelector('code') || pre;
      var text = code.textContent.replace(/\n$/, '');
      var done = function (ok) {
        b.textContent = ok ? tr('Copied', 'Kopiert') : tr('Copy failed', 'Fehlgeschlagen');
        say(ok ? tr('Copied to the clipboard', 'In die Zwischenablage kopiert') : tr('Copying failed', 'Kopieren fehlgeschlagen'));
        clearTimeout(timer);
        timer = setTimeout(function () { b.textContent = tr('Copy', 'Kopieren'); }, 1800);
      };
      if (navigator.clipboard) navigator.clipboard.writeText(text).then(function () { done(true); }, function () { done(fallback(text)); });
      else done(fallback(text));
    });
    // beside the code, not inside it: selecting the code by hand and reading it aloud leave "Copy" out
    var wrap = document.createElement('div');
    wrap.className = 'copywrap';
    pre.parentNode.insertBefore(wrap, pre);
    wrap.appendChild(pre);
    wrap.appendChild(b);
  });
})();

// Search on the guides, blog and 404 pages: the index the docs search reads (/docs/search-index.en.json or .de.json),
// which also lists the guides and the blog. Loaded on first use, the other language only when a search finds nothing in
// the page's own; nothing is sent anywhere.
(function () {
  var q = document.querySelector('input[data-site-search]'), list = document.getElementById('site-results');
  if (!q || !list) return;
  var st = document.createElement('div');
  st.className = 'sr'; st.setAttribute('role', 'status'); st.setAttribute('aria-live', 'polite');
  list.parentNode.insertBefore(st, list);
  q.closest('.site-search').hidden = false;   // shown only when this script runs
  var index = null, loading = null, offline = false, broken = false;
  var DE = document.documentElement.lang === 'de', both = false;
  function T(en, de) { return DE ? de : en; }
  // "auto-deploy" and "autodeploy" are one word here (as in the docs search)
  function norm(s) { return s.toLowerCase().replace(/[-_`<>]/g, ''); }
  function get(lang) {
    return fetch('/docs/search-index.' + lang + '.json').then(function (r) { if (!r.ok) throw new Error(r.status); return r.json(); }).then(function (d) {
      return d.map(function (e) { return { e: e, k: norm(e.p + ' ' + e.h + ' ' + e.t), p: norm(e.p) }; });
    });
  }
  function load() {
    if (!loading) {
      loading = get(DE ? 'de' : 'en').then(function (d) { offline = false; broken = false; index = d; }).catch(function (e) {
        // a failure is not kept: the next focus asks again (offline, a changed network). Only a network error
        // (TypeError from fetch) is "offline"; a missing or bad index is something else.
        index = null; loading = null; offline = e instanceof TypeError; broken = !offline;
      });
    }
    return loading;
  }
  function esc(s) { return s.replace(/[&<>"]/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]; }); }
  function render() {
    var terms = norm(q.value).split(/\s+/).filter(Boolean), found = [];
    if (terms.length && offline) {
      list.innerHTML = '<li class="empty">' + T('Search is not available offline. Try again when you are back online.', 'Die Suche geht offline nicht. Versuch es wieder, wenn du online bist.') + '</li>';
      list.hidden = false; st.textContent = T('Search is not available offline', 'Die Suche geht offline nicht'); return;
    }
    if (terms.length && broken) {
      list.innerHTML = '<li class="empty">' + T('Search could not load. Try again later.', 'Die Suche ließ sich nicht laden. Versuch es später noch einmal.') + '</li>';
      list.hidden = false; st.textContent = T('Search could not load', 'Die Suche ließ sich nicht laden'); return;
    }
    if (!terms.length || !index) { list.hidden = true; list.innerHTML = ''; st.textContent = ''; return; }
    index.forEach(function (x) {
      var score = 0;
      for (var i = 0; i < terms.length; i++) {
        if (x.k.indexOf(terms[i]) < 0) return;
        score += x.p.indexOf(terms[i]) >= 0 ? 5 : 1;
      }
      found.push({ e: x.e, s: score + (x.e.h ? 0 : 2) });
    });
    if (!found.length && !both) {   // nothing in the page's own language: ask the other one, once
      both = true;
      get(DE ? 'en' : 'de').then(function (d) { index = index.concat(d); render(); }, function () { both = false; });
    }
    found.sort(function (a, b) { return b.s - a.s; });
    found = found.slice(0, +q.getAttribute('data-results') || 8);
    list.innerHTML = found.length ? found.map(function (r) {
      var title = r.e.h ? r.e.p + ' › ' + r.e.h : r.e.p;
      return '<li><a href="' + esc(r.e.u) + '">' + esc(title) + '</a><small>' + esc(r.e.t.slice(0, 120)) + '</small></li>';
    }).join('') : '<li class="empty">' + T('No results for \u201c', 'Nichts gefunden f\u00fcr \u201e') + esc(q.value.trim()) + T('\u201d', '\u201c') + '</li>';
    list.hidden = false;
    st.textContent = found.length ? found.length + (found.length === 1 ? T(' result', ' Treffer') : T(' results', ' Treffer')) : T('No results', 'Nichts gefunden');
  }
  // /search/?q=…: what the browser's own search box or a link asks for
  var asked = new URLSearchParams(location.search).get('q');
  if (asked && q.hasAttribute('data-results')) { q.value = asked.slice(0, 200); load().then(render); }
  q.addEventListener('focus', load);
  q.addEventListener('input', function () { load().then(render); });
  // a plain list of links, as in the docs search: the arrow keys move through them, Enter opens the first,
  // Esc closes the list (a second Esc clears the field)
  function close() { list.hidden = true; st.textContent = ''; }
  function move(d) {
    var items = Array.prototype.slice.call(list.querySelectorAll('a'));
    if (!items.length) return;
    var at = items.indexOf(document.activeElement);
    if (at < 0) { items[d > 0 ? 0 : items.length - 1].focus(); return; }
    var next = at + d;
    if (next < 0) q.focus(); else if (next < items.length) items[next].focus();
  }
  q.addEventListener('keydown', function (e) {
    if (e.key === 'ArrowDown') { e.preventDefault(); move(1); }
    else if (e.key === 'Enter') {
      var a = list.hidden ? null : list.querySelector('a');
      if (a) { e.preventDefault(); location.href = a.getAttribute('href'); }
    } else if (e.key === 'Escape') {
      if (!list.hidden) close(); else q.value = '';
    }
  });
  list.addEventListener('keydown', function (e) {
    if (e.key === 'ArrowDown') { e.preventDefault(); move(1); }
    else if (e.key === 'ArrowUp') { e.preventDefault(); move(-1); }
    else if (e.key === 'Escape') { close(); q.focus(); }
  });
  // Tab out of the box or the list: the list closes, as a click elsewhere does
  q.closest('.site-search').addEventListener('focusout', function (e) {
    var box = q.closest('.site-search');
    if (!e.relatedTarget || !box.contains(e.relatedTarget)) { if (!list.hidden) close(); }
  });
})();

// Guides, blog posts and comparisons: a link to the page's source on GitHub, so a reader who finds a mistake can fix it.
(function () {
  var path = location.pathname;
  if (!/^\/(de\/)?(guides|anleitungen|blog|compare|vergleich)\/[a-z0-9-]+\/$/.test(path)) return;
  var art = document.querySelector('main article');
  if (!art || art.querySelector('.edit-on-github')) return;
  var de = path.indexOf('/de/') === 0;
  var p = document.createElement('p');
  p.className = 'meta edit-on-github';
  p.appendChild(document.createTextNode(de ? 'Etwas falsch oder veraltet? ' : 'Something wrong or out of date? '));
  var a = document.createElement('a');
  a.href = 'https://github.com/Pschmetzer/deploy-center/edit/main/site' + path + 'index.html';
  a.rel = 'noopener';
  a.textContent = de ? 'Diese Seite auf GitHub bearbeiten' : 'Edit this page on GitHub';
  p.appendChild(a);
  art.appendChild(p);
})();

// Long guides, posts and comparisons: a link on every heading and, from five headings on, a folded table of contents above
// the first one. Made here from the headings' own ids, so it cannot differ from the page.
(function () {
  var art = document.querySelector('main article');
  if (!art || !/^\/(de\/)?(guides|anleitungen|blog|compare|vergleich)\/[a-z0-9-]+\/$/.test(location.pathname)) return;
  var de = document.documentElement.lang === 'de';
  var heads = Array.prototype.filter.call(art.querySelectorAll('h2[id]'), function (h) { return !h.closest('.ctabox, .related'); });
  if (!heads.length) return;
  var items = heads.map(function (h) { return { id: h.id, text: h.textContent.trim() }; });
  heads.forEach(function (h, i) {
    var a = document.createElement('a');
    a.className = 'anchor'; a.href = '#' + h.id; a.textContent = '#';
    a.setAttribute('aria-label', (de ? 'Link zum Abschnitt: ' : 'Link to section: ') + items[i].text);
    h.appendChild(a);
  });
  if (items.length < 5) return;
  var box = document.createElement('details'), sum = document.createElement('summary'), nav = document.createElement('nav'), ul = document.createElement('ul');
  box.className = 'toc';
  sum.textContent = de ? 'Auf dieser Seite' : 'On this page';
  nav.setAttribute('aria-label', sum.textContent);
  items.forEach(function (it) {
    var li = document.createElement('li'), a = document.createElement('a');
    a.href = '#' + it.id; a.textContent = it.text;
    li.appendChild(a); ul.appendChild(li);
  });
  nav.appendChild(ul); box.appendChild(sum); box.appendChild(nav);
  heads[0].parentNode.insertBefore(box, heads[0]);
})();

// 404 page: short addresses to say aloud or type (deploycenter.app/calc) lead to their page at once.
(function () {
  if (!document.getElementById('did-you-mean')) return;
  var SHORT = {
    '/calc': '/vercel-build-cost-calculator/', '/calculator': '/vercel-build-cost-calculator/',
    '/claude': '/claude-code/', '/install': '/docs/getting-started/',
    '/cli': '/docs/cli/', '/faq': '/docs/faq/', '/changelog': '/docs/changelog/', '/mcp': '/claude-code/'
  };
  var to = SHORT[location.pathname.replace(/\/+$/, '').toLowerCase()];
  if (to) location.replace(to + location.search + location.hash);
})();

// 404 page: "Did you mean ...?" with the address in the sitemap that shares the most words with the one asked for.
(function () {
  var box = document.getElementById('did-you-mean');
  if (!box) return;
  var SECTIONS = ['docs', 'guides', 'blog', 'compare', 'anleitungen', 'vergleich', 'html', 'index'];
  function words(path) {
    return path.toLowerCase().split(/[^a-z0-9]+/).filter(function (w) { return w.length > 2 && SECTIONS.indexOf(w) < 0; });
  }
  var asked = words(location.pathname);
  if (!asked.length) return;
  // a German address (/de/…): a German page wins a tie, and the question is German
  var de = location.pathname.indexOf('/de/') === 0;
  // one letter more, less or different counts as the same word (from five letters): "zeitleist" is "zeitleiste"
  function near(a, b) {
    if (a === b) return true;
    if (Math.min(a.length, b.length) < 5 || Math.abs(a.length - b.length) > 1) return false;
    var i = 0, j = 0, diff = 0;
    while (i < a.length && j < b.length) {
      if (a[i] === b[j]) { i++; j++; continue; }
      if (++diff > 1) return false;
      if (a.length > b.length) i++; else if (b.length > a.length) j++; else { i++; j++; }
    }
    return diff + (a.length - i) + (b.length - j) <= 1;
  }
  fetch('/sitemap.xml').then(function (r) { if (!r.ok) throw new Error(r.status); return r.text(); }).then(function (xml) {
    var best = null, top = 0, topBase = 0;
    (xml.match(/<loc>[^<]+<\/loc>/g) || []).forEach(function (loc) {
      var path = loc.slice(5, -6).replace(/^https?:\/\/[^/]+/, '');
      var there = words(path);
      var same = asked.filter(function (x) { return there.some(function (w) { return near(x, w); }); }).length;
      // shared words against all words of both, so a short exact page wins over a long one; the language only
      // breaks a tie and never lifts a weak match over the bar
      var base = same / (asked.length + there.length - same);
      var score = base + ((path.indexOf('/de/') === 0) === de ? 0.01 : 0);
      if (score > top) { top = score; topBase = base; best = path; }
    });
    if (!best || topBase < 0.34) return;
    var a = box.querySelector('a');
    a.href = best;
    a.textContent = best;
    if (de) { box.lang = 'de'; box.firstChild.nodeValue = 'Meintest du '; }
    box.hidden = false;
  }).catch(function () { /* offline: the page works without the suggestion */ });
})();

// "This page is also in German/English": a quiet line when the browser asks for the other language. No redirect, no
// cookie; closing it is remembered for this tab only.
(function () {
  var here = document.documentElement.lang === 'de' ? 'de' : 'en', other = here === 'de' ? 'en' : 'de';
  var alt = document.querySelector('link[rel="alternate"][hreflang="' + other + '"]');
  if (!alt || !navigator.languages && !navigator.language) return;
  var asked = (navigator.languages && navigator.languages.length ? navigator.languages : [navigator.language]).map(function (l) { return String(l).toLowerCase().slice(0, 2); });
  var first = asked.indexOf(other), mine = asked.indexOf(here);
  if (first < 0 || (mine >= 0 && mine < first)) return;
  try { if (sessionStorage.getItem('langhint')) return; } catch (e) {}
  var bar = document.createElement('p');
  bar.className = 'langhint';
  bar.lang = other;
  var a = document.createElement('a');
  a.href = alt.getAttribute('href');
  a.hreflang = other;
  a.textContent = other === 'de' ? 'Auf Deutsch lesen' : 'Read in English';
  var x = document.createElement('button');
  x.type = 'button';
  x.textContent = '×';
  x.setAttribute('aria-label', other === 'de' ? 'Hinweis schließen' : 'Close this note');
  x.addEventListener('click', function () { try { sessionStorage.setItem('langhint', '1'); } catch (e) {} bar.remove(); });
  bar.appendChild(document.createTextNode(other === 'de' ? 'Diese Seite gibt es auch auf Deutsch. ' : 'This page is also available in English. '));
  bar.appendChild(a);
  bar.appendChild(x);
  document.body.insertBefore(bar, document.body.firstChild);
})();
