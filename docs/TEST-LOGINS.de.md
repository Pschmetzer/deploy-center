# Test-Logins: ein Testkonto für ein Repo in wenigen Zeilen

Die deutsche Fassung von [TEST-LOGINS.md](TEST-LOGINS.md). Verlinkte Seiten ohne eigene deutsche Fassung sind englisch.

Deploy Center kann für jedes deiner Projekte ein Testkonto anlegen und dessen Passwort im Schlüsselbund halten, damit sich zum
Testen niemand von Hand anmelden muss. Das Repo muss nur sagen, **wie** ein Konto entsteht: eine kleine Datei. Diese Seite ist zum Kopieren gedacht.

## Der kurze Weg

```bash
deploys logins test suggest shop      # schaut nur in den lokalen Checkout; führt nichts aus, liest keine .env
deploys logins test init shop         # schreibt .deploy-center/test-login.json in den Checkout (kein Commit, nie über eine Datei)
deploys logins test approve shop      # du liest den genauen Befehl einmal und bestätigst genau diesen Text
deploys logins test create shop       # Benutzername + zufälliges Passwort; das Passwort kommt nur in den Schlüsselbund
```

`deploys logins test list` zeigt, wo jedes Projekt steht: `ready`, `missing`, `needs-approval`, `no-description` (das Repo sagt
noch nicht, wie) oder `no-login` (im Repo gibt es keine Anmeldung, etwa bei einer reinen Website: nichts anzulegen, und es zählt nicht als offen).
Projekte aus demselben Repo teilen sich sein Konto (`shared`). In `~/.config/deploys/test-logins-config.json` teilt `{"shop-ui": {"sameAs": "shop"}}`
ein Konto über Repos hinweg, und `{"flyer": {"login": false}}` sagt, dass ein Projekt keine Anmeldung hat.
In der App zeigt das Fenster Anmeldungen im Abschnitt „Testkonten“ dasselbe, dazu „Vorschlag …“ für ein Projekt, das noch nicht sagt, wie.

## Die Datei

`.deploy-center/test-login.json` im Repo, wenige Zeilen:

```json
{"command": "npm run seed:test-user", "url": "http://localhost:3000", "passwordEnv": "TEST_USER_PASSWORD"}
```

- `command`: läuft im Checkout (`bash -c`), auf deinem Mac, **erst nachdem du genau diesen Text mit `approve` bestätigt hast**. Eine Änderung fragt neu.
- `url`: eine Testadresse: `localhost`, `127.0.0.1`, `*.localhost`, `*.test` oder ein Name mit `staging`, `dev`, `test`, `qa`,
  `sandbox` oder `preview` als eigenem Teil. Eine Produktionsadresse wird abgelehnt.
- `user` (optional): der Benutzername; er muss `test` enthalten. Standard: `dctest-<projekt>`.
- `passwordEnv` (optional): der Name einer Variablen, die das Passwort zusätzlich bekommt, nur in diesem einen Prozess.

Was dein Befehl bekommt: das **Passwort als erste Zeile auf stdin**, den Benutzernamen in `DEPLOY_CENTER_TEST_USER`, die Adresse in
`DEPLOY_CENTER_TEST_URL`. Er muss diesen Benutzer anlegen (oder sein Passwort setzen, wenn es ihn gibt) und mit 0 enden. Er darf das Passwort nicht ausgeben.
Mach ihn wiederholbar und richte ihn auf deine **lokale oder Staging-Datenbank**, nie auf Produktion.

## Beispiele

### Node: ein beliebiges Skript in `package.json`

Nenn es `seed:test-user`, dann findet `suggest` es (auch `seed:test`, `create-user`, `db:seed`, `seed`). Das Muster ist bei jedem ORM
dasselbe: das Passwort von stdin lesen, den Namen aus der Umgebung.

```ts
// scripts/seed-test-user.ts
import { createInterface } from "node:readline/promises";
const password = (await createInterface({ input: process.stdin }).question("")).trim();
const email = process.env.DEPLOY_CENTER_TEST_USER!;
// ... den Benutzer mit `email` und einem Hash von `password` anlegen oder ändern (unten)
```

**Prisma** (`prisma/schema.prisma` hat ein `User`):

```ts
import { PrismaClient } from "@prisma/client";
import { hash } from "bcryptjs";
const db = new PrismaClient();
const passwordHash = await hash(password, 10);
await db.user.upsert({ where: { email }, update: { passwordHash }, create: { email, passwordHash } });
await db.$disconnect();
```

Mit `"prisma": {"seed": "tsx prisma/seed.ts"}` in `package.json` kann der Befehl `npx prisma db seed` lauten (der Seed liest stdin genauso).

**Drizzle:**

```ts
import { drizzle } from "drizzle-orm/node-postgres";
import { users } from "./schema";
const db = drizzle(process.env.DATABASE_URL!);   // deine lokale Datenbank, in deiner eigenen Shell gesetzt
await db.insert(users).values({ email, passwordHash: await hash(password, 10) })
  .onConflictDoUpdate({ target: users.email, set: { passwordHash: await hash(password, 10) } });
```

**Supabase (lokal):** den Benutzer über die lokale Auth-API mit dem lokalen Service-Schlüssel anlegen (`supabase status`), nie mit dem
Schlüssel eines gehosteten Projekts, und dafür nie `supabase db reset` ausführen.

```ts
import { createClient } from "@supabase/supabase-js";
const admin = createClient("http://127.0.0.1:54321", process.env.SUPABASE_SERVICE_ROLE_KEY!);   // der lokale Schlüssel, aus deiner Shell
const { error } = await admin.auth.admin.createUser({ email, password, email_confirm: true });
if (error && !/already/i.test(error.message)) throw error;
```

### Django

```json
{"command": "python manage.py shell -c 'import os,sys; from django.contrib.auth import get_user_model; U=get_user_model(); f=U.USERNAME_FIELD; u,_=U.objects.get_or_create(**{f: os.environ[\"DEPLOY_CENTER_TEST_USER\"]}); u.set_password(sys.stdin.readline().strip()); u.save()'", "url": "http://localhost:8000"}
```

Starte zuerst das Virtualenv oder ändere `python`. Ist `USERNAME_FIELD` eine E-Mail, ergänze `"user": "dctest-shop@example.test"`.

### Laravel

```json
{"command": "php artisan tinker --execute='$p = trim(fgets(STDIN)); \\App\\Models\\User::updateOrCreate([\"email\" => getenv(\"DEPLOY_CENTER_TEST_USER\")], [\"name\" => \"Test\", \"password\" => bcrypt($p)]);'", "url": "http://localhost:8000", "user": "dctest-shop@example.test"}
```

### Rails

```json
{"command": "bin/rails runner 'u = User.find_or_initialize_by(email: ENV[\"DEPLOY_CENTER_TEST_USER\"]); u.password = STDIN.gets.to_s.strip; u.save!'", "url": "http://localhost:3000", "user": "dctest-shop@example.test"}
```

Funktioniert mit Devise oder `has_secure_password`.

### Eine reine Website

Keine Login-Seite, kein Auth-Paket, kein Benutzermodell, kein Seed-Skript: `suggest` meldet „no sign-in found“, der Stand ist `no-login`,
und es ist nichts zu tun.

## Was bei dir bleibt

- Ein Befehl läuft erst, nachdem du genau seinen Text, die Adresse und den Benutzernamen bestätigt hast, und nach jeder Änderung wieder. `init` startet ihn nie.
- Das Passwort wird zufällig erzeugt, geht in den Schlüsselbund und auf stdin deines Befehls und sonst nirgends hin: nicht auf eine
  Kommandozeile, nicht in ein Log, das Journal oder eine Datei. `suggest` öffnet nie eine `.env`.
- Ein Login, den es für diesen Host und Benutzer schon gibt, wird nie überschrieben oder übernommen.
- In der App kann „Zum Anmelden verwenden …“ ein bereites Konto in den eingebauten Browser kopieren (https-Testadressen und http auf
  `localhost`, `127.0.0.1`, `*.localhost` und `*.test`). Das automatische Anmelden bleibt aus, bis du es anhakst.

Mehr: [CLI.md](CLI.md#test-logins), [SECURITY-MODEL.md](SECURITY-MODEL.md).
