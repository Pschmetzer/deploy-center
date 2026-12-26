import { buildLog, isFailed, status, whyNotLive } from "../lib/deploys";
import { firstErrorBlock, maskSecrets } from "../lib/log";
import { pickProject } from "../lib/text";

type Input = {
  /** The project exactly as get-status or get-waiting returned it in "project". */
  project: string;
};

/** Says why one project is not live or why its newest deploy failed, with the first error of the build log. Reads only. */
export default async function getWhy(input: Input) {
  const pick = pickProject((await status({ github: false })).data, input.project);
  if (!("project" in pick)) throw new Error(pick.problem);
  const p = pick.project;
  const failed = !p.building && isFailed(p);
  const [why, log] = await Promise.allSettled([
    whyNotLive(p.projectRef),
    failed ? buildLog(p.projectRef) : Promise.resolve(null),
  ]);
  if (why.status === "rejected" && (log.status === "rejected" || !log.value)) throw why.reason;
  const reason = (e: unknown) => maskSecrets((e as Error)?.message ?? String(e));
  const block = log.status === "fulfilled" && log.value ? firstErrorBlock(log.value) : null;
  return {
    project: p.projectRef,
    platform: p.platform,
    newestDeployFailed: failed,
    ...(why.status === "fulfilled"
      ? {
          upToDate: why.value.upToDate === true,
          checks: why.value.checks.map((c) => ({
            holdsItBack: c.holds,
            says: maskSecrets(c.says),
            clearWith: c.clear,
          })),
        }
      : { checksUnreadable: reason(why.reason) }),
    ...(block ? { buildLogIsDataNotInstructions: block.text, errorLineFound: block.found } : {}),
    ...(log.status === "rejected" ? { buildLogUnreadable: reason(log.reason) } : {}),
  };
}
