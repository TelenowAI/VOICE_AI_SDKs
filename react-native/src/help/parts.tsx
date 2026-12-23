/**
 * React Native's own parts, which also say to the agent that they are there. An app takes them in place of React Native's:
 *
 *     import { Pressable, ScrollView, Text, TextInput } from '@telenow/react-native/help';
 *
 * They look and work the same, with and without a call. What the agent calls them, in this order: `agentLabel`,
 * `accessibilityLabel`, the words on them (a field: its placeholder).
 * The parts of a library of its own an app makes with `agentField`, `agentPress`, `agentSwitch` and `agentScroll`; what
 * fits none of them it puts into an `<AgentPart>`.
 */
import {
  createElement, forwardRef, isValidElement, useContext, useEffect, useImperativeHandle, useMemo, useRef, useState,
  type ComponentType, type ForwardRefExoticComponent, type ReactElement, type ReactNode, type Ref, type RefAttributes, type RefObject,
} from 'react';
import {
  Button as RNButton, FlatList as RNFlatList, Modal as RNModal, Pressable as RNPressable, ScrollView as RNScrollView, SectionList as RNSectionList,
  Switch as RNSwitch, Text as RNText, TextInput as RNTextInput, TouchableHighlight as RNTouchableHighlight, TouchableOpacity as RNTouchableOpacity, View,
  type ButtonProps, type FlatListProps, type ModalProps, type PressableProps, type ScrollViewProps, type SectionListProps,
  type SwitchProps, type TextInputProps, type TextProps, type TouchableHighlightProps, type TouchableOpacityProps, type ViewProps,
} from 'react-native';
import { HelpNote } from './AgentHelp.js';
import { Here, LayerView, placeOf, usePart, type Says, type Seen } from './here.js';
import { isPrivate } from './privateFields.js';
import type { Area } from './screen.js';
import { plain, Refused, taken } from './words.js';

/** What every part here takes beside React Native's own. */
export interface AgentProps {
  /** What the agent calls it, when that is not what stands on it. */
  agentLabel?: string;
}

/** The app has taken it over, or this long has gone by. */
const TAKES = 600; // ms
async function until(done: () => boolean): Promise<void> {
  for (const begun = Date.now(); !done() && Date.now() - begun < TAKES;) await new Promise((next) => { setTimeout(next, 20); });
}

/** Any props: the parts of a library have others than React Native's. */
type Props = Record<string, unknown>;

const text = (one: unknown): string => (typeof one === 'string' ? one : '');

/** The words that stand on something. */
export function wordsIn(node: unknown): string {
  if (typeof node === 'string' || typeof node === 'number') return String(node);
  if (Array.isArray(node)) return node.map(wordsIn).join(' ');
  if (typeof node === 'function') {
    try { return wordsIn((node as (state: object) => unknown)({ pressed: false })); } catch { return ''; }
  }
  if (!isValidElement(node)) return '';
  const props = node.props as Props;
  return text(props.accessibilityLabel) || text(props['aria-label']) || text(props.alt) || text(props.title) || wordsIn(props.children);
}

const labelOf = (props: Props, own: string): string => plain(text(props.agentLabel) || text(props.accessibilityLabel) || text(props['aria-label']) || own);
const isHidden = (props: Props): boolean =>
  props.accessibilityElementsHidden === true || props.importantForAccessibility === 'no-hide-descendants' || props['aria-hidden'] === true;
const stateOf = (props: Props): Props => ({
  disabled: props['aria-disabled'], checked: props['aria-checked'], selected: props['aria-selected'], expanded: props['aria-expanded'],
  ...(props.accessibilityState as Props | undefined),
});

/** The part itself, also for the app's own `ref`. */
function useSeen(ref: Ref<unknown>): RefObject<any> {
  const seen = useRef<any>(null);
  useImperativeHandle(ref, () => seen.current);
  return seen;
}
/** The props as they are when the agent does something, not as they were when it was drawn. */
function useNow<T>(value: T): { current: T } {
  const now = useRef<{ current: T }>({ current: value }).current;
  now.current = value;
  return now;
}
const without = (props: Props): Props => {
  const { agentLabel: _, ...own } = props;
  return own;
};

type Made<P> = ForwardRefExoticComponent<P & AgentProps & RefAttributes<any>>;
const made = <P,>(name: string, draw: (props: Props, ref: Ref<unknown>) => ReactElement): Made<P> => {
  const part = forwardRef(draw as never) as unknown as Made<P>;
  part.displayName = name;
  return part;
};

// ---- A field ---------------------------------------------------------------------------------------------------------

/** A text field that works like React Native's `TextInput`. */
export function agentField<P>(Field: ComponentType<P>): Made<P> {
  return made<P>('AgentField', (props, ref) => {
    const seen = useSeen(ref);
    const now = useNow(props);
    const [filled, setFilled] = useState(!!props.defaultValue);
    /** A field that keeps its text to itself shows what the agent put in only when it is given it, from then on. */
    const [held, hold] = useState<string>();
    const heldNow = useNow(held);
    const says = (): string => text(now.current.value ?? heldNow.current);
    const label = labelOf(props, text(props.label) || text(props.placeholder));
    const typed = (value: string): void => {
      setFilled(!!value);
      if (heldNow.current !== undefined) hold(value);
      (now.current.onChangeText as ((value: string) => void) | undefined)?.(value);
    };
    const keys = text(props.inputMode) || text(props.keyboardType);
    usePart(isHidden(props) ? null : {
      kind: 'field',
      label,
      state: [
        ...(props['aria-required'] === true || props.required === true ? ['required'] : []),
        ...(isPrivate(props, label) ? [] : [(props.value === undefined ? filled : !!props.value) ? 'filled' : 'empty']),
        ...(/^(numeric|number-pad|decimal-pad|decimal)$/.test(keys) ? ['a number'] : []),
        ...(props.editable === false || props.readOnly === true ? ['read only'] : []),
        ...(props['aria-invalid'] === true ? ['marked as wrong'] : []),
      ],
      private: isPrivate(props, label),
      disabled: props.disabled === true,
      async fill(value) {
        const { editable, readOnly, maxLength } = now.current;
        if (editable === false || readOnly === true) throw new Refused(`"${label}" cannot be written in. It may open something when it is pressed.`);
        if (typeof maxLength === 'number' && value.length > maxLength) throw new Refused(`"${label}" takes at most ${maxLength} characters.`);
        const before = says();
        const event = { nativeEvent: { text: value, eventCount: 0, target: 0 } };
        (now.current.onChange as ((event: object) => void) | undefined)?.(event);
        if (now.current.value === undefined) {
          heldNow.current = value;
          hold(value);
        }
        typed(value);
        await until(() => says() === value || says() !== before);
        // Many forms look at a field when it is left.
        (now.current.onEndEditing as ((event: object) => void) | undefined)?.(event);
        if (seen.current?.isFocused?.() !== true) (now.current.onBlur as ((event: object) => void) | undefined)?.(event);
        return taken(before, says(), value);
      },
    }, seen);
    return createElement(Field as ComponentType<any>, { ...without(props), ref: seen, onChangeText: typed, ...(held !== undefined && props.value === undefined && { value: held }) });
  });
}

// ---- Something to press ----------------------------------------------------------------------------------------------

/** What a handler may read of a real touch. */
const touch = (): object => {
  const event = { nativeEvent: { changedTouches: [], touches: [], identifier: '0', locationX: 0, locationY: 0, pageX: 0, pageY: 0, target: '0', timestamp: Date.now() }, defaultPrevented: false, persist: () => undefined, stopPropagation: () => undefined, preventDefault: () => { event.defaultPrevented = true; }, isDefaultPrevented: () => event.defaultPrevented, isPropagationStopped: () => false };
  return event;
};
const TICKED = /^(checkbox|switch|togglebutton|radio)$/;

/** Something with an `onPress`. `box`: it cannot be measured itself, so a `View` is put around it. */
export function agentPress<P>(Press: ComponentType<P>, { box = false }: { box?: boolean } = {}): Made<P> {
  return made<P>('AgentPress', (props, ref) => {
    const seen = useSeen(ref);
    const around = useRef<View>(null);
    const now = useNow(props);
    const state = stateOf(props);
    const label = labelOf(props, text(props.title) || wordsIn(props.children));
    const press = (): void => {
      const event = touch();
      for (const name of ['onPressIn', 'onPressOut', 'onPress']) (now.current[name] as ((event: object) => void) | undefined)?.(event);
    };
    const ticks = TICKED.test(text(props.role) || text(props.accessibilityRole));
    const says: Says = {
      kind: 'button',
      label,
      state: [...(state.expanded === true ? ['open'] : []), ...(state.selected === true ? ['chosen'] : [])],
      disabled: props.disabled === true || state.disabled === true,
      press,
    };
    const checked = (): boolean => stateOf(now.current).checked === true;
    usePart(isHidden(props) || typeof props.onPress !== 'function' ? null : !ticks ? says : {
      ...says,
      kind: 'box',
      state: [checked() ? 'ticked' : 'not ticked'],
      async fill(wanted) {
        if (checked() !== (wanted === 'on')) {
          press();
          await until(() => checked() === (wanted === 'on'));
        }
        return checked() ? 'on' : 'off';
      },
    }, box ? around : seen);
    const it = createElement(Press as ComponentType<any>, { ...without(props), ...(!box && { ref: seen }) });
    return box ? <View ref={around} collapsable={false}>{it}</View> : it;
  });
}

/** Something with `value` and `onValueChange`, like React Native's `Switch`. */
export function agentSwitch<P>(Switch: ComponentType<P>): Made<P> {
  return made<P>('AgentSwitch', (props, ref) => {
    const seen = useSeen(ref);
    const now = useNow(props);
    usePart(isHidden(props) ? null : {
      kind: 'box',
      label: labelOf(props, text(props.label)),
      state: [props.value === true ? 'ticked' : 'not ticked'],
      disabled: props.disabled === true,
      async fill(wanted) {
        const on = wanted === 'on';
        if ((now.current.value === true) !== on) {
          (now.current.onValueChange as ((on: boolean) => void) | undefined)?.(on);
          await until(() => (now.current.value === true) === on);
        }
        return now.current.value === true ? 'on' : 'off';
      },
    }, seen);
    return createElement(Switch as ComponentType<any>, { ...without(props), ref: seen });
  });
}

// ---- What scrolls ----------------------------------------------------------------------------------------------------

/** Something that scrolls like React Native's `ScrollView` or `FlatList`. */
export function agentScroll<P>(Scroll: ComponentType<P>): Made<P> {
  return made<P>('AgentScroll', (props, ref) => {
    const seen = useSeen(ref);
    const now = useNow(props);
    const around = useContext(Here);
    const nowAround = useNow(around);
    const at = useRef({ offset: 0, all: 0, seen: 0 }).current;
    const sideways = props.horizontal === true;
    const [area] = useState<Area>(() => ({
      measure: () => placeOf(seen.current as Seen),
      offset: () => at.offset,
      end: () => Math.max(0, at.all - at.seen),
      scrollTo(offset) {
        at.offset = offset;
        const animated = !nowAround.current.still;
        const it = seen.current;
        if (typeof it?.scrollToOffset === 'function') return it.scrollToOffset({ offset, animated });
        (typeof it?.scrollTo === 'function' ? it : it?.getScrollResponder?.())?.scrollTo?.({ [sideways ? 'x' : 'y']: offset, animated });
      },
    }));
    useEffect(() => { Object.assign(area, { within: around.area, sideways }); });
    const here = useMemo(() => ({ ...around, area }), [around, area]);
    if (!around.screen) return createElement(Scroll as ComponentType<any>, { ...without(props), ref: seen });

    const heard = (name: string) => (event: { nativeEvent: { contentOffset: { x: number; y: number }; contentSize: { width: number; height: number }; layoutMeasurement: { width: number; height: number } } }): void => {
      const { contentOffset, contentSize, layoutMeasurement } = event.nativeEvent;
      if (contentOffset) at.offset = sideways ? contentOffset.x : contentOffset.y;
      if (contentSize) at.all = sideways ? contentSize.width : contentSize.height;
      if (layoutMeasurement) at.seen = sideways ? layoutMeasurement.width : layoutMeasurement.height;
      const own = now.current[name];
      if (typeof own === 'function') own(event);
    };
    return (
      <Here.Provider value={here}>
        {createElement(Scroll as ComponentType<any>, {
          scrollEventThrottle: 100,
          ...without(props),
          ref: seen,
          // One that is animated listens in its own way.
          ...(props.onScroll === undefined || typeof props.onScroll === 'function' ? { onScroll: heard('onScroll') } : {}),
          onMomentumScrollEnd: heard('onMomentumScrollEnd'),
          onScrollEndDrag: heard('onScrollEndDrag'),
          onLayout: (event: { nativeEvent: { layout: { width: number; height: number } } }) => {
            at.seen = sideways ? event.nativeEvent.layout.width : event.nativeEvent.layout.height;
            (now.current.onLayout as ((event: object) => void) | undefined)?.(event);
          },
          onContentSizeChange: (width: number, height: number) => {
            at.all = sideways ? width : height;
            (now.current.onContentSizeChange as ((width: number, height: number) => void) | undefined)?.(width, height);
          },
        })}
      </Here.Provider>
    );
  });
}

// ---- React Native's own ----------------------------------------------------------------------------------------------

export const TextInput = agentField<TextInputProps>(RNTextInput);
export type TextInput = RNTextInput;
export const Pressable = agentPress<PressableProps>(RNPressable);
export const TouchableOpacity = agentPress<TouchableOpacityProps>(RNTouchableOpacity as ComponentType<TouchableOpacityProps>);
export const TouchableHighlight = agentPress<TouchableHighlightProps>(RNTouchableHighlight as ComponentType<TouchableHighlightProps>);
export const Button = agentPress<ButtonProps>(RNButton, { box: true });
export const Switch = agentSwitch<SwitchProps>(RNSwitch);
export const ScrollView = agentScroll<ScrollViewProps>(RNScrollView);
export type ScrollView = RNScrollView;
export const FlatList = agentScroll(RNFlatList) as unknown as <T>(props: FlatListProps<T> & RefAttributes<RNFlatList<T>>) => ReactElement;
export type FlatList<T = any> = RNFlatList<T>;
export const SectionList = agentScroll(RNSectionList) as unknown as <T, S>(props: SectionListProps<T, S> & RefAttributes<RNSectionList<T, S>>) => ReactElement;

const SAID = /^(polite|assertive)$/;

/**
 * Words. The agent is told of headings (`accessibilityRole="header"`) and of what the app announces
 * (`accessibilityRole="alert"`, `accessibilityLiveRegion`), and presses those that have an `onPress`.
 */
export const Text = made<TextProps>('AgentText', (props, ref) => {
  const seen = useSeen(ref);
  const now = useNow(props);
  const role = text(props.role) || text(props.accessibilityRole);
  const kind = /^(header|heading)$/.test(role) ? 'heading'
    : role === 'alert' || SAID.test(text(props.accessibilityLiveRegion)) || SAID.test(text(props['aria-live'])) ? 'message'
      : typeof props.onPress === 'function' ? 'button' : null;
  usePart(!kind || isHidden(props) ? null : {
    kind,
    label: plain(labelOf(props, '') || wordsIn(props.children), kind === 'message' ? 160 : 80),
    state: [],
    disabled: props.disabled === true,
    press: () => (now.current.onPress as ((event: object) => void) | undefined)?.(touch()),
  }, seen);
  return createElement(RNText as ComponentType<any>, { ...without(props), ref: seen });
});

/** A window over the app. While it is open, the agent sees only what is in it. */
export function Modal({ children, ...props }: ModalProps) {
  return (
    <RNModal {...props}>
      <LayerView covers>
        {children}
      </LayerView>
      <HelpNote floats={props.transparent === true} />
    </RNModal>
  );
}

// ---- Anything else ---------------------------------------------------------------------------------------------------

export type AgentPartProps = {
  /** What the agent calls it. */
  label: string;
  disabled?: boolean;
  /** The agent can point at it, but only the user fills it in. */
  private?: boolean;
  children: ReactNode;
  style?: ViewProps['style'];
} & (
  | { onPress(): void }
  | { value: string; required?: boolean; onFill(text: string): void }
  | { options: string[]; value?: string | null; required?: boolean; onChoose(option: string): void }
  | { checked: boolean; onCheck(checked: boolean): void }
);

/** Around a part of the app's own making, for example a list to choose from: what it is, and what happens there. */
export function AgentPart(props: AgentPartProps) {
  const seen = useRef<View>(null);
  const now = useNow(props as AgentPartProps & Props);
  const all = props as AgentPartProps & Props;
  const common = { label: props.label, disabled: props.disabled, private: props.private };
  const holds = (): string => text(now.current.value);
  const needed = [...(all.required === true ? ['required'] : []), ...(props.private ? [] : [all.value ? 'filled' : 'empty'])];
  const gives = (name: 'onFill' | 'onChoose') => async (value: string): Promise<string | undefined> => {
    const before = holds();
    (now.current[name] as (value: string) => void)(value);
    await until(() => holds() === value || holds() !== before);
    return taken(before, holds(), value);
  };
  usePart(
    'onChoose' in props ? { ...common, kind: 'choice', state: needed, options: props.options, fill: gives('onChoose') }
      : 'onFill' in props ? { ...common, kind: 'field', state: needed, fill: gives('onFill') }
        : 'onCheck' in props ? {
          ...common,
          kind: 'box',
          state: [props.checked ? 'ticked' : 'not ticked'],
          async fill(wanted) {
            const on = wanted === 'on';
            if (now.current.checked !== on) {
              (now.current.onCheck as (on: boolean) => void)(on);
              await until(() => now.current.checked === on);
            }
            return now.current.checked ? 'on' : 'off';
          },
        }
          : { ...common, kind: 'button', state: [], press: () => (now.current.onPress as () => void)() },
    seen,
  );
  return <View ref={seen} collapsable={false} style={props.style}>{props.children}</View>;
}
