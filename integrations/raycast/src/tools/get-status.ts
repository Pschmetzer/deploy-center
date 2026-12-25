import { isFailed, status } from "../lib/deploys";
import { maskSecrets } from "../lib/log";

/** Lists every project with the state of its newest deploy: building, failed or live. Reads only. */
export default async function getStatus() {
  const { data, warning } = await status({ github: false });
  return {
    projects: data.map((p) => ({
      project: p.projectRef,
      platform: p.platform,
      state: p.building ? "building" : isFailed(p) ? "failed" : (p.phase ?? p.state ?? "unknown"),
    })),
    ...(warning ? { incomplete: maskSecrets(warning) } : {}),
  };
}
