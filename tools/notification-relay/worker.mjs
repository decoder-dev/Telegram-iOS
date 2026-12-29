import {createECDH, createHash} from 'node:crypto';
import {Buffer} from 'node:buffer';
import * as ece from 'http_ece';

// Private deployment: routes are an encrypted Worker secret. No public sign-up,
// arbitrary outbound URLs, message logging or account identifiers.
const respond = status => new Response(null, {status, headers: {'cache-control': 'no-store'}});
function parameter(headers, name, key) {
  const part = (headers.get(name) || '').split(/[;,]/).map(s => s.trim()).find(s => s.startsWith(key + '='));
  if (!part) throw Error();
  return Buffer.from(part.slice(key.length + 1), 'base64url');
}

export function receive(route, bytes, headers) {
  const privateKey = createECDH('prime256v1');
  privateKey.setPrivateKey(Buffer.from(route.privateKey, 'base64url'));
  const version = headers.get('content-encoding') || 'aes128gcm';
  const options = {version, privateKey, authSecret: Buffer.from(route.auth, 'base64url')};
  if (version === 'aesgcm') {
    options.dh = parameter(headers, 'crypto-key', 'dh');
    options.salt = parameter(headers, 'encryption', 'salt');
  } else if (version !== 'aes128gcm') throw Error();
  const envelope = JSON.parse(ece.decrypt(bytes, options).toString('utf8'));
  if (!envelope || typeof envelope !== 'object' || Array.isArray(envelope)) throw Error();
  // Telegram documents data.loc_key. Older pushes also arrive unwrapped.
  const data = typeof envelope.loc_key === 'string' ? envelope : (envelope.data ?? envelope);
  if (!data || typeof data !== 'object' || Array.isArray(data)) throw Error();
  for (const part of [envelope, data]) {
    const flags = [part.silent, part.mute, part.custom?.silent, part.custom?.mute];
    if (flags.some(value => [1, true, 'true', '1'].includes(value))) return false;
  }
  return typeof data.loc_key === 'string' && /^(MESSAGE_|CHAT_|CHANNEL_|REACT_|CHAT_REACT_)/.test(data.loc_key);
}

export async function handle(request, env, send = fetch) {
  const url = new URL(request.url);
  if (url.pathname === '/health' && request.method === 'GET') return respond(204);
  const match = /^\/p\/([A-Za-z0-9_-]{32})$/.exec(url.pathname);
  if (!match || url.search || request.method !== 'POST') return respond(404);
  if (!env.ROUTES) return respond(503);
  const route = JSON.parse(env.ROUTES)[match[1]];
  if (!route) return respond(410);
  if (!request.body || Number(request.headers.get('content-length')) > 8192) return respond(413);
  const chunks = [];
  let size = 0;
  const reader = request.body.getReader();
  while (true) {
    const {value, done} = await reader.read();
    if (done) break;
    size += value.byteLength;
    if (size > 8192) {
      await reader.cancel();
      return respond(413);
    }
    chunks.push(value);
  }
  const bytes = Buffer.concat(chunks);
  try {
    if (!receive(route, bytes, request.headers)) return respond(204);
  } catch { return respond(400); }
  const id = createHash('sha256').update(bytes).digest('hex');
  try {
    const response = await send('https://api.day.app/push', {
      method: 'POST', redirect: 'error', signal: AbortSignal.timeout(8000),
      headers: {'content-type': 'application/json'},
      body: JSON.stringify({device_key:route.bark, title:'BananaGram', body:'Новое сообщение', isArchive:'0', id})
    });
    return respond(response.ok && (await response.json()).code === 200 ? 201 : 502);
  } catch { return respond(502); }
}

export default { async fetch(request, env) {
  try { return await handle(request, env); } catch { return respond(503); }
}};
