// The backend of the example: starts a call with your API key, which must never be in an app, and hands the call to the app.
//
//   TELENOW_API_KEY=… AGENT_ID=… node start-call.mjs
import { createServer } from 'node:http';

const { TELENOW_API_KEY, AGENT_ID, TELENOW_URL = 'https://api.telenow.ai' } = process.env;
if (!TELENOW_API_KEY || !AGENT_ID) throw new Error('Set TELENOW_API_KEY and AGENT_ID.');

createServer(async (request, response) => {
  const answer = await fetch(`${TELENOW_URL}/api/sessions/init-web-call`, {
    method: 'POST',
    headers: { 'x-api-key': TELENOW_API_KEY, 'content-type': 'application/json' },
    body: JSON.stringify({ agentId: AGENT_ID, appHelp: true }),
  });
  const body = await answer.json().catch(() => ({}));
  if (!answer.ok) console.error(answer.status, body);
  response.writeHead(answer.status, { 'content-type': 'application/json' });
  response.end(JSON.stringify(body.data ?? body));
}).listen(4000, () => console.log('The app can start calls on port 4000.'));
