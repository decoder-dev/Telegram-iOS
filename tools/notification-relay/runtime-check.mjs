import {createECDH,randomBytes} from 'node:crypto';
import {encrypt} from 'http_ece';
import assert from 'node:assert/strict';
const client=createECDH('prime256v1'),sender=createECDH('prime256v1');
const dh=client.generateKeys(),authSecret=randomBytes(16),id='a'.repeat(32);
sender.generateKeys();
const routes=JSON.stringify({[id]:{privateKey:client.getPrivateKey('base64url'),auth:authSecret.toString('base64url'),bark:'fixture'}});
const body=encrypt(Buffer.from('{"silent":true}'),{dh,authSecret,privateKey:sender,version:'aes128gcm'});
const {unstable_dev}=await import('wrangler');
const worker=await unstable_dev('worker.mjs',{vars:{ROUTES:routes},experimental:{disableExperimentalWarning:true},local:true});
try {
 const response=await worker.fetch('/p/'+id,{method:'POST',body});
 console.log('Workerd silent push',response.status);
 assert.equal(response.status,204);
} finally { await worker.stop(); }
