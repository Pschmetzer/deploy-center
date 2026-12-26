import { capsOf, history, rollbackDry, status } from "../lib/deploys";
import { maskSecrets } from "../lib/log";
import { pickProject, rollbackAnswer } from "../lib/text";

type Input = {
  /** The project exactly as get-status or get-waiting returned it in "project". */
  project: string;
};

/** Says which deploy production of one project would go back to on a rollback. Reads only; it cannot roll back. */
export default async function getRollbackPreview(input: Input) {
  const pick = pickProject((await status({ github: false })).data, input.project);
  if (!("project" in pick)) throw new Error(pick.problem);
  const p = pick.project;
  const [hist, dry, caps] = await Promise.allSettled([
    history(p.projectRef),
    rollbackDry(p.projectRef),
    capsOf(p.platform),
  ]);
  const named = dry.status === "fulfilled" ? dry.value : null;
  if (hist.status === "rejected" && !named?.known) throw hist.reason;
  const reason = (e: unknown) => maskSecrets((e as Error)?.message ?? String(e));
  const warning = hist.status === "fulfilled" ? hist.value.warning : reason(hist.reason);
  return {
    project: p.projectRef,
    platform: p.platform,
    ...rollbackAnswer(hist.status === "fulfilled" ? hist.value.data : [], named),
    canRollBackFromRaycast: caps.status === "fulfilled" && caps.value.rollback,
    ...(dry.status === "rejected" ? { platformSays: reason(dry.reason) } : {}),
    ...(warning ? { incomplete: maskSecrets(warning) } : {}),
    rolledBack: false,
  };
}
