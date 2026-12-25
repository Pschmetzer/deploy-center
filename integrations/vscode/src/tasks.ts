// Tasks of type "deploys" (Terminal → Run Task): read-only commands of the CLI, so a waiting list or a build log can be
// run like any other task and its "src/app.ts:42" lines become problems (problem matcher "$deploys-build").
// Nothing here starts a build, a deploy or a rollback: those stay behind the confirmations of the view.
import * as vscode from "vscode";

/** The commands a task may run. All of them only read. */
export const TASK_COMMANDS = ["changed", "status", "logs", "site-check", "doctor"] as const;
export type TaskCommand = (typeof TASK_COMMANDS)[number];

export interface DeploysTaskDefinition extends vscode.TaskDefinition { command: TaskCommand; project?: string }

/** The arguments for a task, or null when the definition is not one this extension runs (unknown command, odd project). */
export function taskArgs(d: { command?: unknown; project?: unknown }): string[] | null {
  if (typeof d.command !== "string" || !(TASK_COMMANDS as readonly string[]).includes(d.command)) return null;
  const project = typeof d.project === "string" ? d.project.trim() : "";
  if (project && (project.includes("..") || !/^[A-Za-z0-9._][A-Za-z0-9._:-]*(\/[A-Za-z0-9._-]+)?$/.test(project))) return null;
  if (d.command === "logs") return project ? ["logs", project] : null;
  return project && d.command !== "changed" ? [d.command, project] : [d.command];
}

/** The label a task shows in the picker. */
export function taskLabel(d: { command: string; project?: string }): string {
  return d.project ? `${d.command} ${d.project}` : d.command;
}

/** Provides the read-only tasks (logs per project) and resolves tasks written in tasks.json. */
export function taskProvider(cli: () => string | null, projects: () => string[]): vscode.TaskProvider {
  const make = (d: DeploysTaskDefinition, scope: vscode.WorkspaceFolder | vscode.TaskScope = vscode.TaskScope.Workspace): vscode.Task | undefined => {
    const bin = cli(); const args = taskArgs(d);
    if (!bin || !args) return undefined;
    // A process, not a shell: the arguments are never read by one.
    const task = new vscode.Task(d, scope, taskLabel(d), "deploys", new vscode.ProcessExecution(bin, args, { env: { NO_COLOR: "1", DEPLOYS_SOURCE: "vscode" } }), d.command === "logs" ? ["$deploys-build", "$deploys-build-lines"] : []);
    task.presentationOptions = { reveal: vscode.TaskRevealKind.Always, clear: true };
    return task;
  };
  return {
    provideTasks: () => {
      const list: DeploysTaskDefinition[] = [{ type: "deploys", command: "changed" }, { type: "deploys", command: "status" }, { type: "deploys", command: "site-check" }];
      for (const ref of projects()) list.push({ type: "deploys", command: "logs", project: ref });
      return list.map((d) => make(d)).filter((t): t is vscode.Task => !!t);
    },
    resolveTask: (task) => {
      const d = task.definition as DeploysTaskDefinition;
      return make(d, task.scope ?? vscode.TaskScope.Workspace);
    },
  };
}
