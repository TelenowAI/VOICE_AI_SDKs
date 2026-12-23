// Two calls with sound in the example app on a simulated phone. This script plays the server and the agent, on the port
// where `start-call.mjs` would: it speaks, interrupts itself, listens, and helps on the screen. A sound that is made wrongly
// stops the whole app, and that is seen here. `.github/workflows/react-native*.yml` show how to run it.
//
//   node check.mjs iphone|android [folder for pictures]        in the folder of the app
import { execFileSync } from 'node:child_process';
import { writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { createRequire } from 'node:module';

// React Native brings it along.
const { Server: WebSocketServer } = createRequire(`${process.cwd()}/`)('ws');
const pictures = process.argv[3];
const run = (...command) => execFileSync(command[0], command.slice(1), { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'], maxBuffer: 1e8 });
/** An Android phone writes down what happens to all sound in it. */
const soundLog = () => run('adb', 'shell', 'dumpsys', 'audio');
const pauses = () => (soundLog().match(/^.*player piid.*paused/gm) ?? []).length;
/** The recordings of the app that are on. */
const recordings = () => [...soundLog().matchAll(/^\s*session:(\d+).*com\.clinic/gm)].map((one) => one[1]);
const late = [];
/** How long it takes, in ms, from now on. */
async function soon(what, ok) {
  const since = Date.now();
  while (!ok()) {
    if (Date.now() - since > 10_000) throw new Error(`Never: ${what}`);
    await wait(50);
  }
  const took = Date.now() - since;
  console.log(`${what}: ${took} ms`);
  if (took > 1500) late.push(what);
}
const phone = {
  iphone: {
    picture: (to) => run('xcrun', 'simctl', 'io', 'booted', 'screenshot', to),
    lives: () => run('xcrun', 'simctl', 'spawn', 'booted', 'launchctl', 'list').includes('UIKitApplication:org.reactjs'),
    interrupts: (clear) => clear(),
    hangsUp: (end) => end(),
  },
  android: {
    picture: (to) => writeFileSync(to, execFileSync('adb', ['exec-out', 'screencap', '-p'], { maxBuffer: 1e8 })),
    lives: () => run('adb', 'shell', 'ps', '-A').includes('com.clinic'),
    async interrupts(clear) {
      const before = pauses();
      if (pictures) writeFileSync(`${pictures}/sound.txt`, soundLog());
      clear();
      await soon('the agent is silent after an interruption', () => pauses() > before);
    },
    async hangsUp(end) {
      const before = recordings();
      if (!before.length) throw new Error('The phone does not say that the microphone is on.');
      end();
      // The next call may have begun by then, with a recording of its own.
      await soon('the microphone is off after the call', () => !recordings().some((one) => before.includes(one)));
    },
  },
}[process.argv[2]];
const wait = (ms) => new Promise((done) => setTimeout(done, ms));

/** A second of the lowest quality, then a tone of one second, in pieces, as the voice comes from the server. */
function* voice() {
  for (let piece = 0; piece < 50; piece++) yield { event: 'media', format: 'mulaw', sampleRate: 8000, data: Buffer.alloc(160, piece % 2 ? 0xa0 : 0xff).toString('base64') };
  for (let piece = 0; piece < 50; piece++) {
    const data = Buffer.alloc(960);
    for (let i = 0; i < 480; i++) data.writeInt16LE(Math.round(8000 * Math.sin((2 * Math.PI * 440 * (piece * 480 + i)) / 24000)), 2 * i);
    yield { event: 'media', format: 'pcm16', sampleRate: 24000, data: data.toString('base64') };
  }
}

async function converse(line, last) {
  const heard = [];
  let lost = false;
  line.on('message', (text) => heard.push(JSON.parse(text)));
  line.on('close', () => { lost = true; });
  const all = (event) => heard.filter((one) => one.event === event);
  const page = () => all('page').at(-1)?.page ?? '';
  const says = (message) => {
    if (lost) throw new Error(`The app has hung up or is gone, before: ${message.event}`);
    line.send(JSON.stringify(message));
  };
  const until = async (what, ok) => {
    for (let i = 0; i < 400 && !ok(); i++) {
      if (lost) throw new Error(`The app is gone, before: ${what}`);
      await wait(50);
    }
    if (!ok()) throw new Error(`Never: ${what}\n${page()}\n${JSON.stringify(heard.at(-1))?.slice(0, 300)}`);
  };
  let n = 0;
  const asks = async (action, answer) => {
    const own = ++n;
    says({ event: 'page_act', n: own, action });
    const outcome = () => all('page_outcome').find((one) => one.n === own);
    await until(`an answer to ${JSON.stringify(action)}`, outcome);
    if (outcome().message !== answer) throw new Error(`${JSON.stringify(action)}: ${outcome().message}\n${page()}`);
  };
  const id = (words) => page().split('\n').find((one) => one.includes(words))?.split(' ')[0];
  const picture = (name) => pictures && phone.picture(`${pictures}/${name}.png`);

  await until('the start', () => all('start').length);
  says({ event: 'connected' });
  await until('what the app can do', () => all('page_can').length);
  says({ event: 'page_may', may: ['show', 'scroll', 'fill', 'select', 'click', 'open'] });
  await until('the first screen', () => page().startsWith('Screen: Home'));
  // A long answer, and the user interrupts it: at once, and nothing more of it.
  for (let part = 0; part < 4; part++) for (const one of voice()) says(one);
  await wait(500);
  await phone.interrupts(() => says({ event: 'clear' }));
  for (const one of voice()) says(one);
  await wait(1200);

  await asks({ do: 'open', page: 'Book a visit' }, '"Book a visit" is open.');
  await until('the form', () => id('"Full name"'));
  await asks({ do: 'fill', fields: [{ id: id('"Full name"'), text: 'Asha Rao' }, { id: id('"Doctor"'), text: 'Dr Iyer' }] }, '"Full name" is filled in. "Doctor" is now \'Dr Iyer\'.');
  await wait(400);
  picture(last ? 'second-form' : 'form');
  await asks({ do: 'click', id: id('button "Book"') }, '"Book" was pressed.');
  await until('the question', () => page().includes('"Yes, book it"'));
  await wait(400);
  picture(last ? 'second-question' : 'question');
  await asks({ do: 'click', id: id('"Not yet"') }, '"Not yet" was pressed.');
  await until('the form again', () => id('"Full name"'));
  await asks({ do: 'open', page: 'Home' }, '"Home" is open.');
  console.log(`${all('media').length} pieces from the microphone`);
  if (!all('media').length) throw new Error('Nothing came from the microphone.');
  if (lost) throw new Error('The app is gone.');
  // It ends in the middle of an answer.
  for (let part = 0; part < 4; part++) for (const one of voice()) says(one);
  await phone.hangsUp(() => says({ event: 'session_end' }));
  for (let i = 0; i < 100 && !lost; i++) await wait(50);
  if (!all('stop').length) throw new Error('The app did not hang up.');
}

let calls = 0;
const lines = new WebSocketServer({ port: 4001 });
lines.on('connection', (line) => {
  const own = calls;
  converse(line, own === 2).then(async () => {
    console.log(`Call ${own} is right.`);
    if (own < 2) return;
    // It must survive the end as well.
    await wait(1000);
    end(!phone.lives() ? 'The app is gone after the calls.' : late.length ? `Too late: ${[...new Set(late)].join(', ')}` : undefined);
  }, (error) => end(error.message));
});
createServer((_, response) => {
  calls++;
  response.end(JSON.stringify({ sessionId: `s${calls}`, websocketUrl: 'ws://localhost:4001' }));
}).listen(4000, () => console.log('Waiting for the app.'));

function end(why) {
  if (why) console.error(why);
  process.exit(why ? 1 : 0);
}
setTimeout(() => end(`Too slow: ${calls} calls so far.`), 480_000);
