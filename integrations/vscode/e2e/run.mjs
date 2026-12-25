// The extension in a real VS Code (test-electron): activation, status bar, tree, and that an untrusted folder
// stays inactive. Against the stand-in CLI of the unit tests; no account, nothing is deployed.
//
//   npm run e2e            downloads VS Code on the first run (into .vscode-test/); on Linux without a screen:
//   xvfb-run -a npm run e2e
import { downloadAndUnzipVSCode } from "@vscode/test-electron";
import { execFileSync, spawn } from "node:child_process";
import { chmodSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL("..", import.meta.url));
const cli = path.join(root, "test", "fixtures", "deploys");
chmodSync(cli, 0o755);
const code = await downloadAndUnzipVSCode(process.env.VSCODE_VERSION || "stable");

async function launch(mode) {
  const dir = mkdtempSync(path.join(tmpdir(), "dc-e2e-"));
  const folder = path.join(dir, "repo"), user = path.join(dir, "user");
  mkdirSync(folder);
  mkdirSync(path.join(user, "User"), { recursive: true });
  execFileSync("git", ["init", "-q", folder]);
  execFileSync("git", ["-C", folder, "remote", "add", "origin", "https://github.com/me/app.git"]);
  writeFileSync(path.join(user, "User", "settings.json"), JSON.stringify({
    "deployCenter.cliPath": cli, "security.workspace.trust.startupPrompt": "never", "telemetry.telemetryLevel": "off",
  }));
  const args = [
    folder, "--user-data-dir", user, "--extensions-dir", path.join(dir, "extensions"), "--locale", "en",
    "--no-sandbox", "--disable-gpu-sandbox", "--disable-updates", "--skip-welcome", "--skip-release-notes",
    `--extensionDevelopmentPath=${root}`, `--extensionTestsPath=${path.join(root, "e2e", "suite.cjs")}`,
    ...(mode === "trusted" ? ["--disable-workspace-trust"] : []),
  ];
  try {
    const status = await new Promise((resolve, reject) => {
      const child = spawn(code, args, { stdio: "inherit", env: { ...process.env, DC_E2E_MODE: mode } });
      const timer = setTimeout(() => child.kill("SIGKILL"), 120_000);
      child.on("error", reject);
      child.on("exit", (status) => { clearTimeout(timer); resolve(status); });
    });
    if (status !== 0) throw new Error(`${mode} folder: VS Code ended with ${status}`);
    console.log(`ok ${mode} folder`);
  } finally {
    rmSync(dir, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
  }
}

await launch("trusted");
await launch("untrusted");
