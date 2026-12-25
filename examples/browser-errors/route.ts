// app/api/client-error/route.ts: takes a browser error and writes one line to the runtime log. It stores nothing.
export const runtime = "nodejs";

const MAX_BYTES = 4096;
const PER_MINUTE = 30; // per server instance: a flood must not fill the log
let windowStart = 0;
let used = 0;

// Letters of every language stay; control characters go, so nobody can write a second log line.
const text = (v: unknown, max: number): string => (typeof v === "string" ? v.replace(/[\u0000-\u001f\u007f\u2028\u2029]+/g, " ").slice(0, max) : "");

export async function POST(request: Request): Promise<Response> {
  const done = new Response(null, { status: 204 });
  // Only the site's own pages; other sites and simple scripts are turned away without a word.
  const site = request.headers.get("sec-fetch-site");
  if (site !== null && site !== "same-origin") return done;
  if (Number(request.headers.get("content-length") ?? "0") > MAX_BYTES) return done;
  const now = Date.now();
  if (now - windowStart > 60_000) { windowStart = now; used = 0; }
  if (++used > PER_MINUTE) return done;
  try {
    const raw = await request.text();
    if (raw.length > MAX_BYTES) return done;
    const b: unknown = JSON.parse(raw);
    if (typeof b !== "object" || b === null) return done;
    const { name, message, route, stack } = b as Record<string, unknown>;
    if (!text(message, 300)) return done;
    console.error("[browser-error] " + JSON.stringify({
      name: text(name, 60),
      message: text(message, 300),
      route: text(route, 200).split("?")[0],
      stack: Array.isArray(stack) ? stack.slice(0, 8).map((l) => text(l, 200)) : [],
    }));
  } catch {
    // Not JSON: not from our page.
  }
  return done;
}
