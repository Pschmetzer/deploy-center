// lib/verify-console.mjs — `deploys verify --console`: opens one page in a browser without a window and prints what its
// console calls an error, as {"errors": [...]}. Called by lib/verify-page.sh.
//
//   node verify-console.mjs <folder with playwright-core> <url>
//
// Nothing on the site is changed: every request that is not GET, HEAD or OPTIONS is stopped in the browser, and so is every
// call to an analytics service. It signs in nowhere. An error that follows a stopped request is not counted.
import { createRequire } from "node:module";

const [, , pwDir, url] = process.argv;
const { chromium } = createRequire(pwDir + "/package.json")("playwright-core");
const ANALYTICS = /(google-analytics|googletagmanager|doubleclick|googleadservices|facebook\.(com|net)|clarity\.ms|hotjar|tiktok|pinterest|posthog|plausible|matomo|sentry\.io|\/_vercel\/(insights|speed-insights))/i;

// One message as it is kept and compared: without queries, addresses, keys and numbers, so the same error stays the same
// and nothing private is stored.
const shape = (s) => String(s ?? "").split("\n")[0]
  .replace(/(https?:\/\/[^\s?#'")]+)[?#][^\s'")]*/g, "$1")
  .replace(/[^\s@'"]+@[^\s@'"]+\.[a-z]{2,}/gi, "<mail>")
  .replace(/[A-Za-z0-9_-]{24,}/g, "…")
  .replace(/\d+/g, "N")
  .replace(/[\u0000-\u001f\u007f-\u009f]/g, " ")
  .trim().slice(0, 200);

const found = new Set();
let stopped = false;
const add = (text) => {
  if (/ERR_BLOCKED_BY_CLIENT|blockedbyclient/i.test(text) || (stopped && /Failed to fetch|NetworkError|Load failed/i.test(text))) return;
  const s = shape(text);
  if (s && found.size < 50) found.add(s);
};

const browser = await chromium.launch(process.env.CHROME_PATH ? { executablePath: process.env.CHROME_PATH } : { channel: "chrome" });
try {
  const page = await browser.newPage({ serviceWorkers: "block" });
  await page.route("**/*", (route) => {
    const r = route.request();
    if (["GET", "HEAD", "OPTIONS"].includes(r.method()) && !ANALYTICS.test(r.url())) return route.continue();
    stopped = true;
    return route.abort("blockedbyclient");
  });
  page.on("pageerror", (e) => add(`${e.name}: ${e.message}`));
  page.on("console", (m) => { if (m.type() === "error") add(m.text()); });
  page.on("dialog", (d) => { d.dismiss().catch(() => {}); });
  const response = await page.goto(url, { waitUntil: "load", timeout: 45000 });
  if (!response || !response.ok()) throw new Error(`the page answered ${response ? response.status() : "nothing"}`);
  await page.waitForLoadState("networkidle", { timeout: 6000 }).catch(() => {});
  await page.waitForTimeout(1000);
  process.stdout.write(JSON.stringify({ errors: [...found].sort() }) + "\n");
} finally {
  await browser.close().catch(() => {});
}
