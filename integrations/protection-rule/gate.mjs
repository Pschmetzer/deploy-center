// The decisions of the deployment protection rule, without any network: what a request must hold, what the checks of a
// commit say, and whether to approve, reject or wait. server.mjs does the talking.
import { createHmac, timingSafeEqual } from "node:crypto";

export function verifySignature(secret, body, header) {
  if (typeof header !== "string" || !header.startsWith("sha256=")) return false;
  const want = Buffer.from("sha256=" + createHmac("sha256", secret).update(body).digest("hex"));
  const got = Buffer.from(header);
  return got.length === want.length && timingSafeEqual(got, want);
}

const REPO = /^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/;
const PROJECT = /^[A-Za-z0-9][A-Za-z0-9._:-]{0,99}$/;

// The mapping file: {"owner/repo": {"<environment>": "<project>"}}. Throws with the reason.
export function parseConfig(text) {
  const c = JSON.parse(text);
  if (!c || typeof c !== "object" || Array.isArray(c)) throw new Error("the config must be an object of repositories");
  const map = new Map();
  for (const [repo, envs] of Object.entries(c)) {
    if (!REPO.test(repo)) throw new Error(`not a repository name (owner/name): ${repo}`);
    if (!envs || typeof envs !== "object" || Array.isArray(envs)) throw new Error(`${repo}: an object of environment names`);
    for (const [env, project] of Object.entries(envs)) {
      if (typeof project !== "string" || !PROJECT.test(project)) throw new Error(`${repo} ${env}: not a project name`);
      map.set(`${repo.toLowerCase()} ${env}`, project);
    }
  }
  return map;
}

// The fields of a deployment_protection_rule request that are used, or {error} saying what is wrong. The callback URL
// gets the installation token, so it must be the run of this repository on the API this server was set up for.
export function parseRequest(payload, apiBase) {
  const p = payload ?? {};
  const repo = p.repository?.full_name;
  const sha = p.deployment?.sha;
  const environment = p.environment;
  const installation = p.installation?.id;
  const url = p.deployment_callback_url;
  if (typeof repo !== "string" || !REPO.test(repo)) return { error: "repository.full_name is missing or not owner/name" };
  if (typeof environment !== "string" || !environment || environment.length > 255) return { error: "environment is missing" };
  if (typeof sha !== "string" || !/^[0-9a-f]{40}$/.test(sha)) return { error: "deployment.sha is not a commit" };
  if (!Number.isSafeInteger(installation) || installation <= 0) return { error: "installation.id is missing" };
  const prefix = `${apiBase}/repos/${repo}/actions/runs/`;
  const rest = typeof url === "string" && url.toLowerCase().startsWith(prefix.toLowerCase()) ? url.slice(prefix.length) : "";
  const m = /^([0-9]+)\/deployment_protection_rule$/.exec(rest);
  if (!m) return { error: "deployment_callback_url is not a run of this repository on the configured API" };
  return { repo, environment, sha, installation, callback: url, run: m[1] };
}

// The verdict of a commit's check runs and statuses. The run that asks is left out: its deploy job waits for this
// answer, so counting it would keep the verdict "pending" for ever.
export function ciState(checkRuns, statuses, repo, run) {
  const own = `/${repo}/actions/runs/${run}/`.toLowerCase();
  const runs = checkRuns.filter((c) => !String(c.details_url ?? "").toLowerCase().includes(own));
  const red = runs.filter((c) => c.status === "completed" && !["success", "neutral", "skipped"].includes(c.conclusion)).length
    + statuses.filter((s) => s.state === "failure" || s.state === "error").length;
  if (red) return { state: "red", failed: red };
  const running = runs.filter((c) => c.status !== "completed").length + statuses.filter((s) => s.state === "pending").length;
  if (running) return { state: "pending", running };
  return { state: runs.length + statuses.length ? "green" : "none" };
}

// {state: "approved" | "rejected" | null, comment}. null leaves the deployment waiting, for a person or a later look:
// whatever could not be read is never an approval.
export function decide(preview, ci, { sha, allowRed = false, allowNoCi = false } = {}) {
  const blockers = Array.isArray(preview?.blockers) ? preview.blockers.join("; ") : "";
  if (preview?.verdict === "blocked") return { state: "rejected", comment: `Blocked: ${blockers || "deploys preview says blocked"}` };
  if (ci?.state === "red") return { state: "rejected", comment: `CI failed on this commit (${ci.failed} failed)` };
  const wait = (why) => ({ state: null, comment: `Waiting: ${why}` });
  if (!preview || !["ok", "nothing-waits", "careful"].includes(preview.verdict)) return wait(blockers || "deploys preview could not judge this project");
  // The preview judges what the branch head would put live. Another commit (a re-run of an old workflow) is not judged
  // by it: "nothing-waits" and its old green checks would let it put production back.
  if (!preview.head) return wait("deploys preview names no branch head, so this commit cannot be compared with it (update deploys)");
  if (sha !== preview.head) return wait(`commit ${String(sha).slice(0, 7)} is not the newest commit of the project's branch (${String(preview.head).slice(0, 7)}), so the preview does not judge it; a person decides`);
  if (!ci || ci.state === "unknown") return wait("the checks of this commit could not be read");
  if (ci.state === "pending") return wait(`CI is still running (${ci.running} unfinished)`);
  if (ci.state === "none" && !allowNoCi) return wait("this commit has no checks (--allow-no-ci approves those)");
  if (preview.verdict === "careful" && !allowRed) return wait("deploys preview reports a red risk; a person decides (or --allow-red-risk)");
  return { state: "approved", comment: `Deploy window open, risk ${preview.risk?.level ?? "unknown"}, CI ${ci.state}` };
}
