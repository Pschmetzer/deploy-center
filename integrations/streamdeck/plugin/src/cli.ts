// The deploys CLI, run with an argument list and no shell.
import { execFile } from "node:child_process";
import { accessSync, constants, statSync } from "node:fs";
import { homedir } from "node:os";
import { delimiter, join } from "node:path";

export type Result = { code: number | null; stdout: string };
export type Run = (args: string[], env?: Record<string, string>, timeoutMs?: number) => Promise<Result>;

function isExecutable(file: string): boolean {
  try {
    accessSync(file, constants.X_OK);
    return statSync(file).isFile();
  } catch {
    return false;
  }
}

/** DEPLOYS_BIN, else the CLI inside the app, else on PATH (with Homebrew's folders: a GUI app has a short PATH). */
export function findDeploys(env: NodeJS.ProcessEnv = process.env): string | null {
  if (env.DEPLOYS_BIN) return isExecutable(env.DEPLOYS_BIN) ? env.DEPLOYS_BIN : null;
  const inApp = join("Deploy Center.app", "Contents", "Resources", "deploys");
  const dirs = [...(env.PATH ?? "").split(delimiter), "/opt/homebrew/bin", "/usr/local/bin"];
  return [join("/Applications", inApp), join(env.HOME || homedir(), "Applications", inApp), ...dirs.filter(Boolean).map((d) => join(d, "deploys"))]
    .find(isExecutable) ?? null;
}

export const run: Run = (args, env = {}, timeoutMs = 90_000) => {
  const bin = findDeploys();
  if (!bin) return Promise.resolve({ code: 127, stdout: "" });
  const PATH = [process.env.PATH, "/opt/homebrew/bin", "/usr/local/bin"].filter(Boolean).join(delimiter);
  return new Promise((done) => {
    execFile(bin, args, { env: { ...process.env, PATH, ...env }, timeout: timeoutMs, maxBuffer: 8 * 1024 * 1024 }, (error, stdout) => {
      done({ code: error ? (typeof error.code === "number" ? error.code : null) : 0, stdout });
    });
  });
};
