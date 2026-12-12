// "Show Waiting Changes" as Markdown. Apart from log.ts, which must stay the same as VS Code's copy
// (integrations/tests/run.sh compares the two).
import { fence } from "./log";

/** The Markdown of "Show Waiting Changes": why the project counts as changed, then the CLI's diff in a fence (commit
 *  messages are text from the repo, never Markdown to render). */
export function changesMarkdown(
  name: string,
  c: { why: string | null; diff: string | null; diffError: string | null },
): string {
  const parts = [`## ${name} · waiting changes`];
  if (c.why) parts.push(`**Counted as changed?** ${c.why.replace(/[\\`*_[\]<>#|]/g, "\\$&")}`);
  if (c.diff !== null) {
    const body = c.diff.trim() || "No commits between what is live and the branch.";
    const f = fence(body);
    parts.push(`${f}\n${body}\n${f}`);
  } else if (c.diffError) parts.push(`**Could not read the commits.** ${c.diffError}`);
  return parts.join("\n\n");
}
