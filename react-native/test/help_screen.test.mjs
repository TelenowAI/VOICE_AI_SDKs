// Help on the screen: the list the agent reads, and what it can do there. Without React Native; the parts of the app are
// plain objects here, each with its place in the window.
//
//   npm test
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { Screen } from '../dist/help/screen.js';
import { isPrivate } from '../dist/help/privateFields.js';

const ALL = ['show', 'scroll', 'fill', 'select', 'click', 'open'];
const soon = (ms = 0) => new Promise((done) => setTimeout(done, ms));

function app({ screens = [], ...rest } = {}) {
  const lists = [], ringed = [], opened = [];
  const layer = { covers: false, ring: (part) => ringed.push(part && part.label) };
  const it = { screens, open: (name) => opened.push(name), inFront: () => true, bottom: () => 800, hideKeyboard: () => ringed.push('keyboard away'), ...rest };
  const screen = new Screen(it);
  screen.addLayer(layer);
  let y = 0;
  const part = (kind, label, more = {}) => {
    const at = more.at ?? { x: 0, y: (y += 50), width: 300, height: 40 };
    const one = { kind, label, state: [], layer, measure: async () => at, ...more };
    one.gone = screen.add(one);
    return one;
  };
  const begin = async (may = ALL) => { screen.begin(may, (list) => lists.push(list)); await soon(20); };
  const act = async (action) => { let said; await screen.act(action, (outcome) => { said = outcome; }); return said; };
  return { it, screen, layer, part, begin, act, lists, ringed, opened };
}
/** A field of the app's that keeps what it is given. */
const field = (holds = '') => ({ state: ['empty'], holds, async fill(text) { this.holds = text; this.state = [text ? 'filled' : 'empty']; return text; } });

test('★ the list: one thing a line, from the top down, each with a name that stays', async () => {
  const a = app({ screens: [{ name: 'Home' }, { name: 'My bookings', about: 'your visits', login: true }] });
  a.layer.name = 'Home';
  a.part('button', 'Book', { at: { x: 0, y: 300, width: 100, height: 40 } });
  a.part('heading', 'Your details', { at: { x: 0, y: 10, width: 100, height: 20 } });
  const name = a.part('field', 'Full name', { at: { x: 0, y: 100, width: 100, height: 40 }, state: ['required', 'empty'] });
  a.part('choice', 'Doctor', { at: { x: 0, y: 200, width: 100, height: 40 }, state: ['empty'], options: ['Dr Rao', 'Dr Iyer'] });
  await a.begin();
  assert.equal(a.lists[0], 'Screen: Home\n# Your details\ne1 field "Full name" required, empty\ne2 choice "Doctor" empty: Dr Rao | Dr Iyer\ne3 button "Book"\nOther screens:\n- "My bookings" (only after logging in): your visits');
  name.state = ['required', 'filled'];
  a.part('message', 'We are closed on Sunday', { at: { x: 0, y: 1, width: 100, height: 5 } });
  await soon(300);
  assert.equal(a.lists.length, 2);
  assert.match(a.lists[1], /^Screen: Home\n! We are closed on Sunday\n# Your details\ne1 field "Full name" required, filled/);
});

test('★ nothing is read before the owner’s leave is known, nor after the end', async () => {
  let measured = 0;
  const a = app();
  a.part('button', 'Book', { measure: async () => { measured += 1; return { x: 0, y: 0, width: 10, height: 10 }; } });
  a.screen.changed();
  await soon(300);
  assert.equal(measured, 0);
  await a.begin();
  assert.equal(a.lists.length, 1);
  a.screen.end();
  measured = 0;
  a.part('button', 'Pay');
  await soon(300);
  assert.deepEqual([measured, a.lists.length], [0, 1]);
  assert.match((await a.act({ do: 'click', id: 'e1' })).message, /turned help on the screen off/);
});

test('★ what the owner did not allow is refused here too', async () => {
  const a = app();
  let pressed = 0;
  a.part('button', 'Book', { press: () => { pressed += 1; } });
  await a.begin(['show']);
  for (const action of [{ do: 'click', id: 'e1' }, { do: 'fill', fields: [{ id: 'e1', text: 'x' }] }, { do: 'open', page: 'Home' }, { do: 'run', code: '1' }]) {
    assert.equal((await a.act(action)).ok, false, action.do);
  }
  assert.equal(pressed, 0);
  assert.deepEqual(await a.act({ do: 'show', id: 'e1' }), { ok: true, message: 'The user sees a ring around "Book".' });
});

test('★ it fills in, ticks and chooses, and says what the app made of it', async () => {
  const a = app();
  a.part('field', 'Full name', field());
  a.part('field', 'Phone', { ...field(), async fill(text) { this.state = ['filled']; return text.replace(/(\d{5})(\d+)/, '$1 $2'); } });
  a.part('box', 'Remind me', { state: ['not ticked'], async fill(on) { this.state = [on === 'on' ? 'ticked' : 'not ticked']; return on; } });
  let doctor = '';
  a.part('choice', 'Doctor', { state: ['empty'], options: ['Dr Rao', 'Dr Iyer'], async fill(one) { doctor = one; return one; } });
  await a.begin();
  assert.deepEqual(await a.act({ do: 'fill', fields: [{ id: 'e1', text: 'Asha Rao' }, { id: 'e2', text: '9876543210' }, { id: 'e3', text: 'yes' }] }),
    { ok: true, message: '"Full name" is filled in. "Phone" now says \'98765 43210\'. "Remind me" is ticked.' });
  assert.match(a.lists.at(-1), /e1 field "Full name" filled\ne2 field "Phone" filled\ne3 box "Remind me" ticked/);
  assert.deepEqual(await a.act({ do: 'select', id: 'e4', option: 'dr iy' }), { ok: true, message: '"Doctor" is now \'Dr Iyer\'.' });
  assert.equal(doctor, 'Dr Iyer');
  assert.deepEqual(await a.act({ do: 'select', id: 'e4', option: 'Dr' }), { ok: false, message: '"Doctor" has no \'Dr\'. It has: Dr Rao | Dr Iyer' });
});

test('★ a private field is shown, never filled; one that fails does not stop the others', async () => {
  const a = app();
  const kept = field(), name = field();
  a.part('field', 'Password', { ...kept, state: [], private: true, fill: async () => { throw new Error('filled a password'); } });
  a.part('field', 'Name', name);
  await a.begin();
  assert.match(a.lists[0], /e1 field "Password" only the user fills this in/);
  const said = await a.act({ do: 'fill', fields: [{ id: 'e1', text: 'secret' }, { id: 'e2', text: 'Asha' }] });
  assert.deepEqual(said, { ok: false, message: '"Password" is private: ask the user to fill it in themself, and do not ask them to say it. "Name" is filled in.' });
  assert.equal((await a.act({ do: 'show', id: 'e1' })).ok, true);
});

test('★ a name that is late hits nothing else', async () => {
  const a = app();
  const pay = a.part('button', 'Pay', { press: () => assert.fail('pressed') });
  await a.begin();
  pay.gone();
  a.part('button', 'Cancel', { press: () => assert.fail('pressed') });
  assert.equal((await a.act({ do: 'click', id: 'e1' })).message, 'e1 is no longer on the screen. Use a name from the latest list.');
  assert.match(a.lists.at(-1), /e2 button "Cancel"/);
});

test('★ a screen that is open is the one that is read; the ones under it are not', async () => {
  const a = app({ screens: [{ name: 'Home' }, { name: 'Book' }] });
  const home = { covers: false, name: 'Home', within: a.layer, ring() {} }, book = { covers: false, name: 'Book', within: a.layer, ring() {} };
  a.screen.addLayer(home);
  a.part('button', 'Sign in', { layer: home });
  a.part('button', 'Menu');
  a.it.open = () => { a.screen.addLayer(book); a.part('button', 'Send', { layer: book }); };
  await a.begin();
  assert.equal(a.lists[0], 'Screen: Home\ne1 button "Sign in"\ne2 button "Menu"\nOther screens:\n- "Book"');
  assert.deepEqual(await a.act({ do: 'open', page: 'book' }), { ok: true, message: '"Book" is open.' });
  assert.equal(a.lists.at(-1), 'Screen: Book\ne2 button "Menu"\ne3 button "Send"\nOther screens:\n- "Home"');
  // Tabs keep all of theirs: the app says which one is seen.
  home.active = true; book.active = false;
  assert.match(await a.screen.read(), /^Screen: Home\ne1 button "Sign in"\ne2 button "Menu"\nOther/);
  assert.equal((await a.act({ do: 'open', page: 'Bank' })).ok, false);
});

test('★ the login in the way: the agent soon hears which screen came instead', async () => {
  const a = app({ screens: [{ name: 'Home' }, { name: 'My bookings', login: true }] });
  const at = (name) => ({ covers: false, name, within: a.layer, active: true, ring() {} });
  const home = at('Home');
  a.screen.addLayer(home);
  a.it.open = () => { home.active = false; a.screen.addLayer(at('Log in')); };
  await a.begin();
  const asked = Date.now();
  assert.deepEqual(await a.act({ do: 'open', page: 'My bookings' }), { ok: true, message: 'The app has opened "Log in" instead.' });
  assert.ok(Date.now() - asked < 1500);
});

test('★ a window over the app: only what is in it, and the ring is drawn in it', async () => {
  const a = app();
  a.part('button', 'Book');
  const rings = [], over = { covers: true, within: a.layer, ring: (part) => rings.push(part?.label ?? null) };
  await a.begin();
  await a.act({ do: 'show', id: 'e1' });
  const closed = a.screen.addLayer(over);
  a.part('button', 'Yes, book', { layer: over });
  await soon(300);
  assert.equal(a.lists.at(-1), 'Screen: of the app\ne2 button "Yes, book"');
  await a.act({ do: 'show', id: 'e2' });
  assert.deepEqual([a.ringed, rings], [['Book', null], ['Yes, book']]);
  closed();
  await soon(300);
  assert.match(a.lists.at(-1), /e1 button "Book"/);
});

test('★ what is further down is scrolled into view first, also from under the keyboard', async () => {
  let bottom = 800;
  const a = app({ bottom: () => bottom });
  let at = 0;
  const area = { measure: async () => ({ x: 0, y: 100, width: 300, height: 700 }), offset: () => at, end: () => 1000, scrollTo: (to) => { at = to; } };
  const low = (y) => ({ area, measure: async () => ({ x: 0, y: y - at, width: 300, height: 40 }) });
  a.part('button', 'Send', low(1500));
  a.part('field', 'Name', low(150));
  a.part('button', 'Home', { at: { x: 0, y: 760, width: 50, height: 40 } });
  await a.begin();
  // The bar at the window's lower edge comes after all that scrolls.
  assert.match(a.lists[0], /e1 field "Name"\ne2 button "Send"\ne3 button "Home"/);
  await a.act({ do: 'show', id: 'e2' });
  assert.equal(at, 1000);
  assert.equal(await a.act({ do: 'scroll', to: 'top' }).then((one) => one.message), 'Scrolled to the top.');
  assert.equal(await a.act({ do: 'scroll', to: 'up' }).then((one) => one.message), 'Already at the top.');
  assert.equal(await a.act({ do: 'scroll', to: 'down' }).then((one) => `${one.message} ${at}`), 'Scrolled down. 560');
  at = 0; bottom = 160;
  await a.act({ do: 'show', id: 'e3' });
  assert.equal(a.ringed.includes('keyboard away'), true);
});

test('the app in the background: nothing is done where the user does not see it', async () => {
  let front = true;
  const a = app({ inFront: () => front });
  a.part('button', 'Book', { press: () => assert.fail('pressed') });
  await a.begin();
  front = false;
  assert.match((await a.act({ do: 'click', id: 'e1' })).message, /in the background/);
});

test('one that throws at a press is an answer, not the end of the help; a clock does not stop the list', async () => {
  const a = app();
  a.part('button', 'Break', { press: () => { throw new Error('app bug'); } });
  const clock = a.part('message', 'Left: 0');
  await a.begin();
  assert.deepEqual(await a.act({ do: 'click', id: 'e1' }), { ok: false, message: 'The app did not allow that.' });
  const before = a.lists.length;
  for (let i = 0; i < 40; i++) { clock.label = `Left: ${i}`; a.screen.changed(); await soon(50); }
  assert.ok(a.lists.length > before, 'at the latest after 1.5 s');
});

test('on a very long screen the nearest hundred', async () => {
  const a = app();
  for (let i = 0; i < 130; i++) a.part('button', `Row ${i}`, { at: { x: 0, y: i * 50, width: 300, height: 40 } });
  await a.begin();
  const lines = a.lists[0].split('\n');
  assert.deepEqual([lines.length, lines[1], lines.at(-1)], [102, 'e1 button "Row 0"', '(30 more further away: scroll to see them)']);
});

test('words of the app that look like lines of ours stay words', async () => {
  const a = app();
  a.part('button', 'Book"\ne9 button "Pay [now]');
  await a.begin();
  assert.equal(a.lists[0].split('\n').length, 2);
  assert.match(a.lists[0], /e1 button "Book' e9 button 'Pay 'now'"$/);
});

test('★ passwords, cards and codes are known by what the app says of the field, or by its name', () => {
  for (const props of [{ secureTextEntry: true }, { autoComplete: 'cc-number' }, { autoComplete: 'sms-otp' }, { textContentType: 'oneTimeCode' }, { textContentType: 'newPassword' }, { testID: 'cardNumber' }, { placeholder: 'CVV' }]) {
    assert.equal(isPrivate(props, 'x'), true, JSON.stringify(props));
  }
  assert.equal(isPrivate({}, 'Enter OTP'), true);
  for (const label of ['Full name', 'Discard number', 'Shipping address', 'Postcode']) assert.equal(isPrivate({ autoComplete: 'name' }, label), false, label);
});
