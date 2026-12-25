// The Stream Deck side: three actions over model.ts. A key starts something only in DeployKey's second press.
import streamDeck, { SingletonAction, type KeyDownEvent, type WillAppearEvent, type WillDisappearEvent } from "@elgato/streamdeck";

import { run } from "./cli.ts";
import { ARM_MS, DeployKey, failedTitle, setLanguage, waitingTitle } from "./model.ts";

const REFRESH_MS = 60_000;

class CountAction extends SingletonAction {
  override readonly manifestId: string;
  private readonly title: () => Promise<string>;
  private timer: NodeJS.Timeout | null = null;

  constructor(manifestId: string, title: () => Promise<string>) {
    super();
    this.manifestId = manifestId;
    this.title = title;
  }

  private async refresh(): Promise<void> {
    const title = await this.title();
    for (const a of this.actions) if (a.isKey()) await a.setTitle(title);
  }

  override async onWillAppear(_: WillAppearEvent): Promise<void> {
    this.timer ??= setInterval(() => void this.refresh(), REFRESH_MS);
    await this.refresh();
  }

  override onWillDisappear(_: WillDisappearEvent): void {
    if ([...this.actions].length === 0 && this.timer) {
      clearInterval(this.timer);
      this.timer = null;
    }
  }

  override async onKeyDown(_: KeyDownEvent): Promise<void> {
    await streamDeck.system.openUrl("deploycenter://");
    await this.refresh();
  }
}

type Settings = { project?: string };

class DeployAction extends SingletonAction<Settings> {
  override readonly manifestId = "app.deploycenter.streamdeck.deploy";
  private readonly keys = new Map<string, DeployKey>();
  private readonly timers = new Map<string, NodeJS.Timeout>();

  private show(action: WillAppearEvent<Settings>["action"], title: string): Promise<void> {
    return action.isKey() ? action.setTitle(title) : Promise.resolve();
  }

  private label(project: unknown): string {
    const name = typeof project === "string" ? project.split(":").pop() : "";
    return name ? `Deploy\n${name}` : "Deploy\n…";
  }

  private rest(action: WillAppearEvent<Settings>["action"], project: unknown, ms: number): void {
    clearTimeout(this.timers.get(action.id));
    this.timers.set(action.id, setTimeout(() => {
      this.keys.get(action.id)?.reset();
      void this.show(action, this.label(project));
    }, ms));
  }

  override async onWillAppear(ev: WillAppearEvent<Settings>): Promise<void> {
    await this.show(ev.action, this.label(ev.payload.settings.project));
  }

  override onWillDisappear(ev: WillDisappearEvent<Settings>): void {
    // A page change forgets the first press.
    clearTimeout(this.timers.get(ev.action.id));
    this.keys.delete(ev.action.id);
    this.timers.delete(ev.action.id);
  }

  override onDidReceiveSettings(ev: Parameters<NonNullable<SingletonAction<Settings>["onDidReceiveSettings"]>>[0]): void {
    // Another project: the first press was for the old one.
    this.keys.get(ev.action.id)?.reset();
    void this.show(ev.action, this.label(ev.payload.settings.project));
  }

  override async onKeyDown(ev: KeyDownEvent<Settings>): Promise<void> {
    let key = this.keys.get(ev.action.id);
    if (!key) this.keys.set(ev.action.id, (key = new DeployKey(run)));
    const project = ev.payload.settings.project;
    const title = await key.press(project);
    if (title === null) return;
    await ev.action.setTitle(title);
    this.rest(ev.action, project, key.isArmed ? ARM_MS : 4_000);
  }
}

setLanguage(streamDeck.info.application.language);
streamDeck.actions.registerAction(new CountAction("app.deploycenter.streamdeck.waiting", () => waitingTitle(run)));
streamDeck.actions.registerAction(new CountAction("app.deploycenter.streamdeck.failed", () => failedTitle(run)));
streamDeck.actions.registerAction(new DeployAction());
streamDeck.connect();
