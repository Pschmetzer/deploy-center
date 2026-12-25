// Bundles the MCP server into one file, for the Mac app: `node bundle.mjs <out folder>`.
// server.mjs (with http.mjs and the packages) goes into <out>/server.mjs; next to it package.json (the server reads its
// version there), THIRD-PARTY-NOTICES.txt (the licences of what is inside) and the marker `.bundled`, by which the
// app knows that no node_modules belongs beside it. From the repo, `node server.mjs` runs as before.
import { build } from "esbuild";
import { copyFileSync, existsSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const out = process.argv[2];
if (!out) {
  console.error("usage: node bundle.mjs <out folder>");
  process.exit(2);
}
mkdirSync(out, { recursive: true });

const result = await build({
  absWorkingDir: here,
  entryPoints: ["server.mjs"],
  outfile: resolve(out, "server.mjs"),
  bundle: true,
  platform: "node",
  format: "esm",
  target: "node22",
  // Some packages are CommonJS and call require(): an ES module has none of its own.
  banner: { js: 'import { createRequire as __createRequire } from "node:module";\nconst require = __createRequire(import.meta.url);' },
  legalComments: "eof",
  metafile: true,
  logLevel: "warning",
});

// Every package with code in the output, with the text of its licence.
const packages = new Set();
for (const input of Object.keys(result.metafile.inputs)) {
  const m = /^(.*node_modules\/(?:@[^/]+\/)?[^/]+)\//.exec(input);
  if (m) packages.add(m[1]);
}
const notices = [...packages].sort().map((dir) => {
  const pkg = JSON.parse(readFileSync(join(here, dir, "package.json"), "utf8"));
  const file = readdirSync(join(here, dir)).find((f) => /^(licen[cs]e|copying)/i.test(f));
  const text = file ? readFileSync(join(here, dir, file), "utf8").trim() : "(the package ships no licence file)";
  return `== ${pkg.name} ${pkg.version} (${pkg.license ?? "licence not named"})\n\n${text}\n`;
});
writeFileSync(join(out, "THIRD-PARTY-NOTICES.txt"), notices.join("\n"));
copyFileSync(join(here, "package.json"), join(out, "package.json"));
writeFileSync(join(out, ".bundled"), "");
if (!existsSync(join(out, "server.mjs"))) process.exit(1);
console.error(`bundle.mjs: ${packages.size} packages in ${join(out, "server.mjs")}`);
