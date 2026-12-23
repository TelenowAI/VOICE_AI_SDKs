/**
 * The help on the screen, during one call: what is on the screen goes to the server, and the agent's wishes go to it.
 *
 *     to the server    page_can · page, in parts when it is long · page_outcome, after the list it changed · page_off
 *     from it          page_may · page_act
 *
 * The server says first what the agent's owner allows (`page_may`). Before that nothing is read, and when it is nothing,
 * the call is one like any other.
 * Who makes it: `AgentHelp.tsx`. Who calls it: `TelenowCall`, on its web socket and in its WebRTC room alike.
 */
import type { CallHelp } from '../index.js';
import type { Screen } from './screen.js';
import { HELPS, type Action, type Help } from './words.js';

/** `off`: this call has none of it, or not yet. */
export type HelpState = 'off' | 'on' | 'stopped';

/** A message in a room may have 15,000 bytes, and a letter may take three. */
const PART = 3_500;
/** No answer to `page_can` within this: it was sent before the server's side was in the room, say it again. */
const ANSWERS = 3_000; // ms
const TRIES = 5;

const NOT_ALLOWED =
  'telenow: the agent does not help on the screen in this call. Turn on "Help in your mobile app" in its Publish settings, and start the call with `appHelp: true`.';
const NO_ANSWER = 'telenow: the server does not answer about help on the screen. The call goes on without it.';

/** Whole lines, so that the server puts them together with a line break. */
export function inParts(list: string): string[] {
  const parts: string[] = [];
  for (const line of list.split('\n')) {
    const last = parts.length - 1;
    if (last >= 0 && parts[last].length + line.length < PART) parts[last] += `\n${line}`;
    else parts.push(line);
  }
  return parts;
}

export class HelpOnCall implements CallHelp {
  state: HelpState = 'off';
  private asking?: ReturnType<typeof setTimeout>;
  private over = false;

  constructor(
    private readonly screen: Screen,
    /** To the server, on whichever way the call has. What cannot be sent is lost: `listens` says it again. */
    private readonly send: (message: object) => void,
    private readonly onState: (state: HelpState) => void,
    private readonly warn: (words: string) => void = () => undefined,
  ) {}

  /** The server listens now, or again after the line was lost: it may not have heard what was said before. */
  listens(): void {
    // After the end: the same call was started anew.
    this.over = false;
    if (this.state === 'stopped') return this.send({ event: 'page_off' });
    this.ask(1);
  }

  private ask(time: number): void {
    if (this.asking !== undefined) clearTimeout(this.asking);
    this.send({ event: 'page_can', can: this.screen.can(), stays: true, app: true });
    this.asking = setTimeout(() => {
      this.asking = undefined;
      if (time < TRIES) this.ask(time + 1);
      else this.warn(NO_ANSWER);
    }, ANSWERS);
  }

  hear(message: { event: string; [name: string]: unknown }): void {
    if (this.over) return;
    if (message.event === 'page_may') {
      if (this.asking !== undefined) clearTimeout(this.asking);
      this.asking = undefined;
      if (this.state === 'stopped') return;
      const may = Array.isArray(message.may) ? HELPS.filter((help): help is Help => (message.may as unknown[]).includes(help)) : [];
      if (may.length === 0) {
        this.warn(NOT_ALLOWED);
        this.screen.end();
        return this.becomes('off');
      }
      this.screen.begin(may, (list) => this.tell(list));
      this.becomes('on');
    } else if (message.event === 'page_act' && message.action && typeof message.action === 'object') {
      void this.screen.act(message.action as Action, (outcome) => {
        if (!this.over) this.send({ event: 'page_outcome', n: message.n, ...outcome });
      });
    }
  }

  private tell(list: string): void {
    const parts = inParts(list);
    parts.forEach((part, at) => this.send({ event: 'page', page: part, ...(at < parts.length - 1 && { more: true }) }));
  }

  /** By the user. It holds until the call is over. */
  stop(): void {
    if (this.over || this.state !== 'on') return;
    this.screen.end();
    this.becomes('stopped');
    this.send({ event: 'page_off' });
  }

  ended(): void {
    if (this.over) return;
    this.over = true;
    if (this.asking !== undefined) clearTimeout(this.asking);
    this.screen.end();
    this.becomes('off');
  }

  private becomes(state: HelpState): void {
    if (this.state === state) return;
    this.state = state;
    this.onState(state);
  }
}
