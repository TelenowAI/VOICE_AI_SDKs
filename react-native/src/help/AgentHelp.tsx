/**
 * Around the whole app: the agent of a call sees the screen the user is on and helps there, as far as its owner allows.
 * The user is told so, and can stop it.
 *
 *     <AgentHelp call={call} screens={[{ name: 'Home' }, { name: 'My bookings', login: !user }]} open={(name) => go(name)}>
 *       <App />
 *     </AgentHelp>
 */
import { createContext, useContext, useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { AccessibilityInfo, AppState, Dimensions, Keyboard, Platform, Pressable, Text, View } from 'react-native';
import type { CallHelp } from '../index.js';
import { Here, LayerView } from './here.js';
import { HelpOnCall, type HelpState } from './onCall.js';
import { Screen, type OtherScreen } from './screen.js';

/** What the help needs of a call: a `TelenowCall`. */
export interface HelpedCall {
  attachHelp(help: CallHelp): () => void;
  sendHelp(message: object): void;
}

export interface NoteWords { on: string; off: string; stop: string }
const WORDS: NoteWords = { on: 'I can see this screen and help you on it.', off: 'Help on the screen is off.', stop: 'Stop' };

export interface AgentHelpProps {
  /** The call that is on, or about to start; `null` when there is none. */
  call: HelpedCall | null;
  /** The screens the agent may open, by the names users know them by. Leave out what it must not open. */
  screens?: OtherScreen[];
  /** Opens one of them, as your own menu does. */
  open?(name: string): void;
  /** Of the ring and the Stop button. */
  color?: string;
  /** `false`: the app shows itself that the agent helps, with a way to stop it (`useAgentHelp`). */
  note?: boolean;
  /** The note in the user's language. */
  words?: Partial<NoteWords>;
  /** What the phone keeps free at the window's edges (`useSafeAreaInsets()`). */
  insets?: { top?: number; bottom?: number };
  children: ReactNode;
}

interface Help { state: HelpState; stop(): void }
interface Noted extends Help { note: boolean; words: NoteWords; top: number; bottom: number; color: string }
const OFF: Noted = { state: 'off', stop: () => undefined, note: false, words: WORDS, top: 0, bottom: 0, color: '' };
const HelpContext = createContext<Noted>(OFF);

/** Whether the agent of the call helps on the screen now, and how the user stops it. */
export function useAgentHelp(): Help {
  const { state, stop } = useContext(HelpContext);
  return { state, stop };
}

export function AgentHelp(props: AgentHelpProps) {
  const { call, screens = [], color = '#4f46e5', note = true, words, insets, children } = props;
  const now = useRef(props);
  now.current = props;
  const keyboard = useRef<number | null>(null);
  const [still, setStill] = useState(false);
  const [screen] = useState(() => new Screen({
    get screens() { return now.current.screens ?? []; },
    get open() { return now.current.open && ((name: string) => now.current.open?.(name)); },
    inFront: () => AppState.currentState !== 'background' && AppState.currentState !== 'inactive',
    bottom: () => keyboard.current ?? Dimensions.get('window').height,
    hideKeyboard: () => Keyboard.dismiss(),
  }));

  useEffect(() => {
    const shown = Keyboard.addListener('keyboardDidShow', (event) => { keyboard.current = event.endCoordinates?.screenY ?? null; });
    const hidden = Keyboard.addListener('keyboardDidHide', () => { keyboard.current = null; });
    AccessibilityInfo.isReduceMotionEnabled?.().then(setStill, () => undefined);
    return () => {
      shown.remove();
      hidden.remove();
    };
  }, []);

  const [state, setState] = useState<HelpState>('off');
  const help = useRef<HelpOnCall | null>(null);
  useEffect(() => {
    if (!call) return;
    const own = new HelpOnCall(screen, (message) => call.sendHelp(message), setState, (why) => { if (typeof __DEV__ !== 'undefined' && __DEV__) console.warn(why); });
    help.current = own;
    const off = call.attachHelp(own);
    return () => {
      off();
      help.current = null;
      setState('off');
    };
  }, [call, screen]);
  const others = JSON.stringify(screens);
  useEffect(() => screen.changed(), [screen, others]);

  const { on = WORDS.on, off = WORDS.off, stop = WORDS.stop } = words ?? {};
  const { top = Platform.OS === 'ios' ? 50 : 30, bottom = 20 } = insets ?? {};
  const noted = useMemo<Noted>(() => ({ state, stop: () => help.current?.stop(), note, words: { on, off, stop }, top, bottom, color }), [state, note, on, off, stop, top, bottom, color]);
  const here = useMemo(() => ({ screen, layer: null, color, still }), [screen, color, still]);
  return (
    <HelpContext.Provider value={noted}>
      <Here.Provider value={here}>
        <LayerView>{children}</LayerView>
        <HelpNote />
      </Here.Provider>
    </HelpContext.Provider>
  );
}

/**
 * What the user is told while the agent helps, with the button that stops it. It has a line of its own under the app, so
 * that it covers nothing. `floats`: at the top of a window that the app shows through.
 */
export function HelpNote({ floats = false }: { floats?: boolean }) {
  const { state, stop, note, words, top, bottom, color } = useContext(HelpContext);
  if (!note || state === 'off') return null;
  return (
    <View
      style={[
        { flexDirection: 'row', alignItems: 'center', justifyContent: 'center', gap: 12, paddingHorizontal: 16, paddingTop: 4, backgroundColor: '#111827' },
        floats ? { position: 'absolute', top, alignSelf: 'center', borderRadius: 24, paddingBottom: 4 } : { paddingBottom: bottom },
      ]}
    >
      <Text accessibilityLiveRegion="polite" style={{ color: '#fff', fontSize: 14, flexShrink: 1 }}>{state === 'on' ? words.on : words.off}</Text>
      {state === 'on' && (
        <Pressable accessibilityRole="button" onPress={stop} style={{ minHeight: 44, minWidth: 44, justifyContent: 'center', alignItems: 'center' }}>
          <Text style={{ color: '#fff', fontSize: 14, fontWeight: '600', paddingHorizontal: 12, paddingVertical: 6, borderRadius: 16, overflow: 'hidden', backgroundColor: color }}>{words.stop}</Text>
        </Pressable>
      )}
    </View>
  );
}

/**
 * One screen of the app, by the name users know it by. `active`: the user is on it (`useIsFocused()` of React
 * Navigation): an app keeps screens the user has left, and the agent must not read those.
 */
export function AgentScreen({ name, active, children }: { name: string; active?: boolean; children: ReactNode }) {
  return <LayerView name={name} active={active}>{children}</LayerView>;
}

/** The agent does not know what is in here: another person's data, a balance, a chat. */
export function AgentPrivate({ children }: { children: ReactNode }) {
  const around = useContext(Here);
  const here = useMemo(() => ({ ...around, kept: true }), [around]);
  return <Here.Provider value={here}>{children}</Here.Provider>;
}
