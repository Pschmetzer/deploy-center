// lib/site-walk.mjs — walks one live site like a visitor: opens its pages on a desktop and a phone screen, clicks what can be
// clicked and looks at what comes back. Called by lib/x-site-walk.sh, one JSON object on stdout. See docs/LIVE-ERRORS.md.
//
//   node site-walk.mjs <playwright-core folder> <url> <pages> <seen.json>
//
// It must never change anything on a live site: every request that is not GET, HEAD or OPTIONS is stopped in the browser
// (no order, no form, no message), so is every call to an analytics service, and buttons that say buy, send, delete or
// log out are not pressed at all. It signs in nowhere. An error that follows a stopped request is not counted.
import { createRequire } from "node:module";
import { readFileSync } from "node:fs";

const [, , pwDir, startUrl, maxArg, seenFile] = process.argv;
const { chromium } = createRequire(pwDir + "/package.json")("playwright-core");
const MAX_PAGES = Number(maxArg) || 40;
const MAX_CLICKS = 40;
const DEADLINE = Date.now() + Number(process.env.SITE_WALK_SECONDS || 900) * 1000;
const VIEWS = [{ name: "desktop", width: 1440, height: 900 }, { name: "phone", width: 390, height: 844, isMobile: true, hasTouch: true, deviceScaleFactor: 2 }];
const ANALYTICS = /(google-analytics|googletagmanager|doubleclick|googleadservices|facebook\.(com|net)|clarity\.ms|hotjar|tiktok|pinterest|posthog|plausible|matomo|sentry\.io|\/_vercel\/(insights|speed-insights)|\/client-error|\/vitals)/i;
const HANDS_OFF = /(kauf|buy|pay|bezahl|checkout|zur kasse|bestell|order now|absend|send|senden|submit|lösch|delete|remove|entfern|log ?out|sign ?out|abmeld|logout|unsubscribe|abbestell|kündig|cancel subscription|download|herunterlad|print|drucken|whatsapp|anrufen|call)/i;
const REFUSE = /^(alle(s)? )?(ablehnen|nur (notwendige|erforderliche|essenzielle).*|notwendige.*|reject( all)?|decline|only necessary.*|necessary only|deny|refuse)$/i;
const FILE = /\.(pdf|zip|jpe?g|png|webp|avif|svg|gif|mp4|xml|txt|json|ics|vcf|csv|docx?|xlsx?|md)$/i;

const found = new Map(); // key -> issue
const add = (kind, title, route, view, sure = true) => {
  const key = `${kind}|${title}`;
  const e = found.get(key) ?? { kind, title, where: [], views: [], sure, n: 0 };
  e.n += 1;
  if (!e.where.includes(route) && e.where.length < 5) e.where.push(route);
  if (!e.views.includes(view)) e.views.push(view);
  found.set(key, e);
};
const tidy = (s, n = 80) => String(s ?? "").replace(/[^\p{L}\p{N} .,:;#()\[\]_/=&?!%+*'"-]+/gu, " ").replace(/\s+/g, " ").trim().slice(0, n);

const browser = await chromium.launch({ channel: "chrome", headless: true });
const out = { url: startUrl, pages: [], clicks: 0, issues: [], note: null };
const finish = async () => {
  out.issues = [...found.values()];
  process.stdout.write(JSON.stringify(out) + "\n");
  await browser.close().catch(() => {});
  process.exit(0);
};

// Pages seen longest ago come first, so a big site is walked completely over several days. Of pages that look alike
// (/guide/a, /guide/b …) three a day are enough: they share their template.
const seen = (() => { try { return JSON.parse(readFileSync(seenFile, "utf8")); } catch { return {}; } })();
const family = (p) => p.replace(/^\/[a-z]{2}(-[a-z]{2})?(?=\/|$)/i, "").split("/").slice(0, -1).join("/") || "/";

async function context(view) {
  const c = await browser.newContext({ viewport: { width: view.width, height: view.height }, isMobile: !!view.isMobile, hasTouch: !!view.hasTouch, deviceScaleFactor: view.deviceScaleFactor ?? 1, locale: "de-DE", serviceWorkers: "block", acceptDownloads: false });
  c.setDefaultTimeout(8000);
  await c.route("**/*", (r) => {
    const q = r.request();
    if (ANALYTICS.test(q.url())) return r.abort("blockedbyclient");
    if (!["GET", "HEAD", "OPTIONS"].includes(q.method())) { const p = q.frame()?.page?.(); if (p) p.__stopped = Date.now(); return r.abort("blockedbyclient"); }
    return r.continue();
  });
  // Counts every change, to tell a dead button from one that did something.
  await c.addInitScript(() => {
    window.__walk = 0;
    const start = () => new MutationObserver((m) => { window.__walk += m.length; }).observe(document, { subtree: true, childList: true, attributes: true, characterData: true });
    start();
    for (const n of ["scroll", "toggle", "play", "pause", "volumechange", "input", "change", "focusin"]) document.addEventListener(n, () => { window.__walk += 1; }, true);
  });
  return c;
}

// What a page looks like: checks that need no click. Runs in the page.
const LOOK = () => {
  const vw = document.documentElement.clientWidth;
  const shown = (el) => { const s = getComputedStyle(el), r = el.getBoundingClientRect(); return s.visibility !== "hidden" && s.display !== "none" && Number(s.opacity) > 0.05 && r.width > 0 && r.height > 0; };
  const name = (el) => el.tagName.toLowerCase() + (el.id ? "#" + el.id : "") + (typeof el.className === "string" && el.className ? "." + el.className.trim().split(/\s+/).slice(0, 3).join(".") : "");
  const res = { wide: null, images: [], words: [], empty: false, nameless: [], links: [] };
  const root = document.scrollingElement;
  window.scrollTo(200, window.scrollY);
  if (window.scrollX > 2 && root.scrollWidth > vw + 2) {
    const el = [...document.body.querySelectorAll("*")].filter((e) => shown(e) && e.getBoundingClientRect().right + window.scrollX > vw + 2 && getComputedStyle(e).position !== "fixed")
      .sort((a, b) => b.getBoundingClientRect().right - a.getBoundingClientRect().right)[0];
    res.wide = { by: root.scrollWidth - vw, el: el ? name(el) : "?" };
  }
  window.scrollTo(0, 0);
  for (const i of document.images) if (i.complete && i.naturalWidth === 0 && (i.currentSrc || i.src) && !/^data:/.test(i.currentSrc || i.src) && shown(i)) res.images.push(i.currentSrc || i.src);
  const text = document.body.innerText;
  const w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
  while (w.nextNode() && res.words.length < 5) {
    const t = w.currentNode.data.trim(), p = w.currentNode.parentElement;
    if (p && !p.closest("script,style,noscript,code,pre,template") && /(^|[\s:(])(undefined|NaN|\[object Object\])($|[\s.,)€%])/.test(t) && shown(p)) res.words.push(name(p));
  }
  res.empty = text.trim().length < 3 && document.images.length === 0 && !document.querySelector("canvas,video,iframe,svg,button,input");
  res.crash = /Application error: a (client|server)-side exception|Internal Server Error|This page could not be loaded|Unhandled Runtime Error/.test(text.slice(0, 3000));
  for (const e of document.querySelectorAll("a[href],button")) if (shown(e) && !(e.textContent || "").trim() && !e.getAttribute("aria-label") && !e.getAttribute("aria-labelledby") && !e.title && !e.querySelector("img[alt]:not([alt='']),svg title,[aria-label]") && !e.closest("[aria-hidden=true]")) res.nameless.push(name(e));
  res.links = [...document.querySelectorAll("a[href]")].map((a) => a.href);
  return res;
};
const TARGETS = "button, [role=button], [role=tab], [role=menuitem], [role=switch], summary, [aria-haspopup], a[href^='#'], a:not([href])[onclick]";
const WINDOWS = "[role=dialog], [role=alertdialog], dialog[open], [aria-modal=true]";

function listen(page, state) {
  page.on("pageerror", (e) => state.errors.push({ t: Date.now(), text: `${e.name}: ${e.message}` }));
  page.on("console", (m) => { if (m.type() === "error" && /Hydration|hydrat|Minified React error|did not match/i.test(m.text())) state.errors.push({ t: Date.now(), text: m.text().split("\n")[0], own: true }); });
  page.on("response", (r) => {
    state.requests += 1;
    if (r.status() >= 400 && r.request().resourceType() !== "document" && new URL(r.url()).origin === state.origin) state.bad.push({ status: r.status(), path: new URL(r.url()).pathname, type: r.request().resourceType() });
  });
  page.on("dialog", (d) => { state.requests += 1; d.dismiss().catch(() => {}); });
  page.on("popup", (p) => { state.requests += 1; p.close().catch(() => {}); });
}
function harvest(page, state, route, view, after) {
  // A request this walk stopped makes the page complain: that is ours, not the site's.
  const ours = page.__stopped && Date.now() - page.__stopped < 15000;
  for (const e of state.errors.splice(0)) if (!ours && !/extension:|ResizeObserver loop|Transition was (aborted|skipped)|AbortError|blockedbyclient|Failed to fetch|Load failed|NetworkError/i.test(e.text)) add("crash", tidy(e.text, 160) + (after ? ` after a click on "${after}"` : ""), route, view, false);
  // 401 and 403 are doors, not bugs: this visitor is not signed in.
  for (const b of state.bad.splice(0)) if (![401, 403, 429].includes(b.status) && !ours) add(b.type === "image" ? "image" : "request", `${b.status} for ${tidy(b.path.replace(/[0-9a-f]{12,}/gi, ":id"), 120)} (${b.type})`, route, view);
}

async function open(page, url) {
  const r = await page.goto(url, { waitUntil: "domcontentloaded", timeout: 60000 });
  await page.waitForLoadState("networkidle", { timeout: 6000 }).catch(() => {});
  return r;
}
async function refuseCookies(page) {
  const b = page.getByRole("button", { name: REFUSE }).first();
  if (await b.isVisible().catch(() => false)) { await b.click({ timeout: 2000 }).catch(() => {}); await page.waitForTimeout(400); }
}
const windowProblem = () => {
  const vw = innerWidth, vh = innerHeight;
  for (const d of document.querySelectorAll("[role=dialog], [role=alertdialog], dialog[open], [aria-modal=true]")) {
    const s = getComputedStyle(d); if (s.display === "none" || s.visibility === "hidden" || Number(s.opacity) < 0.05) continue;
    // A full-screen wrapper is fine; the box in it counts.
    const r = d.getBoundingClientRect(); if (r.width < 2 || r.height < 2) continue;
    let scrolls = false; for (let p = d; p; p = p.parentElement) { const o = getComputedStyle(p).overflowY; if ((o === "auto" || o === "scroll") && p !== document.documentElement && p !== document.body) scrolls = true; }
    if (!scrolls) scrolls = [...d.querySelectorAll("*")].some((x) => /auto|scroll/.test(getComputedStyle(x).overflowY) && x.scrollHeight > x.clientHeight);
    if (r.right < 1 || r.left > vw - 1 || r.bottom < 1 || r.top > vh - 1) continue; // parked off screen, not open
    if (r.left < -2 || r.right > vw + 2) return "is wider than the screen";
    if ((r.top < -2 || r.bottom > vh + 2) && !scrolls) return "is cut off and does not scroll";
    if (!(d.innerText || "").trim() && !d.querySelector("img,video,iframe,canvas,input,svg")) return "is empty";
  }
  return null;
};

async function clickAll(page, state, url, route, view, done) {
  const n = Math.min(await page.locator(TARGETS).count(), 200);
  let clicks = 0;
  for (let i = 0; i < n && clicks < MAX_CLICKS && Date.now() < DEADLINE; i++) {
    const el = page.locator(TARGETS).nth(i);
    const info = await el.evaluate((e) => {
      const r = e.getBoundingClientRect(), s = getComputedStyle(e);
      return { text: (e.getAttribute("aria-label") || e.innerText || e.title || "").trim().replace(/\s+/g, " ").slice(0, 60), tag: e.tagName.toLowerCase(), cls: String(e.className?.baseVal ?? e.className ?? "").split(/\s+/).slice(0, 3).join("."),
        ok: r.width > 1 && r.height > 1 && s.visibility !== "hidden" && s.pointerEvents !== "none" && !e.closest("[inert],[aria-hidden=true]"), off: e.disabled || e.getAttribute("aria-disabled") === "true",
        submit: e.tagName === "BUTTON" && !!e.form && e.type === "submit", on: e.getAttribute("aria-selected") === "true" || e.getAttribute("aria-current") !== null || e.getAttribute("aria-pressed") === "true" || e.getAttribute("aria-checked") === "true", href: e.getAttribute("href") };
    }, null, { timeout: 2000 }).catch(() => null);
    if (!info || !info.ok || info.off || info.submit || HANDS_OFF.test(info.text)) continue;
    if (!(await el.isVisible().catch(() => false))) continue;
    // The menu button in the header is the same on every page: once is enough.
    const sig = `${info.tag}|${info.cls}|${info.text}`;
    if (done.has(sig)) continue;
    done.add(sig);
    const label = tidy(info.text, 50) || `${info.tag}.${tidy(info.cls, 50)}`;
    clicks += 1; out.clicks += 1;
    const before = { url: page.url(), m: await page.evaluate(() => window.__walk).catch(() => 0), r: state.requests, stopped: page.__stopped ?? 0 };
    let err = await el.click({ timeout: 3000 }).then(() => null, (e) => e);
    if (err && /intercepts pointer events/.test(String(err.message))) {
      // Something an earlier click opened may lie on top. On a fresh page nothing does.
      await open(page, url).catch(() => {}); await refuseCookies(page); state.errors.length = 0; state.bad.length = 0;
      err = await el.click({ timeout: 4000 }).then(() => null, (e) => e);
    }
    if (err) {
      // Who lies on top, with the element in the middle of the screen (away from sticky bars)? A link to a place on the page is
      // left out: "skip to content" is hidden until the keyboard reaches it.
      const top = /intercepts pointer events/.test(String(err.message)) && !info.href?.startsWith("#") ? await el.evaluate(async (e) => {
        e.scrollIntoView({ block: "center" }); await new Promise((f) => setTimeout(f, 250));
        const b = e.getBoundingClientRect(), C = "a,button,label,[role=button]";
        // Partly covered is still clickable: cards that overlap like a fan are meant that way.
        for (const [x, y] of [[0.1, 0.1], [0.9, 0.1], [0.1, 0.9], [0.9, 0.9], [0.5, 0.1], [0.5, 0.9], [0.1, 0.5], [0.9, 0.5]]) { const p = document.elementFromPoint(b.left + b.width * x, b.top + b.height * y); if (p && e.contains(p)) return null; }
        const t = document.elementFromPoint(b.left + b.width / 2, b.top + b.height / 2);
        if (!t || e.contains(t) || t.contains(e) || t.closest("label")?.contains(e) || t.closest("label")?.control === e) return null;
        return { by: (t.closest(C) ?? t).outerHTML.split(">")[0], control: !!t.closest(C) };
      }, null, { timeout: 3000 }).catch(() => null) : null;
      // Covered by another button (a start screen, a card that is one big link) may be meant that way.
      if (top) add("click", `"${label}" cannot be clicked: covered by ${tidy(top.by.replace("<", ""), 70)}`, route, view, !top.control);
      harvest(page, state, route, view, label);
      await page.keyboard.press("Escape").catch(() => {});
      continue;
    }
    await page.waitForTimeout(450);
    harvest(page, state, route, view, label);
    if (page.url().split("#")[0] !== before.url.split("#")[0]) { await open(page, url).catch(() => {}); await refuseCookies(page); state.errors.length = 0; state.bad.length = 0; continue; }
    const m = await page.evaluate(() => window.__walk).catch(() => -1);
    if (m === before.m && state.requests === before.r && (page.__stopped ?? 0) === before.stopped && !info.on) {
      if (info.href && info.href.length > 1 && !(await page.evaluate((h) => { try { return !!document.getElementById(decodeURIComponent(h.slice(1))) || !!document.getElementsByName(h.slice(1)).length; } catch { return true; } }, info.href).catch(() => true))) add("dead", `the link "${label}" points to ${tidy(info.href, 40)}, which is not on the page`, route, view);
      else if (!info.href) add("dead", `"${label}" does nothing when clicked`, route, view, false);
    }
    const w = await page.evaluate(windowProblem).catch(() => null);
    if (w) add("window", `the window opened by "${label}" ${w}`, route, view);
    if (await page.locator(WINDOWS).filter({ visible: true }).count().catch(() => 0)) {
      await page.keyboard.press("Escape").catch(() => {});
      await page.waitForTimeout(350);
      if (await page.locator(WINDOWS).filter({ visible: true }).count().catch(() => 0)) { await open(page, url).catch(() => {}); await refuseCookies(page); state.errors.length = 0; state.bad.length = 0; }
    }
  }
}

let origin, queue = [], known = new Set();
const norm = (h) => { try { const u = new URL(h); return u.origin === origin && !FILE.test(u.pathname) && !/\/(api|logout|signout|abmelden)(\/|$)/i.test(u.pathname) ? u.pathname.replace(/(.)\/$/, "$1") : null; } catch { return null; } };
const learn = (hrefs) => { for (const h of hrefs) { const p = norm(h); if (p && !known.has(p)) { known.add(p); queue.push(p); } } };

try {
  const c0 = await context(VIEWS[0]), p0 = await c0.newPage();
  let r0 = await open(p0, startUrl);
  // A free server that sleeps answers 502 or 503 while it starts.
  for (let i = 0; i < 6 && r0 && [502, 503, 504].includes(r0.status()); i++) { await p0.waitForTimeout(15000); r0 = await open(p0, startUrl); }
  origin = new URL(p0.url()).origin;
  if (new URL(origin).hostname === "vercel.com") { out.note = "no access (behind the Vercel login)"; await finish(); }
  // An API has no start page; that is no fault.
  if (r0?.status() === 404) { out.note = "no start page (404)"; await finish(); }
  if (!r0 || r0.status() >= 400) { if (r0 && ![401, 403, 429].includes(r0.status())) add("page", `the start page answers ${r0.status()}`, "/", "desktop"); else out.note = `no access (${r0?.status() ?? "no answer"})`; await finish(); }
  if (!/html/.test(r0.headers()["content-type"] ?? "")) { out.note = "no web page"; await finish(); }
  learn([p0.url(), ...(await p0.evaluate(() => [...document.querySelectorAll("a[href]")].map((a) => a.href)))]);
  const maps = [origin + "/sitemap.xml"];
  for (let i = 0; i < maps.length && i < 8; i++) {
    const x = await c0.request.get(maps[i], { timeout: 15000 }).then((r) => (r.ok() ? r.text() : "")).catch(() => "");
    const locs = [...x.matchAll(/<loc>\s*([^<\s]+)\s*<\/loc>/g)].map((m) => m[1].replace(/&amp;/g, "&"));
    if (/<sitemapindex/.test(x)) maps.push(...locs.filter((l) => l.startsWith(origin))); else learn(locs);
  }
  await c0.close();

  const ctx = await Promise.all(VIEWS.map(context)), done = VIEWS.map(() => new Set()), perFamily = new Map();
  const next = () => {
    queue.sort((a, b) => (a === "/" ? -1 : b === "/" ? 1 : (seen[a] ?? 0) - (seen[b] ?? 0) || a.split("/").length - b.split("/").length));
    for (let i = 0; i < queue.length; i++) { const f = family(queue[i]), n = perFamily.get(f) ?? 0; if (f === "/" || n < 3) { perFamily.set(f, n + 1); return queue.splice(i, 1)[0]; } }
    return null;
  };
  let route;
  while (out.pages.length < MAX_PAGES && Date.now() < DEADLINE && (route = next())) {
    out.pages.push(route);
    // Both screens at once: they do not share a page.
    await Promise.all(VIEWS.map(async (view, v) => {
      const page = await ctx[v].newPage(), state = { errors: [], bad: [], requests: 0, origin };
      listen(page, state);
      try {
        const url = origin + route, r = await open(page, url);
        const status = r?.status() ?? 0;
        if (status === 429) return;
        if (status >= 400 && ![401, 403].includes(status)) { add("page", `a page of the site answers ${status}: ${tidy(route, 100)}`, route, view.name); return; }
        await refuseCookies(page);
        // Lazy pictures load when they come into view.
        await page.evaluate(async () => { for (let y = 0; y < Math.min(document.body.scrollHeight, 15000); y += innerHeight) { scrollTo(0, y); await new Promise((f) => setTimeout(f, 90)); } scrollTo(0, 0); }).catch(() => {});
        await page.waitForLoadState("networkidle", { timeout: 4000 }).catch(() => {});
        const look = await page.evaluate(LOOK);
        harvest(page, state, route, view.name, null);
        if (look.crash) add("page", "the page shows an error message instead of its content", route, view.name);
        // An app that draws itself in the browser gets more time before it counts as empty.
        if (look.empty) { await page.waitForTimeout(8000); look.empty = (await page.evaluate(LOOK).catch(() => look)).empty; }
        if (look.empty) add("page", "the page is empty", route, view.name);
        if (look.wide) add("layout", `the page is wider than the ${view.name} screen because of ${tidy(look.wide.el, 90)}`, route, view.name);
        // Only what is really gone: a host that turns fast readers away (403, 429) or a slow picture is no broken picture.
        const gone = [];
        for (const i of [...new Set(look.images)].slice(0, 12)) { const s = await ctx[v].request.get(i, { timeout: 15000 }).then((x) => (x.ok() && !/^image\//.test(x.headers()["content-type"] ?? "") ? 415 : x.status())).catch(() => 0); if (s >= 400 && ![401, 403, 429].includes(s)) gone.push(i); }
        for (const i of gone.map((u) => new URL(u)).map((u) => (/_next\/image/.test(u.pathname) ? u.searchParams.get("url") ?? u.pathname : u.pathname))) add("image", `the picture ${tidy(i.replace(/[0-9a-f]{12,}/gi, ":id"), 120)} does not load`, route, view.name);
        for (const w of look.words) add("text", `"undefined", "NaN" or "[object Object]" is shown in ${tidy(w, 80)}`, route, view.name);
        for (const w of new Set(look.nameless)) add("name", `a button or link without a name: ${tidy(w, 90)}`, route, view.name, false);
        if (v === 0) learn(look.links);
        await clickAll(page, state, url, route, view.name, done[v]);
      } catch (e) {
        if (/Timeout/.test(String(e))) add("page", "the page does not finish loading within a minute", route, view.name, false);
      } finally { await page.close().catch(() => {}); }
    }));
  }
  out.known = known.size;
} catch (e) { out.note = tidy(String(e.message ?? e).split("\n")[0], 200); }
await finish();
