// What the SDK takes from LiveKit is really there. The other tests put stand-ins in its place, which would not tell.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

test('the room comes from livekit-client, the native audio from @livekit/react-native', async () => {
  const { Room, RoomEvent } = await import('livekit-client');
  assert.equal(typeof Room, 'function');
  for (const name of ['DataReceived', 'Disconnected', 'TrackSubscribed']) assert.equal(typeof RoomEvent[name], 'string', name);
  // Native: it cannot be loaded here, but its entry can be read.
  const entry = readFileSync(new URL('../node_modules/@livekit/react-native/src/index.tsx', import.meta.url), 'utf8');
  assert.match(entry, /export function registerGlobals\(/);
  assert.match(entry, /export \{[^}]*\bAudioSession\b/);
});
