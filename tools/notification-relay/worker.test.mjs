import test from 'node:test';
import assert from 'node:assert/strict';
import {createECDH, randomBytes} from 'node:crypto';
import * as ece from 'http_ece';
import {handle} from './worker.mjs';
const id = 'a'.repeat(32);
const user = createECDH('prime256v1');
const dh = user.generateKeys();
const authSecret = randomBytes(16);
const env = {ROUTES: JSON.stringify({[id]:{privateKey:user.getPrivateKey('base64url'), auth:authSecret.toString('base64url'), bark:'test-only'}})};
export function fixture(version, payload) {
  const privateKey = createECDH('prime256v1');
  const pub = privateKey.generateKeys();
  const salt = randomBytes(16);
  const body = ece.encrypt(Buffer.from(JSON.stringify(payload)),{privateKey,dh,authSecret,version,salt});
  const headers = {'content-encoding':version,'content-length':String(body.length),encryption:'salt='+salt.toString('base64url'),'crypto-key':'dh='+pub.toString('base64url')};
  return new Request('https://example.test/p/'+id,{method:'POST',headers,body});
}
for(const version of ['aes128gcm','aesgcm']) {
  test(version+' notification never forwards text',async()=>{
    let calls=0;
    const result = await handle(fixture(version,{loc_key:'MESSAGE_TEXT',message:'sensitive',loc_args:['Alice']}),env,async(url,params)=>{
      calls++;
      assert.equal(url,'https://api.day.app/push');
      assert.doesNotMatch(params.body,/Alice|sensitive/);
      return Response.json({code:200});
    });
    assert.equal(result.status,201);
    assert.equal(calls,1);
  });
  test(version+' drops muted or service events',async()=>{
    for(const payload of [{custom:{mute:true},loc_key:'MESSAGE_TEXT'},{loc_key:'READ_HISTORY'},{silent:1,loc_key:'MESSAGE_TEXT'}]){
      assert.equal((await handle(fixture(version,payload),env,assert.fail)).status,204);
    }
  });
}
test('rejects invalid subscriptions and damaged payloads',async()=>{
  const req = fixture('aes128gcm',{loc_key:'MESSAGE_TEXT'});
  assert.equal((await handle(req,{ROUTES:'{}'},assert.fail)).status,410);
  const bytes=Buffer.from(await req.arrayBuffer());bytes[bytes.length-1]^=1;
  assert.equal((await handle(new Request(req.url,{method:'POST',headers:req.headers,body:bytes}),env,assert.fail)).status,400);
});

for (const version of ['aes128gcm', 'aesgcm']) {
  test(version + ' forwards Telegram data envelopes once, without private fields', async () => {
    const data = {loc_key: 'CHAT_MESSAGE_CONTACT', loc_args: ['Alice'], custom: {chat_id: 89272}};
    let calls = 0;
    const result = await handle(fixture(version, {data}), env, async (url, params) => {
      calls++;
      assert.equal(url, 'https://api.day.app/push');
      const body = JSON.parse(params.body);
      assert.equal(body.body, 'Новое сообщение');
      assert.deepEqual(Object.keys(body).sort(), ['body','device_key','id','isArchive','title']);
      return Response.json({code: 200});
    });
    assert.equal(result.status, 201);
    assert.equal(calls, 1);
  });

  test(version + ' honors mute at either level and rejects unknown notifications', async () => {
    const data = {loc_key: 'MESSAGE_TEXT'};
    for (const payload of [{data, silent: true}, {data, custom: {mute: '1'}},
        {data: {...data, silent: 1}}, {data: {...data, custom: {mute: true}}},
        {data: {loc_key: 'READ_HISTORY'}}]) {
      assert.equal((await handle(fixture(version, payload), env, assert.fail)).status, 204);
    }
  });
}
