// The parts an app takes in place of React Native's: what they tell the agent, what the agent's actions do in the app, and
// that they stay React Native's own parts. React Native itself is faked: each of its parts keeps its props and can be measured.
//
//   npm test
import { test, mock } from 'node:test';
import assert from 'node:assert/strict';
import { createElement as h, createRef, forwardRef, useImperativeHandle, useState } from 'react';

globalThis.IS_REACT_ACT_ENVIRONMENT = true;
let y = 0;
const native = (name) => forwardRef(function Native(props, ref) {
  const [at] = useState(() => (y += 50));
  useImperativeHandle(ref, () => ({ native: name, measureInWindow: (tell) => tell(0, at, 300, 40), isFocused: () => false }));
  return h(name, props, typeof props.children === 'function' ? props.children({ pressed: false }) : props.children);
});
const NAMES = ['Button', 'FlatList', 'Modal', 'Pressable', 'ScrollView', 'SectionList', 'Switch', 'Text', 'TextInput', 'TouchableHighlight', 'TouchableOpacity', 'View'];
const listen = () => ({ remove() {} });
mock.module('react-native', {
  namedExports: {
    ...Object.fromEntries(NAMES.map((name) => [name, native(name)])),
    AccessibilityInfo: { isReduceMotionEnabled: async () => true }, AppState: { currentState: 'active' }, Dimensions: { get: () => ({ height: 5000 }) }, Keyboard: { addListener: listen, dismiss() {} }, Platform: { OS: 'ios' },
    Animated: { View: native('Animated.View'), Value: class { interpolate() { return 1; } }, timing: () => ({ start() {} }) }, Easing: { out: (one) => one, quad: 0 },
  },
});
const { act, create } = (await import('react-test-renderer')).default;
const help = await import('../dist/help/index.js');
const { AgentHelp, AgentPart, AgentPrivate, AgentScreen, Button, FlatList, Modal, Pressable, ScrollView, Switch, Text, TextInput, TouchableOpacity } = help;

const soon = (ms) => act(() => new Promise((done) => setTimeout(done, ms)));
/** An app that is on a call, with the help allowed. */
async function onCall(app, props = {}) {
  const said = [];
  let on, n = 0;
  const call = { attachHelp(it) { on = it; it.listens(); it.hear({ event: 'page_may', may: ['show', 'scroll', 'fill', 'select', 'click', 'open'] }); return () => it.ended(); }, sendHelp: (message) => said.push(message) };
  let root;
  await act(async () => { root = create(h(AgentHelp, { call, ...props }, app)); });
  await soon(320);
  const list = () => said.filter((one) => one.event === 'page').at(-1)?.page;
  return {
    root, said, list,
    async does(action) {
      n += 1;
      on.hear({ event: 'page_act', n, action });
      for (let i = 0; i < 60; i++) {
        await soon(30);
        const outcome = said.find((one) => one.event === 'page_outcome' && one.n === n);
        if (outcome) return outcome.message;
      }
      return 'no answer';
    },
    of: (name) => root.root.findAll((one) => one.type === name),
    end: () => act(async () => root.unmount()),
  };
}

test('★ without the help around them they are React Native’s own parts, with every prop and the app’s ref', async () => {
  const ref = createRef();
  let root;
  await act(async () => { root = create(h(ScrollView, { horizontal: true, onScroll: 'mine' }, h(TextInput, { ref, agentLabel: 'Name', placeholder: 'x', maxLength: 3, testID: 'f' }))); });
  assert.equal(ref.current.native, 'TextInput');
  const field = root.root.findAll((one) => one.type === 'TextInput')[0].props, { onChangeText, children, ...own } = field;
  assert.deepEqual(own, { placeholder: 'x', maxLength: 3, testID: 'f' });
  assert.equal(root.root.findAll((one) => one.type === 'ScrollView')[0].props.onScroll, 'mine');
  await act(async () => root.unmount());
});

test('★ what each part tells the agent', async () => {
  const app = await onCall([
    h(Text, { key: 1, accessibilityRole: 'header' }, 'Book ', 'a visit'),
    h(Text, { key: 2 }, 'Words that are only read'),
    h(TextInput, { key: 3, placeholder: 'Phone', value: '98', keyboardType: 'number-pad', 'aria-required': true }),
    h(TextInput, { key: 4, placeholder: 'Password', secureTextEntry: true, value: 'secret' }),
    h(TextInput, { key: 5, accessibilityLabel: 'Booking number', editable: false, value: '77' }),
    h(Switch, { key: 6, accessibilityLabel: 'Remind me', value: true }),
    h(Pressable, { key: 7, onPress() {}, accessibilityState: { expanded: true } }, h(Text, null, 'More')),
    h(Pressable, { key: 8, onPress() {} }, h('Icon')),
    h(Pressable, { key: 9 }, h(Text, null, 'Not to be pressed')),
    h(TouchableOpacity, { key: 10, onPress() {}, accessibilityLabel: 'Close', disabled: true }),
    h(TouchableOpacity, { key: 11, onPress() {}, accessibilityRole: 'radio', accessibilityState: { checked: false } }, h(Text, null, 'By SMS')),
    h(Button, { key: 12, title: 'Send', onPress() {} }),
    h(AgentPrivate, { key: 13 }, h(Button, { title: 'Pay 200', onPress() {} })),
    h(Button, { key: 14, title: 'Hidden', onPress() {}, 'aria-hidden': true }),
    h(Text, { key: 15, accessibilityRole: 'alert' }, 'We are closed'),
  ]);
  assert.equal(app.list(), [
    'Screen: of the app', '# Book a visit', 'e1 field "Phone" required, filled, a number', 'e2 field "Password" only the user fills this in',
    'e3 field "Booking number" filled, read only', 'e4 box "Remind me" ticked', 'e5 button "More" open', 'e6 button "Close" disabled',
    'e7 box "By SMS" not ticked', 'e8 button "Send"', '! We are closed',
  ].join('\n'));
  assert.doesNotMatch(JSON.stringify(app.said), /secret|"98|200|77/);
  await app.end();
});

test('★ the agent’s actions go the way a user’s do: through the app’s own handlers', async () => {
  const did = [];
  function Form() {
    const [name, setName] = useState(''), [on, setOn] = useState(false), [doctor, setDoctor] = useState(null);
    return [
      h(TextInput, { key: 1, placeholder: 'Name', value: name, onChange: (e) => did.push(['change', e.nativeEvent.text]), onChangeText: (text) => setName(text.toUpperCase()), onBlur: () => did.push(['left']) }),
      h(TextInput, { key: 2, placeholder: 'Notes', onChangeText: (text) => did.push(['notes', text]) }),
      h(Switch, { key: 3, accessibilityLabel: 'Remind me', value: on, onValueChange: setOn }),
      h(AgentPart, { key: 4, label: 'Doctor', options: ['Dr Rao', 'Dr Iyer'], value: doctor, onChoose: setDoctor, children: null }),
      h(Pressable, { key: 5, onPress: (event) => { event.preventDefault(); did.push(['sent', name, on, doctor]); } }, 'Send'),
    ];
  }
  const app = await onCall(h(Form));
  assert.equal(await app.does({ do: 'fill', fields: [{ id: 'e1', text: 'Asha' }, { id: 'e2', text: 'It hurts' }, { id: 'e3', text: 'yes' }] }), '"Name" now says \'ASHA\'. "Notes" is filled in. "Remind me" is ticked.');
  assert.equal(app.of('TextInput')[1].props.value, 'It hurts', 'a field that keeps its own text shows it');
  assert.equal(await app.does({ do: 'select', id: 'e4', option: 'Dr Iyer' }), '"Doctor" is now \'Dr Iyer\'.');
  assert.equal(await app.does({ do: 'click', id: 'e5' }), '"Send" was pressed.');
  assert.deepEqual(did, [['change', 'Asha'], ['left'], ['notes', 'It hurts'], ['sent', 'ASHA', true, 'Dr Iyer']]);
  await app.end();
});

test('★ a field that refuses a text keeps what the user typed there, and that is not told', async () => {
  const app = await onCall([
    h(TextInput, { key: 1, placeholder: 'Code', value: 'my own words', onChangeText() {} }),
    h(AgentPart, { key: 2, label: 'Words', value: 'my own words', onFill() {} }),
  ]);
  for (const name of ['Code', 'Words']) {
    const id = app.list().split('\n').find((line) => line.includes(`"${name}"`)).split(' ')[0];
    assert.equal(await app.does({ do: 'fill', fields: [{ id, text: '12' }] }), `"${name}" did not take that. It may need another format.`);
  }
  assert.ok(!JSON.stringify(app.said).includes('my own'));
  await app.end();
});

test('★ a window is all the agent sees while it is open, and it has its own Stop', async () => {
  let show;
  function App() {
    const [open, setOpen] = useState(false);
    show = setOpen;
    return h(AgentScreen, { name: 'Home' }, h(Button, { title: 'Under it', onPress() {} }), open && h(Modal, { transparent: true }, h(Button, { title: 'Yes', onPress() {} })));
  }
  const app = await onCall(h(App));
  await act(async () => show(true));
  await soon(320);
  assert.equal(app.list(), 'Screen: Home\ne2 button "Yes"');
  const stops = app.of('Pressable').filter((one) => one.props.accessibilityRole === 'button');
  assert.equal(stops.length, 2);
  await act(async () => stops[0].props.onPress());
  assert.equal(app.said.at(-1).event, 'page_off');
  await app.end();
});

test('★ a list: the app’s own listeners still hear, and the agent scrolls it', async () => {
  const heard = [];
  const app = await onCall(h(FlatList, { data: [], onScroll: (e) => heard.push(e.nativeEvent.contentOffset.y), onLayout: () => heard.push('layout') }, h(Pressable, { onPress() {} }, 'Row')));
  const list = app.of('FlatList')[0].props;
  list.onLayout({ nativeEvent: { layout: { width: 300, height: 40 } } });
  list.onContentSizeChange(300, 900);
  assert.equal(await app.does({ do: 'scroll', to: 'down' }), 'Scrolled down.');
  list.onScroll({ nativeEvent: { contentOffset: { x: 0, y: 860 }, contentSize: { width: 300, height: 900 }, layoutMeasurement: { width: 300, height: 40 } } });
  assert.equal(await app.does({ do: 'scroll', to: 'down' }), 'Already at the bottom.');
  assert.deepEqual(heard, ['layout', 860]);
  await app.end();
});
