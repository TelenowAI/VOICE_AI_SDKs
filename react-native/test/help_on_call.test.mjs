// Help on the screen during a call: the frames the server reads and sends (`page_can`, `page_may`, `page`, `page_act`,
// `page_outcome`, `page_off`), on the web socket. The native audio module and the web socket are faked.
//
//   npm test
import { test, mock } from 'node:test';
import assert from 'node:assert/strict';

const nothing = async () => {};
const played = [], fromPhone = {};
const native = { startPlayback: nothing, startCapture: nothing, stop() {}, playPcm(data, rate) { played.push([Buffer.from(data, 'base64').length / 2, rate]); }, setMuted() {}, clearPlayback() {} };
mock.module('react-native', {
  namedExports: {
    NativeModules: { TelenowAudio: native },
    NativeEventEmitter: class { addListener(event, then) { fromPhone[event] = then; return { remove() {} }; } },
  },
});
class FakeWebSocket {
  static last = null;
  constructor() {
    this.readyState = 0;
    this.sent = [];
    FakeWebSocket.last = this;
    queueMicrotask(() => { this.readyState = 1; this.onopen?.(); });
  }
  send(data) { this.sent.push(JSON.parse(data)); }
  close() { this.readyState = 3; this.onclose?.(); }
  emit(message) { this.onmessage?.({ data: JSON.stringify(message) }); }
}
globalThis.WebSocket = FakeWebSocket;

const { TelenowCall, thisApp } = await import('../dist/index.js');
const { HelpOnCall, inParts } = await import('../dist/help/onCall.js');
const { Screen } = await import('../dist/help/screen.js');

const soon = (ms = 20) => new Promise((done) => setTimeout(done, ms));
const about = (ws) => ws.sent.filter((one) => /^page/.test(one.event));

async function helped() {
  const call = new TelenowCall({ session: { sessionId: 's1', websocketUrl: 'wss://example.test/ws' }, reconnect: { baseDelayMs: 1, maxDelayMs: 1, jitter: 0 } });
  const screen = new Screen({ screens: [{ name: 'Home' }], open() {}, inFront: () => true, bottom: () => 800, hideKeyboard() {} });
  const layer = { covers: false, ring() {} }, states = [], warned = [], pressed = [];
  screen.addLayer(layer);
  screen.add({ kind: 'button', label: 'Book', state: [], layer, measure: async () => ({ x: 0, y: 0, width: 9, height: 9 }), press: () => pressed.push('Book') });
  const help = new HelpOnCall(screen, (message) => call.sendHelp(message), (state) => states.push(state), (why) => warned.push(why));
  const off = call.attachHelp(help);
  await call.start();
  await soon(5);
  return { call, help, off, states, warned, pressed, ws: FakeWebSocket.last };
}
const CAN = { event: 'page_can', can: ['show', 'scroll', 'fill', 'select', 'click', 'open'], stays: true, app: true };
const LIST = 'Screen: of the app\ne1 button "Book"\nOther screens:\n- "Home"';

test('★ it says what it can when the server listens, reads only what may be read, and does what the agent asks', async () => {
  const { call, ws, states, pressed } = await helped();
  assert.deepEqual(about(ws), [], 'not before the server is there');
  ws.emit({ event: 'connected' });
  assert.deepEqual(about(ws), [CAN]);
  await soon();
  assert.equal(about(ws).length, 1, 'nothing of the screen before the leave');
  ws.emit({ event: 'page_may', may: ['show', 'click', 'open'] });
  await soon();
  assert.deepEqual(about(ws)[1], { event: 'page', page: LIST });
  ws.emit({ event: 'page_act', n: 7, action: { do: 'click', id: 'e1' } });
  await soon(250);
  assert.deepEqual([about(ws)[2], pressed], [{ event: 'page_outcome', n: 7, ok: true, message: '"Book" was pressed.' }, ['Book']]);
  call.stop();
  assert.deepEqual(states, ['on', 'off']);
});

test('★ not allowed: the developer is told why, and the call goes on without it', async () => {
  const { call, ws, states, warned } = await helped();
  ws.emit({ event: 'connected' });
  ws.emit({ event: 'page_may', may: [] });
  await soon(300);
  assert.deepEqual([about(ws).length, states], [1, []]);
  assert.match(warned[0], /Help in your mobile app.*appHelp: true/);
  call.stop();
});

test('★ after a lost line all is said again; the user’s Stop holds over it', async () => {
  const { call, help, ws, states } = await helped();
  ws.emit({ event: 'connected' });
  ws.emit({ event: 'page_may', may: ['show', 'open'] });
  await soon();
  ws.onclose();
  await soon(50);
  const next = FakeWebSocket.last;
  assert.notEqual(next, ws);
  next.emit({ event: 'connected' });
  next.emit({ event: 'page_may', may: ['show', 'open'] });
  await soon();
  assert.deepEqual(about(next), [CAN, { event: 'page', page: LIST }]);
  help.stop();
  next.emit({ event: 'page_act', n: 1, action: { do: 'show', id: 'e1' } });
  await soon();
  assert.deepEqual(about(next).slice(2), [{ event: 'page_off' }, { event: 'page_outcome', n: 1, ok: false, message: 'The user has turned help on the screen off.' }]);
  next.onclose();
  await soon(50);
  FakeWebSocket.last.emit({ event: 'connected' });
  assert.deepEqual(about(FakeWebSocket.last), [{ event: 'page_off' }]);
  call.stop();
  assert.deepEqual(states, ['on', 'stopped', 'off']);
});

test('★ a lost line does not end the call: the app says that it comes back, and then that it is back', async () => {
  const { call, ws } = await helped();
  assert.deepEqual(ws.sent[0], { event: 'start', sessionId: 's1', reconnectable: true });
  ws.onclose();
  await soon(50);
  const next = FakeWebSocket.last;
  assert.deepEqual(next.sent[0], { event: 'start', sessionId: 's1', reconnectable: true, resume: true });
  call.stop();
  assert.deepEqual(next.sent.at(-1), { event: 'stop' }, 'a hang-up is no lost line: the server does not wait');
  // The next call begins anew.
  await call.start();
  await soon(5);
  assert.equal(FakeWebSocket.last.sent[0].resume, undefined);
  call.stop();
  const own = new TelenowCall({ session: { sessionId: 'm', websocketUrl: 'wss://x', callMode: 'manual' } });
  await own.start();
  await soon(5);
  assert.deepEqual(FakeWebSocket.last.sent[0], { event: 'start', sessionId: 'm' }, 'a person’s own call ends as before');
  own.stop();
});

test('one that comes when the call is already on; taken off, it is silent', async () => {
  const { call, off, ws } = await helped();
  off();
  ws.emit({ event: 'connected' });
  assert.deepEqual(about(ws), []);
  const heard = [];
  call.attachHelp({ listens: () => heard.push('listens'), hear: (m) => heard.push(m.event), ended: () => heard.push('ended') });
  ws.emit({ event: 'page_may', may: [] });
  call.stop();
  assert.deepEqual(heard, ['listens', 'page_may', 'ended']);
});

test('★ a call the SDK starts says that the app has the help, and which app it is, never on a public link', async () => {
  const asked = [];
  globalThis.fetch = async (url, { body }) => { asked.push([url, JSON.parse(body)]); return { json: async () => ({ success: true, data: { sessionId: 's', websocketUrl: 'wss://x' } }) }; };
  const app = { platform: 'ios', id: 'com.lotusclinic.app', name: 'Lotus Clinic', version: '2.4.0' };
  // The native part first as it was before it knew the app, then as it is now.
  for (native.app of [undefined, app]) {
    asked.length = 0;
    for (const more of [{ token: 't', appHelp: true }, { token: 't' }, { publicSlug: 'me', appHelp: true }]) {
      const call = new TelenowCall({ baseUrl: 'https://api.test', ...more });
      await call.start();
      call.stop();
    }
    assert.deepEqual(asked.map(([, body]) => body), [{ variables: {}, appHelp: true, ...(native.app ? { app } : {}) }, { variables: {} }, { variables: {} }]);
    assert.deepEqual(thisApp(), native.app);
  }
});

test('a long screen goes in parts of whole lines', () => {
  const list = Array.from({ length: 300 }, (_, i) => `e${i} button "Row number ${i}"`).join('\n');
  const parts = inParts(list);
  assert.ok(parts.length > 1 && parts.every((part) => part.length <= 3500));
  assert.equal(parts.join('\n'), list);
});

test('the voice reaches the phone at the one rate of its player, whatever the server sends', async () => {
  const { ws } = await helped();
  played.length = 0;
  ws.emit({ event: 'media', format: 'pcm16', sampleRate: 24000, data: Buffer.alloc(960).toString('base64') });
  ws.emit({ event: 'media', format: 'mulaw', sampleRate: 8000, data: Buffer.alloc(160, 0xff).toString('base64') });
  ws.emit({ event: 'media', data: Buffer.alloc(160, 0xff).toString('base64') });
  // 20 ms each.
  assert.deepEqual(played, [[480, 24000], [480, 24000], [480, 24000]]);
});

test('without a microphone the call ends at the server as well', async () => {
  const { call, ws } = await helped();
  const states = [];
  call.onState = (state) => states.push(state);
  fromPhone.TelenowAudioError('The app may not use the microphone.');
  await soon(5);
  assert.deepEqual(ws.sent.at(-1), { event: 'stop' });
  assert.equal(ws.readyState, 3, 'the line is closed');
  assert.deepEqual(states, ['error', 'ended']);
});
