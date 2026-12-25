# Browser errors in the runtime log

Three files that make a Next.js site (15.3 or later, App Router) report what crashed in a visitor's browser. The error goes to the site's own server and from there into its runtime log, where `deploys live-errors` finds it. No other service, no cookie, no storage.

1. `browser-errors.ts` to `src/lib/browser-errors.ts`
2. `instrumentation-client.ts` to `src/instrumentation-client.ts`
3. `route.ts` to `src/app/api/client-error/route.ts`; if a middleware asks for a login, let `/api/client-error` through
4. In `error.tsx` and `global-error.tsx`: `useEffect(() => reportBrowserError(error), [error])`

Anyone can send text to this route. Treat it as such: `deploys live-errors` shows it, but gives it to Claude only when it is a message of the JavaScript engine itself. An error message can hold what a visitor typed, and the runtime log keeps it for as long as your platform keeps logs: mention it in your privacy notice if your site handles personal data.
