// The build cost calculator (English and German page). Runs in the browser; nothing is sent anywhere.
// The numbers are in the address (?p=&u=&c=&d=&w=), so a copied link shows the same result.
// ?embed=1 hides the site frame, for an <iframe> on another page.
(function () {
  var $ = function (id) { return document.getElementById(id); };
  var de = (document.documentElement.lang || 'en').slice(0, 2) === 'de';
  // the symbol only: the numbers are the ones you type, in your own currency (?cur=eur in the link)
  var cur = new URLSearchParams(location.search).get('cur') === 'eur' ? '\u20ac' : '$';
  var T = de ? {
    locale: 'de-DE', unit: '\u00a0$',
    said: function (save, now, after) { return 'Du würdest etwa ' + save + ' im Monat sparen. Mit Auto-Deploy ' + now + ', mit Deploy von Hand ' + after + '.'; },
    tweet: function (now, after) { return 'Auto-Deploy würde mich etwa ' + now + ' im Monat an Builds kosten. Von Hand deployen: ' + after + '. Berechnet mit Deploy Center'; },
    share: function (now, after) { return 'Auto-Deploy würde mich etwa ' + now + ' im Monat an Builds kosten. Von Hand deployen: ' + after + '.'; },
    shareTitle: 'Vercel-Build-Kosten-Rechner', peek: ['Du sparst ', ' im Monat'], nothing: 'Du deployst so oft, wie du pushst: Hier ist nichts zu sparen. Gespart wird, wenn ein Deploy mehrere Pushes bündelt.', range: function (min, max) { return 'Hier geht ' + min + ' bis ' + max + '.'; }, copy: 'Link kopieren', copied: 'Kopiert', failed: 'Kopieren fehlgeschlagen', valuetext: function (c) { return c.toFixed(2).replace('.', ',') + ' ' + cur; },
    report: 'Sch\u00e4tzung der Build-Kosten im Monat', note: 'Sch\u00e4tzung, kein Angebot. Nachrechnen: ', cents: 'Cent', now: 'Mit Auto-Deploy ($)', after: 'Deploy von Hand ($)', save: 'Ersparnis ($)', sep: ';', file: 'build-kosten.csv', md: 'Bericht kopieren (Markdown)'
  } : {
    locale: 'en-US', unit: '',
    said: function (save, now, after) { return 'You would save about ' + save + ' a month. With auto-deploy ' + now + ', deploying by hand ' + after + '.'; },
    tweet: function (now, after) { return 'Auto-deploy would cost me about ' + now + '/month in builds. Deploying by hand: ' + after + '. Calculated with Deploy Center'; },
    share: function (now, after) { return 'Auto-deploy would cost me about ' + now + '/month in builds. Deploying by hand: ' + after + '.'; },
    shareTitle: 'Vercel build cost calculator', peek: ['You save ', ' a month'], nothing: 'You deploy as often as you push, so there is nothing to save here. The saving comes from one deploy covering several pushes.', range: function (min, max) { return 'This takes ' + min + ' to ' + max + '.'; }, copy: 'Copy link', copied: 'Copied', failed: 'Copy failed', valuetext: function (c) { return cur + c.toFixed(2); },
    report: 'Estimated build costs a month', note: 'An estimate, not a quote. Recalculate: ', cents: 'cents', now: 'With auto-deploy ($)', after: 'Deploying by hand ($)', save: 'Saving ($)', sep: ',', file: 'build-cost-estimate.csv', md: 'Copy report (Markdown)'
  };
  var ids = ['p', 'u', 'c', 'd', 'w'];
  if (!$('p')) return;
  var q = new URLSearchParams(location.search);
  if (q.get('embed') === '1') document.documentElement.classList.add('embed');

  // under $10 with cents, so a small saving does not show as $0. The three results share one precision
  // (cents when the biggest is under $10), so they add up on screen.
  var withCents = false;
  function fmt(v) {
    var n = withCents || (v > 0 && v < 10) ? v.toLocaleString(T.locale, { minimumFractionDigits: 2, maximumFractionDigits: 2 })
                            : Math.round(v).toLocaleString(T.locale);
    return de ? n + '\u00a0' + cur : cur + n;
  }
  function setValue(id, v) {
    var el = $(id);
    if (v >= +el.min && v <= +el.max) el.value = v;
  }
  ids.forEach(function (id) { setValue(id, +q.get(id)); });

  // optional helper: minutes per build x price per minute (in cents) fills the cost per build
  var bm = $('bm'), br = $('br');
  // "1,5" as well as "1.5": the German page takes a decimal comma (the fields are text, not number, so it reaches us)
  function num(el) { var v = parseFloat(String(el && el.value || '').replace(',', '.')); return v > 0 ? v : 0; }
  if (bm && br) {
    var qm = parseFloat(q.get('m')), qr = parseFloat(q.get('r'));
    if (qm > 0) bm.value = qm;
    if (qr > 0) br.value = qr;
  }
  function fromMinutes() {
    var raw = num(bm) * num(br);
    if (!(raw > 0)) return false;
    // whole cents, as the slider takes them; under one cent counts as the slider's least, not as "unchanged"
    $('c').value = Math.min(+$('c').max, Math.max(+$('c').min || 1, Math.round(raw)));
    return true;
  }
  // Agent mode: sessions per project per day x pushes per session fills the pushes per day (rounded, within the slider)
  var ags = $('as'), agp = $('ap');
  if (ags && agp) {
    var qs = parseFloat(q.get('s')), qg = parseFloat(q.get('g'));
    if (qs > 0) ags.value = qs;
    if (qg > 0) agp.value = qg;
  }
  function fromAgent() {
    var raw = num(ags) * num(agp);
    if (!(raw > 0)) return false;
    $('u').value = Math.min(+$('u').max, Math.max(+$('u').min || 1, Math.round(raw)));
    return true;
  }
  // "per week": the deploys by hand count per week of five working days (?dw=1 in the link)
  var dweek = $('dweek');
  if (dweek && q.get('dw') === '1') dweek.checked = true;
  function weekly() { return !!(dweek && dweek.checked); }
  function extra() {
    return (num(bm) ? '&m=' + num(bm) : '') + (num(br) ? '&r=' + num(br) : '') + (num(ags) && num(agp) ? '&s=' + num(ags) + '&g=' + num(agp) : '') + (weekly() ? '&dw=1' : '') + (cur === '$' ? '' : '&cur=eur');
  }
  // A cost per build in the link wins: it may have been set by hand after the minutes.
  if (bm && br && num(bm) && num(br) && !(q.get('c') > 0)) fromMinutes();

  if (ags && agp && num(ags) && num(agp) && !(q.get('u') > 0)) fromAgent();
  // Pushes set by hand: the sessions no longer say where they came from, nor go into the link.
  function clearAgent() { if (ags && agp) { ags.value = ''; agp.value = ''; } }

  // The cost per build set by hand: the minutes and price no longer say where it came from, nor go into the link.
  function clearMinutes() { if (bm && br) { bm.value = ''; br.value = ''; } }
  var moved = false;
  function link() {
    var canon = document.querySelector('link[rel="canonical"]');
    var base = canon ? canon.href.split('?')[0] : location.origin + location.pathname;
    return base + '?' + ids.map(function (id) { return id + '=' + $(id).value; }).join('&') + extra();
  }
  function calc() {
    var p = +$('p').value, u = +$('u').value, c = +$('c').value / 100, d = +$('d').value, days = +$('w').value || 22;
    ids.forEach(function (id) { var n = $(id + 'n'); if (document.activeElement !== n) n.value = $(id).value; });
    $('c').setAttribute('aria-valuetext', T.valuetext(c));
    var perDay = weekly() ? d / 5 : d;
    var now = p * u * c * days, after = p * Math.min(perDay, u) * c * days, save = Math.max(0, now - after);
    $('wd').textContent = days;
    withCents = [now, after, save].some(function (v) { return v > 0 && v < 10; });
    $('now').textContent = fmt(now); $('after').textContent = fmt(after); $('save').textContent = fmt(save);
    saved.textContent = fmt(save);
    $('tweet').href = 'https://x.com/intent/post?text=' + encodeURIComponent(T.tweet(fmt(now), fmt(after))) + '&url=' + encodeURIComponent(link());
    // the address bar carries the numbers too, so a copied URL shows the same result
    if (moved) {
      try {
        var keep = q.get('embed') === '1' ? '&embed=1' : '';
        history.replaceState(null, '', '?' + ids.map(function (id) { return id + '=' + $(id).value; }).join('&') + extra() + keep);
      } catch (e) { /* no history API access: the page still works */ }
    }
    none.hidden = !(now > 0 && save === 0);
    return { now: now, after: after, save: save };
  }
  // on a phone the result is below every input: this line stays at the foot of the screen while the inputs are on it
  var peek = document.createElement('p'), saved = document.createElement('b');
  peek.className = 'peek'; peek.setAttribute('aria-hidden', 'true');
  peek.append(T.peek[0], saved, T.peek[1]);
  $('p').closest('.card').appendChild(peek);
  var none = document.createElement('p');
  none.className = 'hint'; none.textContent = T.nothing; none.hidden = true;
  $('save').parentNode.insertBefore(none, $('save').nextSibling);
  // read out the saving once the typing or the sliding stops (300 ms), not on every key: a slider fires input
  // and change together, and a number field would be read out only after it loses focus
  function say() { var r = calc(); $('said').textContent = T.said(fmt(r.save), fmt(r.now), fmt(r.after)) + (none.hidden ? '' : ' ' + T.nothing); }
  var sayTimer = null;
  function sayLater() { clearTimeout(sayTimer); sayTimer = setTimeout(say, 300); }

  ids.forEach(function (id) {
    var r = $(id), n = $(id + 'n');
    r.addEventListener('input', function () { if (id === 'c') clearMinutes(); if (id === 'u') clearAgent(); moved = true; calc(); sayLater(); });
    // the number field sets the slider, within its limits
    n.min = r.min; n.max = r.max;
    // a number the slider cannot take is said so, not ignored
    var warn = document.createElement('div');
    warn.className = 'hint'; warn.setAttribute('role', 'status');
    n.closest('.field').appendChild(warn);
    var check = function () { var bad = n.value !== '' && (+n.value < +r.min || +n.value > +r.max); warn.textContent = bad ? T.range(r.min, r.max) : ''; };
    n.addEventListener('input', check);
    r.addEventListener('input', function () { warn.textContent = ''; });
    n.addEventListener('input', function () { var v = Math.round(+n.value); if (v >= +r.min && v <= +r.max) { if (id === 'c') clearMinutes(); if (id === 'u') clearAgent(); r.value = v; moved = true; calc(); sayLater(); } });
    n.addEventListener('change', function () {
      var v = Math.min(+r.max, Math.max(+r.min, Math.round(+n.value) || +r.min));
      r.value = v; n.value = v; moved = true; sayLater();
    });
  });

  // currency symbol: only the sign changes, nothing is converted (a host that bills in euros: type its euro cents)
  var wf = $('w') && $('w').closest('.field');
  if (wf) {
    var cf = document.createElement('div');
    cf.className = 'field';
    cf.innerHTML = '<div class="fh"><label for="cur"></label><select id="cur"><option value="usd">$</option><option value="eur">\u20ac</option></select></div>'
      + '<div class="hint"></div>';
    cf.querySelector('label').textContent = de ? 'W\u00e4hrungszeichen' : 'Currency sign';
    cf.querySelector('.hint').textContent = de ? 'Nur das Zeichen \u00e4ndert sich, es wird nichts umgerechnet. Gib die Cent deiner eigenen W\u00e4hrung ein.'
      : 'Only the sign changes; nothing is converted. Type the cents in your own currency.';
    wf.parentNode.insertBefore(cf, wf.nextSibling);
    var cs = $('cur');
    cs.value = cur === '$' ? 'usd' : 'eur';
    cs.addEventListener('change', function () {
      cur = cs.value === 'eur' ? '\u20ac' : '$';
      moved = true; calc(); say();
    });
  }
  if (dweek) dweek.addEventListener('change', function () { moved = true; calc(); sayLater(); });

  [bm, br].forEach(function (el) {
    if (!el) return;
    el.addEventListener('input', function () { if (fromMinutes()) { moved = true; calc(); sayLater(); } else if (moved) { moved = true; calc(); } });
  });

  [ags, agp].forEach(function (el) {
    if (!el) return;
    el.addEventListener('input', function () { if (fromAgent()) { moved = true; calc(); sayLater(); } else if (moved) { moved = true; calc(); } });
  });
  // agent presets: sessions a day and pushes per session are assumptions, not measurements; they fill the two fields only
  document.querySelectorAll('button[data-agent]').forEach(function (b) {
    b.addEventListener('click', function () {
      var v = b.getAttribute('data-agent').split(',');
      ags.value = v[0]; agp.value = v[1];
      if (fromAgent()) { moved = true; say(); }
    });
  });

  // example scenarios: they set projects, pushes and deploys by hand, never the cost per build
  document.querySelectorAll('button[data-scenario]').forEach(function (b) {
    b.addEventListener('click', function () {
      var v = b.getAttribute('data-scenario').split(',');
      ['p', 'u', 'd'].forEach(function (id, i) { setValue(id, +v[i]); });
      moved = true; say();
    });
  });

  // back to the values the page starts with (the currency stays)
  $('resetbtn').addEventListener('click', function () {
    ids.forEach(function (id) { $(id).value = $(id).defaultValue; });
    document.querySelectorAll('.field [role="status"]').forEach(function (w) { w.textContent = ''; });
    clearAgent(); clearMinutes();
    if (dweek) dweek.checked = false;
    moved = false;
    try { history.replaceState(null, '', location.pathname + (q.get('embed') === '1' ? '?embed=1' : '')); } catch (e) { /* no history API access */ }
    say();
  });

  // the inputs (named by their own labels) and the three results, for a report or a spreadsheet
  function rows() {
    var r = calc();
    var label = function (id) { return document.querySelector('label[for="' + id + '"]').textContent.trim(); };
    var plain = function (v) { var s = String(Math.round(v * 100) / 100); return de ? s.replace('.', ',') : s; };
    var out = ids.map(function (id) { return [label(id) + (id === 'c' ? ' (' + T.cents + ')' : ''), $(id).value]; });
    if (bm && br && num(bm) && num(br)) out.push([label('bm'), plain(num(bm))], [label('br'), plain(num(br))]);
    if (weekly()) out[ids.indexOf('d')][0] += de ? ' (pro Woche)' : ' (per week)';
    var sym = function (t) { return t.replace('($)', '(' + cur + ')'); };
    out.push([sym(T.now), plain(r.now)], [sym(T.after), plain(r.after)], [sym(T.save), plain(r.save)]);
    return out;
  }
  // The clipboard API, else the old way: an embedded frame without clipboard-write permission refuses the API.
  function copyText(text) {
    var api = navigator.clipboard ? navigator.clipboard.writeText(text) : Promise.reject();
    return api.catch(function () {
      var t = document.createElement('textarea');
      t.value = text; t.setAttribute('readonly', ''); t.className = 'sr';
      document.body.appendChild(t); t.select();
      var ok = false;
      try { ok = document.execCommand('copy'); } catch (e) { ok = false; }
      t.remove();
      if (!ok) throw new Error('copy');
    });
  }
  var mdb = $('mdbtn');
  if (mdb) mdb.addEventListener('click', function () {
    var text = '## ' + T.report + '\n\n| | |\n| --- | ---: |\n' +
      rows().map(function (x) { return '| ' + x[0] + ' | ' + x[1] + ' |'; }).join('\n') + '\n\n' + T.note + link() + '\n';
    copyText(text).then(function () { mdb.textContent = T.copied; }, function () { mdb.textContent = T.failed; })
      .then(function () { setTimeout(function () { mdb.textContent = T.md; }, 1800); });
  });
  var csvb = $('csvbtn');
  if (csvb) csvb.addEventListener('click', function () {
    var text = rows().map(function (x) { return '"' + x[0].replace(/"/g, '""') + '"' + T.sep + x[1]; }).join('\r\n') + '\r\n';
    var url = URL.createObjectURL(new Blob(['\ufeff' + text], { type: 'text/csv;charset=utf-8' }));
    var a = document.createElement('a');
    a.href = url; a.download = T.file;
    document.body.appendChild(a); a.click(); a.remove();
    setTimeout(function () { URL.revokeObjectURL(url); }, 1000);
  });

  $('copylink').addEventListener('click', function () {
    var b = $('copylink');
    copyText(link()).then(function () { b.textContent = T.copied; }, function () { b.textContent = T.failed; })
      .then(function () { setTimeout(function () { b.textContent = T.copy; }, 1800); });
  });
  if (navigator.share) {
    var sb = $('sharebtn');
    sb.hidden = false;
    sb.addEventListener('click', function () {
      var r = calc();
      navigator.share({ title: T.shareTitle, text: T.share(fmt(r.now), fmt(r.after)), url: link() }).catch(function () { /* cancelled */ });
    });
  }
  calc();
  // In a frame, tell the page around it how tall this view is, so it can set the height of the iframe
  // (the snippet on the calculator page listens for it). Only a number leaves the frame.
  if (q.get('embed') === '1' && window.parent !== window) {
    var tell = function () {
      try { window.parent.postMessage({ deploycenterCalculatorHeight: Math.ceil(document.documentElement.scrollHeight) }, '*'); } catch (e) { /* no parent to tell */ }
    };
    tell();
    if (window.ResizeObserver) new ResizeObserver(tell).observe(document.documentElement);
    else window.addEventListener('resize', tell);
  }
})();
