/**
 * The screen as the agent knows it: what is on it, as a short list, and what may be done there.
 *
 *     Screen: Book a visit
 *     # Your details
 *     e1 field "Full name" required, empty
 *     e2 choice "Doctor" empty: Dr Rao | Dr Iyer
 *     e3 button "Book"
 *     Other screens:
 *     - "My bookings" (only after logging in): your visits, and how to cancel one
 *
 * An app has no page that could be searched, so the parts of the screen say themselves that they are there (`parts.tsx`).
 * A name stays with its part as long as that is there, and is never given to another one: an answer that comes late cannot
 * hit the wrong thing. What the user typed is never in the list, only whether a field is empty.
 *
 * No React Native in here, so that it runs in a plain test. Not in here: the call (`onCall.ts`), the ring (`AgentHelp.tsx`).
 */
import { HELPS, plain, Refused, type Action, type Help, type Outcome } from './words.js';

/** Where something is, in the window. */
export interface Box { x: number; y: number; width: number; height: number }

/** A part of the app that scrolls. */
export interface Area {
  /** It is in this one. */
  within?: Area;
  /** It goes from side to side. */
  sideways?: boolean;
  /** Where it is, `null` when it is not to be seen. */
  measure(): Promise<Box | null>;
  /** How far it is scrolled, and how far it can be. */
  offset(): number;
  end(): number;
  scrollTo(offset: number): void;
}

/** A screen, or a window over it. The ring is drawn in it, for some systems lay a screen over all that is not in it. */
export interface Layer {
  within?: Layer;
  /** The name of the screen, if it is one. */
  name?: string;
  /** The app's navigation keeps screens that are not seen. When the app does not say which is, it is the one that came
   *  last of those beside each other. */
  active?: boolean;
  /** What is under it cannot be used. */
  covers: boolean;
  /** Around this part for a while; `null`: away with it. */
  ring(part: Part | null): void;
}

export interface Part {
  kind: 'heading' | 'message' | 'field' | 'box' | 'choice' | 'button';
  label: string;
  /** `required`, `empty`, `ticked` …: what the agent is told of it. */
  state: string[];
  options?: string[];
  /** Only the user fills this in. */
  private?: boolean;
  disabled?: boolean;
  layer: Layer;
  area?: Area;
  measure(): Promise<Box | null>;
  press?(): void;
  /** Takes it over and gives back what it says then, or refuses. */
  fill?(text: string): Promise<string | undefined>;
}

/** Another screen the agent may open. */
export interface OtherScreen {
  name: string;
  /** What it is for. */
  about?: string;
  /** Only after the user has logged in. */
  login?: boolean;
}

export interface App {
  screens: OtherScreen[];
  open?(name: string): void;
  /** The app is in front of the user now. */
  inFront(): boolean;
  /** The lowest line of the window that the keyboard leaves free. */
  bottom(): number;
  hideKeyboard(): void;
}

/** More than this no agent needs at once, and every line is read again at every answer. */
const MOST = 100;
const MOST_OPTIONS = 15;
/** The app is left to finish: this long without a change … */
const QUIET = 250; // ms
/** … but one that never rests is read all the same. */
const AT_LATEST = 1_500; // ms
/** Long enough for the app to take something and draw itself anew. */
const SETTLED = 150; // ms
/** A new screen has come within this, or it did not open. */
const OPENS = 2_500; // ms
/** Another screen than the wanted one that stays this long is where the app leads. */
const ELSEWHERE = 500; // ms
const EDGE = 60;

const wait = (ms: number): Promise<void> => new Promise((done) => { setTimeout(done, ms); });
const same = (text: string): string => plain(text, 200).toLowerCase();

export class Screen {
  private parts = new Set<Part>();
  private layers = new Set<Layer>();
  private names = new WeakMap<Part, string>();
  private listed = new Map<string, Part>();
  private last = 0;
  private told = '';
  private onChange?: (list: string) => void;
  private may: readonly Help[] = [];
  private quiet?: ReturnType<typeof setTimeout>;
  private since = 0;
  private ringed?: Layer;
  /** One after the other: two answers at once would get into each other's way. */
  private busy: Promise<unknown> = Promise.resolve();

  constructor(private readonly app: App) {}

  add(part: Part): () => void {
    this.parts.add(part);
    this.changed();
    return () => {
      this.parts.delete(part);
      this.changed();
    };
  }

  addLayer(layer: Layer): () => void {
    this.layers.add(layer);
    this.changed();
    return () => {
      this.layers.delete(layer);
      this.changed();
    };
  }

  /** What this app can do, whatever the agent's owner allows. */
  can(): Help[] {
    return HELPS.filter((help) => help !== 'open' || (!!this.app.open && this.app.screens.length > 0));
  }

  /** From now on it is read, and `onChange` hears of every other list. Before, and after `end`, nobody reads it. */
  begin(may: readonly Help[], onChange: (list: string) => void): void {
    this.may = may;
    this.onChange = onChange;
    this.told = '';
    this.busy = this.busy.then(() => this.tell()).catch(() => undefined);
  }

  end(): void {
    this.may = [];
    this.onChange = undefined;
    if (this.quiet !== undefined) clearTimeout(this.quiet);
    this.quiet = undefined;
    this.since = 0;
    this.ringed?.ring(null);
  }

  /** Something on the screen is new, gone, or says something else. */
  changed(): void {
    if (!this.onChange) return;
    if (this.quiet !== undefined) clearTimeout(this.quiet);
    this.since ||= Date.now();
    this.quiet = setTimeout(() => {
      this.since = 0;
      this.quiet = undefined;
      // Not while an action is under way: it says itself how the screen is afterwards.
      this.busy = this.busy.then(() => this.tell()).catch(() => undefined);
    }, Math.max(0, Math.min(QUIET, this.since + AT_LATEST - Date.now())));
  }

  private async tell(): Promise<void> {
    if (!this.onChange) return;
    const before = this.told;
    const now = await this.read();
    if (now !== before) this.onChange?.(now);
  }

  /** `then`: with the outcome, after the list if that is another one now. */
  act(action: Action, then: (outcome: Outcome) => void): Promise<void> {
    const next = this.busy.then(async () => {
      let outcome: Outcome;
      try {
        if (!this.onChange) throw new Refused('The user has turned help on the screen off.');
        if (!this.app.inFront()) throw new Refused('The app is in the background now, and the user does not see it. Ask them to open it again.');
        if (!this.told) await this.tell();
        outcome = await this.carryOut(action);
      } catch (error) {
        // The app's own code may throw at a press: that is an answer too, not the end of the help.
        outcome = { ok: false, message: error instanceof Refused ? error.message : 'The app did not allow that.' };
      }
      await this.tell().catch(() => undefined);
      then(outcome);
    });
    this.busy = next;
    return next;
  }

  // ---- The list ------------------------------------------------------------------------------------------------------

  /** Looks at the screen anew. */
  async read(): Promise<string> {
    const seen = await this.seen();
    const shown = seen.length > MOST ? nearest(seen, this.app.bottom()) : seen;
    this.listed = new Map();
    const lines = shown.map(({ part }) => {
      if (part.kind === 'heading') return `# ${plain(part.label)}`;
      if (part.kind === 'message') return `! ${plain(part.label, 160)}`;
      let name = this.names.get(part);
      if (!name) this.names.set(part, (name = `e${++this.last}`));
      this.listed.set(name, part);
      return `${name} ${part.kind} "${plain(part.label)}"${stateOf(part)}`;
    });
    const left = seen.length - shown.length;
    const here = this.here();
    this.told = [
      `Screen: ${plain(here ?? 'of the app', 120)}`,
      ...lines,
      ...(left > 0 ? [`(${left} more further away: scroll to see them)`] : []),
      ...this.others(here),
    ].join('\n');
    return this.told;
  }

  private others(here?: string): string[] {
    if (!this.may.includes('open')) return [];
    const others = this.app.screens.filter((one) => one.name !== here);
    const line = ({ name, about, login }: OtherScreen) => `- "${plain(name)}"${login ? ' (only after logging in)' : ''}${about ? `: ${plain(about, 200)}` : ''}`;
    return others.length > 0 ? ['Other screens:', ...others.map(line)] : [];
  }

  /** The screen the user is on: the innermost that is seen. */
  private here(): string | undefined {
    const seen = [...this.layers].reverse().filter((layer) => layer.name && this.isShown(layer));
    return seen.sort((a, b) => depth(b) - depth(a))[0]?.name;
  }

  private isShown(layer: Layer): boolean {
    if (layer.active === false || (layer.within && !this.isShown(layer.within))) return false;
    if (layer.active || !layer.name) return true;
    const beside = [...this.layers].filter((one) => one.name && one.within === layer.within && one.active !== false);
    return beside[beside.length - 1] === layer;
  }

  /** What is to be seen or could be scrolled to, from the top down. */
  private async seen(): Promise<Placed[]> {
    const over = [...this.layers].filter((layer) => layer.covers && this.isShown(layer)).pop();
    const open = [...this.parts].filter((part) => this.isShown(part.layer) && (!over || isIn(part.layer, over)));
    const areas = new Map<Area, Promise<Box | null>>();
    const placeOf = (area: Area): Promise<Box | null> => {
      const known = areas.get(area) ?? area.measure();
      areas.set(area, known);
      return known;
    };
    const placed = await Promise.all(open.map(async (part) => {
      const chain: Area[] = [];
      for (let area = part.area; area; area = area.within) chain.unshift(area);
      const [box, ...around] = await Promise.all([part.measure(), ...chain.map(placeOf)]);
      return box && around.every(Boolean) ? { part, box, chain, around: around as Box[] } : null;
    }));
    return inOrder(placed.filter((one): one is Placed => one !== null), 0);
  }

  private find(name: string): Part {
    const part = this.listed.get(name);
    if (!part) throw new Refused(`There is no ${plain(name, 20)} on the screen. Use a name from the latest list.`);
    if (!this.parts.has(part) || !this.isShown(part.layer)) throw new Refused(`${name} is no longer on the screen. Use a name from the latest list.`);
    return part;
  }

  // ---- The hands -----------------------------------------------------------------------------------------------------

  private need(help: Help): void {
    if (!this.may.includes(help)) throw new Refused(`This app does not allow '${help}'. Tell the user how to do it themself.`);
  }

  private async carryOut(action: Action): Promise<Outcome> {
    switch (action.do) {
      case 'show': {
        this.need('show');
        const part = this.find(action.id);
        await this.point(part);
        return { ok: true, message: `The user sees a ring around "${plain(part.label)}".` };
      }
      case 'scroll':
        this.need('scroll');
        return { ok: true, message: await this.scroll(action.to, action.id ? this.find(action.id) : undefined) };
      case 'fill': {
        this.need('fill');
        if (!action.fields?.length) throw new Refused('No field was named.');
        // One that fails does not stop the others: the agent asks again for that one only.
        const said: string[] = [];
        let ok = true;
        for (const { id, text } of action.fields) {
          try {
            said.push(await this.fill(this.find(id), String(text)));
          } catch (error) {
            if (!(error instanceof Refused)) throw error;
            ok = false;
            said.push(error.message);
          }
        }
        return { ok, message: said.join(' ') };
      }
      case 'select':
        this.need('select');
        return { ok: true, message: await this.choose(this.find(action.id), String(action.option)) };
      case 'click': {
        this.need('click');
        const part = this.find(action.id);
        usable(part);
        if (part.private) throw new Refused(`"${plain(part.label)}" is for the user alone.`);
        if (!part.press) throw new Refused(`"${plain(part.label)}" cannot be pressed.`);
        await this.point(part);
        part.press();
        await wait(SETTLED);
        return { ok: true, message: `"${plain(part.label)}" was pressed.` };
      }
      case 'open':
        this.need('open');
        return { ok: true, message: await this.open(String(action.page)) };
      default:
        throw new Refused('There is no such action.');
    }
  }

  private async fill(part: Part, text: string): Promise<string> {
    writable(part);
    if (part.kind === 'choice') return this.choose(part, text);
    if (!part.fill) throw new Refused(`"${plain(part.label)}" is not a field that can be filled. Try to press it.`);
    await this.point(part);
    if (part.kind === 'box') {
      const on = !/^(no|false|off|0|untick|uncheck)$/i.test(text.trim());
      const now = await part.fill(on ? 'on' : 'off');
      if ((now === 'on') !== on) throw new Refused(`"${plain(part.label)}" did not change.`);
      return `"${plain(part.label)}" is ${on ? 'ticked' : 'not ticked'}.`;
    }
    const now = await part.fill(text);
    if (now === undefined || (!now && text)) throw new Refused(`"${plain(part.label)}" did not take that. It may need another format.`);
    // A date or a phone number may be written another way than it was said. That is fine, but the agent should know.
    return now === text ? `"${plain(part.label)}" is filled in.` : `"${plain(part.label)}" now says '${plain(now)}'.`;
  }

  private async choose(part: Part, wanted: string): Promise<string> {
    writable(part);
    const options = part.options;
    if (!options || !part.fill) throw new Refused(`"${plain(part.label)}" is no plain list. Press it, then press what is wanted in the new list.`);
    const starts = options.filter((one) => same(one).startsWith(same(wanted)));
    const option = options.find((one) => same(one) === same(wanted)) ?? (wanted.trim() && starts.length === 1 ? starts[0] : undefined);
    if (option === undefined) throw new Refused(`"${plain(part.label)}" has no '${plain(wanted, 40)}'. It has: ${options.slice(0, 40).map((one) => plain(one, 40)).join(' | ')}`);
    await this.point(part);
    if ((await part.fill(option)) !== option) throw new Refused(`"${plain(part.label)}" did not keep '${plain(option, 40)}'.`);
    return `"${plain(part.label)}" is now '${plain(option, 40)}'.`;
  }

  private async open(name: string): Promise<string> {
    const { screens, open } = this.app;
    const wanted = screens.find((one) => same(one.name) === same(name));
    if (!wanted || !open) throw new Refused(`The app has no screen '${plain(name, 60)}'. Use a name from "Other screens".`);
    if (this.here() === wanted.name) return `"${plain(wanted.name)}" is open already.`;
    const from = this.here();
    open(wanted.name);
    // An app that does not name its screens (`AgentScreen`) cannot say when the new one is there.
    let came = 0;
    for (const begun = Date.now(); from !== undefined && Date.now() - begun < OPENS; await wait(50)) {
      const now = this.here();
      if (now === wanted.name) {
        await wait(SETTLED);
        return `"${plain(wanted.name)}" is open.`;
      }
      // Another one, for example the login: it may only be on the way to the one that is wanted.
      if (now === from) came = 0;
      else if (!came) came = Date.now();
      else if (Date.now() - came > ELSEWHERE) break;
    }
    await wait(SETTLED);
    const now = this.here();
    return now ? `The app has opened "${plain(now)}" instead.` : `The app was asked to open "${plain(wanted.name)}".`;
  }

  /** Brings it to where the user sees it, and puts the ring around it. */
  private async point(part: Part): Promise<void> {
    if (!this.may.includes('show')) return;
    await this.bringIntoView(part);
    if (this.ringed && this.ringed !== part.layer) this.ringed.ring(null);
    this.ringed = part.layer;
    part.layer.ring(part);
  }

  private async bringIntoView(part: Part): Promise<void> {
    for (let area = part.area; area; area = area.within) {
      const [box, around] = await Promise.all([part.measure(), area.measure()]);
      if (!box || !around) return;
      const [begins, long] = area.sideways ? [box.x, box.width] : [box.y, box.height];
      const first = area.sideways ? around.x : around.y;
      const last = area.sideways ? around.x + around.width : Math.min(around.y + around.height, this.app.bottom());
      const free = last - first;
      const edge = area.sideways ? 0 : Math.min(EDGE, free / 5);
      if (free <= 0 || (begins >= first + edge && begins + long <= last - edge)) continue;
      const to = Math.max(0, Math.min(area.end(), area.offset() + begins - first - Math.max(0, (free - long) / 2)));
      if (Math.abs(to - area.offset()) < 2) continue;
      area.scrollTo(to);
      await this.rests(part);
    }
    const box = await part.measure();
    if (box && box.y + box.height > this.app.bottom()) this.app.hideKeyboard();
  }

  /** A list that glides has arrived once it stands still. */
  private async rests(part: Part): Promise<void> {
    let was = '';
    for (let i = 0; i < 20; i++) {
      await wait(60);
      const box = await part.measure();
      const now = `${box?.x} ${box?.y}`;
      if (now === was) return;
      was = now;
    }
  }

  private async scroll(to: 'up' | 'down' | 'top' | 'bottom', part?: Part): Promise<string> {
    let area: Area | undefined;
    let around: Box | null = null;
    const goes = (one: Area): boolean => !one.sideways && one.end() > 0;
    for (area = part?.area; area && !goes(area); area = area.within);
    if (!area && !part) {
      // The largest that is seen.
      const all = new Set<Area>();
      for (const { chain } of await this.seen()) chain.forEach((one) => all.add(one));
      for (const one of all) {
        const box = goes(one) ? await one.measure() : null;
        if (box && box.width * box.height > (around ? around.width * around.height : 0)) [area, around] = [one, box];
      }
    }
    around ??= (await area?.measure()) ?? null;
    if (!area || !around) throw new Refused('Nothing scrolls here: all of it is on the screen.');
    const step = around.height * 0.8;
    const now = area.offset();
    const end = area.end();
    const goal = Math.min(end, Math.max(0, { up: now - step, down: now + step, top: 0, bottom: end }[to]));
    if (Math.abs(goal - now) < 2) return `Already at the ${to === 'up' || to === 'top' ? 'top' : 'bottom'}.`;
    area.scrollTo(goal);
    // A long list draws the rest only as it comes into view.
    await wait(2 * SETTLED);
    return goal <= 0 ? 'Scrolled to the top.' : goal >= end ? 'Scrolled to the bottom.' : `Scrolled ${to}.`;
  }
}

interface Placed { part: Part; box: Box; chain: Area[]; around: Box[] }

const isIn = (layer: Layer, other: Layer): boolean => layer === other || (!!layer.within && isIn(layer.within, other));
const depth = (layer: Layer): number => (layer.within ? 1 + depth(layer.within) : 0);

function usable(part: Part): void {
  if (part.disabled) throw new Refused(`"${plain(part.label)}" is disabled now. Something else may have to be done first.`);
}
function writable(part: Part): void {
  usable(part);
  if (part.private) throw new Refused(`"${plain(part.label)}" is private: ask the user to fill it in themself, and do not ask them to say it.`);
}

function stateOf(part: Part): string {
  const says = [...part.state, ...(part.private ? ['only the user fills this in'] : []), ...(part.disabled ? ['disabled'] : [])];
  const state = says.length > 0 ? ` ${says.join(', ')}` : '';
  if (!part.options || part.private) return state;
  const more = part.options.length > MOST_OPTIONS ? ` | … ${part.options.length - MOST_OPTIONS} more` : '';
  return `${state}: ${part.options.slice(0, MOST_OPTIONS).map((one) => plain(one, 40)).join(' | ')}${more}`;
}

/** As one reads: line by line, and what scrolls in one piece, also the end of it that is far below. */
function inOrder(all: Placed[], level: number): Placed[] {
  const pieces = new Map<Area | Part, { box: Box; all: Placed[] }>();
  for (const one of all) {
    const area = one.chain[level];
    const key = area ?? one.part;
    const piece = pieces.get(key) ?? { box: area ? one.around[level] : one.box, all: [] };
    piece.all.push(one);
    pieces.set(key, piece);
  }
  const rows: { box: Box; all: { box: Box; all: Placed[] }[] }[] = [];
  for (const piece of [...pieces.values()].sort((a, b) => a.box.y - b.box.y)) {
    const row = rows[rows.length - 1];
    if (row && piece.box.y + piece.box.height / 2 < row.box.y + row.box.height) row.all.push(piece);
    else rows.push({ box: piece.box, all: [piece] });
  }
  return rows.flatMap((row) => row.all.sort((a, b) => a.box.x - b.box.x)).flatMap((piece) => (piece.all[0].chain[level] ? inOrder(piece.all, level + 1) : piece.all));
}

/** On a very long screen: what is closest to what the user sees, in its own order. */
function nearest(all: Placed[], bottom: number): Placed[] {
  const far = ({ box }: Placed): number => Math.abs(box.y + box.height / 2 - bottom / 2);
  const kept = new Set([...all].sort((a, b) => far(a) - far(b)).slice(0, MOST));
  return all.filter((one) => kept.has(one));
}
