# Test logins: a test account for a repo in a few lines

Deploy Center can make a test account for each of your projects and keep its password in the keychain, so nobody has to sign in
by hand to test. The repo only has to say **how** an account is made: one small file. This page is meant to be copied.

## The short way

```bash
deploys logins test suggest shop      # looks at the local checkout only; runs nothing, reads no .env
deploys logins test init shop         # writes .deploy-center/test-login.json into the checkout (no commit, never over a file)
deploys logins test approve shop      # you read the exact command once and confirm that text
deploys logins test create shop       # user name + random password; the password goes into the keychain only
```

`deploys logins test list` shows where every project stands: `ready`, `missing`, `needs-approval`, `no-description` (the repo does not
say how yet) or `no-login` (there is no sign-in in the repo, for example a plain website: nothing to make, and it does not count as open).
Projects deployed from one repo share its account (`shared`). In `~/.config/deploys/test-logins-config.json`, `{"shop-ui": {"sameAs": "shop"}}`
shares an account across repos, and `{"flyer": {"login": false}}` says a project has no sign-in.
In the app, the window Logins has the section "Test accounts" with the same, and "Suggestion …" for a project that does not say how.

## The file

`.deploy-center/test-login.json` in the repo, a few lines:

```json
{"command": "npm run seed:test-user", "url": "http://localhost:3000", "passwordEnv": "TEST_USER_PASSWORD"}
```

- `command`: runs in the checkout (`bash -c`), on your Mac, **only after you confirmed exactly this text** with `approve`. A change asks again.
- `url`: a test address: `localhost`, `127.0.0.1`, `*.localhost`, `*.test`, or a name with `staging`, `dev`, `test`, `qa`, `sandbox`
  or `preview` as a part of its own. A production address is refused.
- `user` (optional): the user name; it must contain `test`. Default: `dctest-<project>`.
- `passwordEnv` (optional): the name of a variable that also gets the password, in that one process only.

What your command gets: the **password as the first line on stdin**, the user name in `DEPLOY_CENTER_TEST_USER`, the address in
`DEPLOY_CENTER_TEST_URL`. It must make that user (or set that password if the user exists) and exit 0. It must not print the password.
Make it idempotent, and point it at your **local or staging database**, never at production.

## Examples

### Node: any script in `package.json`

Name it `seed:test-user` and `suggest` finds it (also `seed:test`, `create-user`, `db:seed`, `seed`). The pattern for every ORM is
the same: read the password from stdin, the name from the environment.

```ts
// scripts/seed-test-user.ts
import { createInterface } from "node:readline/promises";
const password = (await createInterface({ input: process.stdin }).question("")).trim();
const email = process.env.DEPLOY_CENTER_TEST_USER!;
// ... create or update the user with `email` and a hash of `password` (below)
```

**Prisma** (`prisma/schema.prisma` has a `User`):

```ts
import { PrismaClient } from "@prisma/client";
import { hash } from "bcryptjs";
const db = new PrismaClient();
const passwordHash = await hash(password, 10);
await db.user.upsert({ where: { email }, update: { passwordHash }, create: { email, passwordHash } });
await db.$disconnect();
```

With `"prisma": {"seed": "tsx prisma/seed.ts"}` in `package.json` the command can be `npx prisma db seed` (the seed reads stdin the same way).

**Drizzle:**

```ts
import { drizzle } from "drizzle-orm/node-postgres";
import { users } from "./schema";
const db = drizzle(process.env.DATABASE_URL!);   // your local database, set in your own shell
await db.insert(users).values({ email, passwordHash: await hash(password, 10) })
  .onConflictDoUpdate({ target: users.email, set: { passwordHash: await hash(password, 10) } });
```

**Supabase (local):** make the user through the local auth API with the local service key (`supabase status`), never with a hosted
project's key, and never run `supabase db reset` for this.

```ts
import { createClient } from "@supabase/supabase-js";
const admin = createClient("http://127.0.0.1:54321", process.env.SUPABASE_SERVICE_ROLE_KEY!);   // the local key, from your shell
const { error } = await admin.auth.admin.createUser({ email, password, email_confirm: true });
if (error && !/already/i.test(error.message)) throw error;
```

### Django

```json
{"command": "python manage.py shell -c 'import os,sys; from django.contrib.auth import get_user_model; U=get_user_model(); f=U.USERNAME_FIELD; u,_=U.objects.get_or_create(**{f: os.environ[\"DEPLOY_CENTER_TEST_USER\"]}); u.set_password(sys.stdin.readline().strip()); u.save()'", "url": "http://localhost:8000"}
```

Start the virtualenv first, or change `python`. If `USERNAME_FIELD` is an email, add `"user": "dctest-shop@example.test"`.

### Laravel

```json
{"command": "php artisan tinker --execute='$p = trim(fgets(STDIN)); \\App\\Models\\User::updateOrCreate([\"email\" => getenv(\"DEPLOY_CENTER_TEST_USER\")], [\"name\" => \"Test\", \"password\" => bcrypt($p)]);'", "url": "http://localhost:8000", "user": "dctest-shop@example.test"}
```

### Rails

```json
{"command": "bin/rails runner 'u = User.find_or_initialize_by(email: ENV[\"DEPLOY_CENTER_TEST_USER\"]); u.password = STDIN.gets.to_s.strip; u.save!'", "url": "http://localhost:3000", "user": "dctest-shop@example.test"}
```

Works with Devise or `has_secure_password`.

### A plain website

No login page, no auth package, no user model, no seed script: `suggest` says "no sign-in found", the state is `no-login`, and
there is nothing to do.

## What stays under your control

- A command runs only after you confirmed its exact text, address and user name, and again after any change. `init` never starts it.
- The password is made at random, goes into the keychain and to your command's stdin, and nowhere else: not on a command line, not
  into a log, the journal or a file. `suggest` never opens a `.env`.
- A login that exists already for that host and user is never overwritten or taken.
- In the app, "Use for sign-in …" can copy a ready account into the built-in browser (https test addresses, and http on `localhost`,
  `127.0.0.1`, `*.localhost` and `*.test`). The automatic sign-in stays off until you tick it.

More: [CLI.md](CLI.md#test-logins), [SECURITY-MODEL.md](SECURITY-MODEL.md).
