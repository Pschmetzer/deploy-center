import { Tool } from "@raycast/api";
import { capsOf, changed, deploy, mayHaveStarted, platformLabel, UNKNOWN_HINT } from "../lib/deploys";
import { maskSecrets } from "../lib/log";
import { meansNote, pickWaiting, waitingSentence } from "../lib/text";

type Input = {
  /** The project exactly as get-waiting returned it in "project". */
  project: string;
  /** The full commit id get-waiting returned in "commit" for that project. */
  commit: string;
};

// The person confirms one project at one commit. The question reads the state itself, and always asks: a project that
// does not wait, or whose branch moved, is shown as "nothing will start", and the tool below refuses it.
export const confirmation: Tool.Confirmation<Input> = async (input) => {
  let problem: string;
  try {
    const pick = pickWaiting((await changed()).data, input.project, input.commit);
    if ("project" in pick) {
      const p = pick.project;
      return {
        message: `Deploy ${p.name} to production on ${platformLabel(p.platform)}? ${meansNote((await capsOf(p.platform)).means) || "This starts a build."}`,
        info: [
          { name: "Project", value: p.projectRef },
          { name: "Commit", value: input.commit.slice(0, 7) },
          { name: "Message", value: p.headMsg ? maskSecrets(p.headMsg).slice(0, 120) : undefined },
          { name: "Waiting", value: waitingSentence(p) },
        ],
      };
    }
    problem = pick.problem;
  } catch (e) {
    problem = `What waits could not be read: ${(e as Error).message}`;
  }
  return { message: `Nothing will start. ${problem}` };
};

/** Deploys one waiting project to production, at the commit get-waiting returned, after the person confirmed it. */
export default async function deployTool(input: Input) {
  // Read again: between the question and this call the branch may have moved.
  const pick = pickWaiting((await changed()).data, input.project, input.commit);
  if (!("project" in pick)) throw new Error(`Nothing was started. ${pick.problem}`);
  try {
    const d = await deploy(pick.project);
    return { started: true, project: pick.project.projectRef, commit: input.commit, id: d.id, state: d.state ?? null };
  } catch (e) {
    if (mayHaveStarted(e)) throw new Error(`${(e as Error).message} ${UNKNOWN_HINT} Do not start it again.`);
    throw e;
  }
}
