/**
 * Where a part of the app is: on which screen, in which list that scrolls. And how a part says that it is there.
 *
 * The parts read this from around them, so the app's own code hands nothing on. Without an `<AgentHelp>` around them they
 * are React Native's own parts and nothing more.
 */
import { createContext, useContext, useEffect, useRef, useState, type ReactNode, type RefObject } from 'react';
import { Animated, Easing, Platform, View, type ViewStyle } from 'react-native';
import type { Area, Box, Layer, Part, Screen } from './screen.js';

export interface Place {
  screen: Screen | null;
  layer: Layer | null;
  area?: Area;
  /** Inside `<AgentPrivate>`: the agent does not know that it is there. */
  kept?: boolean;
  color: string;
  /** The user wants less movement. */
  still: boolean;
}
export const Here = createContext<Place>({ screen: null, layer: null, color: '#4f46e5', still: false });

/** A part of the app that knows where it is. */
export type Seen = object | null;

/** `null`: not to be seen now, or never will be. */
export function placeOf(seen: Seen): Promise<Box | null> {
  const one = seen as { measureInWindow?: Measure; getNativeScrollRef?(): Seen; getScrollResponder?(): Seen } | null;
  type Measure = (tell: (x: number, y: number, width: number, height: number) => void) => void;
  // In a browser, and for parts that only know this newer way.
  const rect = (one as { getBoundingClientRect?(): Box } | null)?.getBoundingClientRect;
  if (typeof one?.measureInWindow !== 'function' && typeof rect === 'function') {
    const { x, y, width, height } = rect.call(one);
    return Promise.resolve(width > 1 && height > 1 ? { x, y, width, height } : null);
  }
  const measured = (typeof one?.measureInWindow === 'function' ? one : one?.getNativeScrollRef?.() ?? one?.getScrollResponder?.()) as { measureInWindow?: Measure } | null | undefined;
  if (typeof measured?.measureInWindow !== 'function') return Promise.resolve(null);
  return new Promise((done) => {
    // What the system has taken off the screen may never answer.
    const never = setTimeout(() => done(null), 400);
    measured.measureInWindow!((x, y, width, height) => {
      clearTimeout(never);
      done(width > 1 && height > 1 && Number.isFinite(x) && Number.isFinite(y) ? { x, y, width, height } : null);
    });
  });
}

export type Says = Omit<Part, 'layer' | 'area' | 'measure'>;

/** This part is on the screen, and `says` is what it is now; `null`: not for the agent. */
export function usePart(says: Says | null, seen: RefObject<Seen>): void {
  const { screen, layer, area, kept } = useContext(Here);
  const [part] = useState<Part>(() => ({ kind: 'button', label: '', state: [], layer: layer!, measure: () => placeOf(seen.current) }));
  // A button without a word is nothing the agent could speak of.
  const on = !!says && !!screen && !!layer && !kept && (says.kind === 'field' || says.kind === 'box' || says.kind === 'choice' || !!says.label.trim());
  useEffect(() => {
    if (!on) return;
    const { kind, label, state, options, disabled, private: own, press, fill } = says;
    Object.assign(part, { kind, label, state, options, disabled, private: own, press, fill, layer, area });
  });
  useEffect(() => (on ? screen.add(part) : undefined), [on, screen, part]);
  const line = on ? JSON.stringify([says.kind, says.label, says.state, says.options, says.disabled, says.private]) : '';
  useEffect(() => { if (line) screen?.changed(); }, [line, layer, area, screen]);
}

const FILLS: ViewStyle = { position: 'absolute', left: 0, top: 0, right: 0, bottom: 0 };

/** A screen of the app, or a window over it, with room for the ring over it. */
export function LayerView({ name, active, covers = false, children }: { name?: string; active?: boolean; covers?: boolean; children: ReactNode }) {
  const around = useContext(Here);
  const view = useRef<View>(null);
  /** Each ring is a new one, also around the same part. */
  const [ringed, ring] = useState<{ part: Part; n: number } | null>(null);
  const [layer] = useState<Layer>(() => ({ covers, ring: (part) => ring((was) => part && { part, n: (was?.n ?? 0) + 1 }) }));
  const { screen } = around;
  useEffect(() => {
    Object.assign(layer, { within: around.layer ?? undefined, name, active });
    screen?.changed();
  }, [layer, around.layer, name, active, screen]);
  useEffect(() => screen?.addLayer(layer), [screen, layer]);
  // Another scroll view than the one around this layer: what is in here does not scroll with that.
  const here: Place = { ...around, layer, area: covers ? undefined : around.area };
  if (!screen) return <>{children}</>;
  return (
    <Here.Provider value={here}>
      <View ref={view} collapsable={false} style={{ flex: 1 }}>
        {children}
        {ringed && <Ring key={ringed.n} part={ringed.part} over={view} color={around.color} still={around.still} gone={() => ring(null)} />}
      </View>
    </Here.Provider>
  );
}

const STAYS = 8_000; // ms
const FOLLOWS = 80; // ms
const ROOM = 6;

/** Shows the user what the agent means: takes no touch, follows its part when that moves, and goes by itself. */
function Ring({ part, over, color, still, gone }: { part: Part; over: RefObject<View | null>; color: string; still: boolean; gone(): void }) {
  const [box, setBox] = useState<Box | null>(null);
  const [comes] = useState(() => new Animated.Value(still ? 1 : 0));
  const away = useRef(gone);
  useEffect(() => { away.current = gone; });
  useEffect(() => {
    let ended = false;
    let next: ReturnType<typeof setTimeout>;
    const follow = async (): Promise<void> => {
      const [it, all] = await Promise.all([part.measure(), placeOf(over.current)]);
      if (ended) return;
      const now = it && all ? { x: it.x - all.x, y: it.y - all.y, width: it.width, height: it.height } : null;
      setBox((was) => (was && now && was.x === now.x && was.y === now.y && was.width === now.width && was.height === now.height ? was : now));
      next = setTimeout(() => void follow(), FOLLOWS);
    };
    void follow();
    const done = setTimeout(() => away.current(), STAYS);
    return () => {
      ended = true;
      clearTimeout(next);
      clearTimeout(done);
    };
  }, [part, over]);
  const there = box !== null;
  useEffect(() => {
    if (there) Animated.timing(comes, { toValue: 1, duration: 260, easing: Easing.out(Easing.quad), useNativeDriver: Platform.OS !== 'web' }).start();
  }, [there, comes]);
  if (!box) return null;
  return (
    <View style={[FILLS, { pointerEvents: 'none', overflow: 'visible' }]} accessibilityElementsHidden importantForAccessibility="no-hide-descendants">
      <Animated.View
        testID="telenow-ring"
        style={{
          position: 'absolute', left: box.x - ROOM, top: box.y - ROOM, width: box.width + 2 * ROOM, height: box.height + 2 * ROOM,
          borderWidth: 3, borderColor: color, borderRadius: 10, opacity: comes,
          transform: [{ scale: comes.interpolate({ inputRange: [0, 1], outputRange: [1.12, 1] }) }],
        }}
      />
    </View>
  );
}
