/**
 * What the agent may ask of the screen, and what is answered. The Telenow server speaks in the same words, and so does
 * the help on a website; an app has fewer actions, for it runs no code that comes from outside.
 */

export type Help = 'show' | 'scroll' | 'fill' | 'select' | 'click' | 'open';
export const HELPS: readonly Help[] = ['show', 'scroll', 'fill', 'select', 'click', 'open'];

export type Action =
  /** Bring it into view and put a ring around it. */
  | { do: 'show'; id: string }
  | { do: 'scroll'; to: 'up' | 'down' | 'top' | 'bottom'; id?: string }
  | { do: 'fill'; fields: { id: string; text: string }[] }
  | { do: 'select'; id: string; option: string }
  | { do: 'click'; id: string }
  /** Another screen of the app, by the name the app gave it. */
  | { do: 'open'; page: string };

export interface Outcome {
  ok: boolean;
  /** For the agent: what happened, or why not and what to do instead. */
  message: string;
}

/** Said to the agent. */
export class Refused extends Error {}

/** One line, and nothing in it that looks like a line of our own list: the words are the app's, not ours. */
export function plain(text: string | null | undefined, longest = 80): string {
  const line = (text ?? '').replace(/\s+/g, ' ').replace(/["[\]]/g, "'").trim();
  return line.length > longest ? `${line.slice(0, longest - 1)}…` : line;
}

/**
 * What a field says after the agent has written `wanted` into it, for the agent. Nothing: it kept what it said before, and
 * what the user typed there is not told.
 */
export function taken(before: string, now: string, wanted: string): string | undefined {
  // Without spaces and signs. (Not `\p{L}`: React Native's engine does not know it.)
  const core = (text: string): string => text.toLowerCase().replace(/[\s!-/:-@[-`{-~]/g, '');
  const asked = core(wanted);
  return now === before && now !== wanted && (!asked || !core(now).includes(asked)) ? undefined : now;
}
