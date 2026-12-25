// What crashed in a visitor's browser, sent to the site's own server (route.ts), which writes it to the runtime log.
// `deploys live-errors` reads it there. No cookie, no storage, no query string, nothing about the visitor.
const ENDPOINT = "/api/client-error";
const MAX_PER_PAGE = 5;
const sent = new Set<string>();

/** Call it in error.tsx and global-error.tsx too: React does not pass what an error boundary caught to window. */
export function reportBrowserError(error: unknown): void {
  try {
    if (typeof window === "undefined") return;
    const e = error instanceof Error ? error : new Error(typeof error === "string" ? error : "not an Error");
    // Browser extensions throw on every site; that is not this site's bug.
    if (/(chrome|moz|safari-web)-extension:/.test(e.stack ?? "")) return;
    const key = `${e.name}|${e.message}`;
    if (sent.has(key) || sent.size >= MAX_PER_PAGE) return;
    sent.add(key);
    const body = JSON.stringify({
      name: e.name,
      message: e.message.slice(0, 300),
      route: location.pathname,
      stack: (e.stack ?? "").split("\n").filter((l) => /^\s*at |@/.test(l)).slice(0, 8).map((l) => l.trim().replace(location.origin, "").slice(0, 200)),
    });
    void fetch(ENDPOINT, { method: "POST", body, keepalive: true, headers: { "content-type": "application/json" } }).catch(() => {});
  } catch {
    // Reporting an error must never cause one.
  }
}

export function watchBrowserErrors(): void {
  // Without an error object it is "Script error." of a foreign script: nothing to find here.
  window.addEventListener("error", (ev) => { if (ev.error) reportBrowserError(ev.error); });
  window.addEventListener("unhandledrejection", (ev) => reportBrowserError(ev.reason));
}
