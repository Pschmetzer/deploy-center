// Runs e2e/suite.js in a real VS Code extension host, with the stand-in `deploys` of the unit tests: no account, no
// project of yours, nothing is started. Three runs: the extension under development in a
// trusted folder; then installed like a user's, in a trusted folder (it activates) and in an untrusted one (it does not).
//
//   npm run test:host                       downloads VS Code (@vscode/test-electron)
//   VSCODE_PATH=/usr/share/code/code npm run test:host     uses an installed one
//
// Linux without a screen: xvfb-run -a npm run test:host
const { execFileSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { runTests } = require("@vscode/test-electron");

const root = path.resolve(__dirname, "..");
const pkg = require("../package.json");

async function main() {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "dc-"));
  try {
    const workspace = path.join(tmp, "app");
    fs.mkdirSync(workspace);
    execFileSync("git", ["init", "-q", workspace]);
    execFileSync("git", ["-C", workspace, "remote", "add", "origin", "https://github.com/me/app.git"]);
    for (const mode of ["development", "installed", "untrusted"]) {
      const trusted = mode !== "untrusted";
      const data = path.join(tmp, mode[0]);
      fs.mkdirSync(path.join(data, "User"), { recursive: true });
      fs.writeFileSync(path.join(data, "User", "settings.json"), JSON.stringify({
        "deployCenter.cliPath": path.join(root, "test", "fixtures", "deploys"),
        "deployCenter.showCosts": false,
        "security.workspace.trust.enabled": true,
        "security.workspace.trust.startupPrompt": "never",
        "telemetry.telemetryLevel": "off",
        "update.mode": "none",
      }));
      // Trust does not hold back an extension under development, so the other runs install it like a user would, and
      // the "extension under development" is an empty one that only carries the test.
      const extensions = path.join(data, "extensions");
      let development = root;
      if (mode !== "development") {
        const installed = path.join(extensions, `${pkg.publisher}.${pkg.name}-${pkg.version}`);
        for (const f of ["package.json", "package.nls.json", "package.nls.de.json", "l10n", "media", "dist", "syntaxes"]) {
          if (fs.existsSync(path.join(root, f))) fs.cpSync(path.join(root, f), path.join(installed, f), { recursive: true });
        }
        // the list an install would have written
        fs.writeFileSync(path.join(extensions, "extensions.json"), JSON.stringify([{
          identifier: { id: `${pkg.publisher}.${pkg.name}` }, version: pkg.version,
          location: { $mid: 1, path: installed, scheme: "file" }, relativeLocation: path.basename(installed),
        }]));
        development = path.join(data, "harness");
        fs.mkdirSync(development);
        fs.writeFileSync(path.join(development, "package.json"), JSON.stringify({ name: "harness", publisher: "test", version: "0.0.1", engines: { vscode: "*" } }));
      }
      await runTests({
        vscodeExecutablePath: process.env.VSCODE_PATH || undefined,
        extensionDevelopmentPath: development,
        extensionTestsPath: path.join(__dirname, "suite.js"),
        extensionTestsEnv: { DC_E2E_MODE: mode },
        enableWorkspaceTrust: !trusted,
        launchArgs: [workspace, `--user-data-dir=${data}`, `--extensions-dir=${extensions}`],
      });
    }
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}

main().catch((e) => {
  console.error(e.message || e);
  process.exit(1);
});
