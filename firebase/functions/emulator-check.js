const { createHash } = require('node:crypto');
const assert = require('node:assert/strict');
const { initializeApp } = require('firebase-admin/app');
const { getAuth } = require('firebase-admin/auth');

const projectId = 'demo-myroutine';
if (!process.env.FIREBASE_AUTH_EMULATOR_HOST || !process.env.FIRESTORE_EMULATOR_HOST) {
  throw new Error('This check requires Firebase emulators.');
}
initializeApp({ projectId });
const authBase = 'http://' + process.env.FIREBASE_AUTH_EMULATOR_HOST;
const root = 'http://127.0.0.1:5001/' + projectId + '/asia-south1/';
async function user(emailVerified) {
  const email = `test-${crypto.randomUUID()}@example.test`;
  const password = 'synthetic-only-password';
  const account = await getAuth().createUser({ email, password, emailVerified });
  const response = await fetch(authBase + '/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=demo-key', {
    method: 'POST', headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ email, password, returnSecureToken: true }),
  });
  assert.equal(response.ok, true);
  return { uid: account.uid, token: (await response.json()).idToken };
}
async function call(name, account, data, status = 200) {
  const response = await fetch(root + name, {
    method: 'POST', headers: { 'content-type': 'application/json', Authorization: 'Bearer ' + account.token },
    body: JSON.stringify({data: {expectedUid: account.uid, ...data}}),
  });
  const body = await response.json();
  assert.equal(response.status, status, JSON.stringify(body));
  return body.result;
}
async function main() {
  const a = await user(true), b = await user(true), unverified = await user(false);
  await call('syncCatalog', unverified, {after:0}, 403);
  await call('syncCatalog', a, {expectedUid:b.uid, after:0}, 403);
  const id = 'workout:77';
  const bytes = Buffer.from(JSON.stringify({route: 'x'.repeat(400000)}));
  const version = createHash('sha256').update(bytes).digest('hex');
  const upload = part => call('syncStage',a,{id,version,part,chunk:bytes.subarray(part * 180000,(part + 1) * 180000).toString('base64')});
  await upload(0);
  assert.deepEqual((await call('syncCatalog',a,{after:0})).records,[]);
  await call('syncCommit', a, {id,version,parts:3,base:null},400);
  await upload(0);
  await upload(1);
  await upload(2);
  const saved = await call('syncCommit',a,{id,version,parts:3,base:null});
  assert.equal(saved.record.seq,1);
  assert.equal((await call('syncCommit',a,{id,version,parts:3,base:null})).record.seq,1);
  assert.equal((await call('syncRead',a,{id,version,part:2})).chunk,bytes.subarray(360000).toString('base64'));
  assert.deepEqual((await call('syncCatalog',b,{after:0})).records,[]);
  await call('syncRead',b,{id,version,part:0},409);
  assert.equal((await call('syncCommit',a,{id,version:null,parts:0,base:null})).conflict.version,version);
  await call('syncCommit',a,{id,version:null,parts:0,base:version});
  assert.equal((await call('syncCatalog',a,{after:1})).records[0].version,null);
  await call('deleteAccount',a,{});
  await call('syncCatalog',a,{after:0},400);
  console.log('Verified staged route import, retry, deletion, conflict and account isolation.');
}
main().catch(error => { console.error(error); process.exitCode=1; });
