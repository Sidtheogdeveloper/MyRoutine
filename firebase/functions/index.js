const { onCall, HttpsError } = require('firebase-functions/v2/https');
const { initializeApp } = require('firebase-admin/app');
const { getAuth } = require('firebase-admin/auth');
const { getFirestore, Timestamp } = require('firebase-admin/firestore');
const { createHash, randomUUID } = require('node:crypto');

const { defineSecret } = require('firebase-functions/params');
const { generate } = require('./nemotron');

initializeApp();
const nvidiaKey = defineSecret('NVIDIA_API_KEY');
const db = getFirestore();
const options = {
  region: 'asia-south1',
  enforceAppCheck: process.env.FUNCTIONS_EMULATOR !== 'true',
  maxInstances: 5,
};
const invalid = () => new HttpsError('invalid-argument', 'Invalid request.');
function verified(req) {
  if (!req.auth) throw new HttpsError('unauthenticated', 'Sign in to MyRoutine.');
  if (req.data?.expectedUid !== req.auth.uid) {
    throw new HttpsError('permission-denied', 'The active account changed.');
  }
  if (req.auth.token.email_verified !== true) {
    throw new HttpsError('permission-denied', 'Verify your email first.');
  }
  return req.auth.uid;
}

exports.aiGenerate = onCall({ ...options, secrets: [nvidiaKey], timeoutSeconds: 60 }, async req => {
  const uid = verified(req);
  const prompt = generate.prepare(req.data);
  const day = new Date().toISOString().slice(0, 10);
  const owner = db.doc(`accounts/${uid}`);
  const userQuota = owner.collection('limits').doc(day);
  const globalQuota = db.doc(`aiLimits/${day}`);
  const active = owner.collection('control').doc('ai');
  const config = db.doc('config/ai');
  const lease = randomUUID();
  await db.runTransaction(async tx => {
    const [settings, account, u, g, busy] = await tx.getAll(config, owner, userQuota, globalQuota, active);
    if (settings.get('enabled') !== true || account.get('deleting') === true) {
      throw new HttpsError('failed-precondition', 'NVIDIA AI is disabled for this project.');
    }
    const limit = (field, fallback) => {
      const value = settings.get(field);
      return Number.isSafeInteger(value) && value > 0 ? value : fallback;
    };
    const userCount = u.get('count') || 0;
    const globalCount = g.get('count') || 0;
    if (busy.get('until') > Date.now()) {
      throw new HttpsError('resource-exhausted', 'An AI request is already running.');
    }
    if (userCount >= limit('perUser', 10) || globalCount >= limit('perProject', 200)) {
      throw new HttpsError('resource-exhausted', 'Daily AI limit reached.');
    }
    const expiresAt = Timestamp.fromMillis(Date.now() + 3 * 86400000);
    tx.set(userQuota, { count: userCount + 1, expiresAt });
    tx.set(globalQuota, { count: globalCount + 1, expiresAt });
    tx.set(active, { lease, until: Date.now() + 65000 });
  });
  try {
    return { result: await generate(prompt, nvidiaKey.value(), req.data.operation) };
  } finally {
    await db.runTransaction(async tx => {
      const busy = await tx.get(active);
      if (busy.get('lease') === lease) tx.delete(active);
    }).catch(() => {});
  }
});

const kindPattern = /^(workout|routine|template|bodyweight|water|unlock|claim|setting):[a-zA-Z0-9_.:-]{1,130}$/;
const hash = value => createHash('sha256').update(value).digest('hex');
const chunkSize = 180000;
const maxBytes = 24 * 1024 * 1024;
function recordRef(owner, id) { return owner.collection('records').doc(hash(id)); }

exports.syncCatalog = onCall(options, async (req) => {
  const owner = db.doc(`accounts/${verified(req)}`);
  if ((await owner.get()).get('deleting') === true) throw invalid();
  const after = req.data?.after;
  if (!Number.isSafeInteger(after) || after < 0) throw invalid();
  const result = await owner.collection('records').where('seq', '>', after).orderBy('seq').limit(100).get();
  return { records: result.docs.map(doc => doc.data()) };
});

exports.syncRead = onCall(options, async (req) => {
  const owner = db.doc(`accounts/${verified(req)}`);
  if ((await owner.get()).get('deleting') === true) throw invalid();
  const { id, version, part } = req.data || {};
  if (!kindPattern.test(id) || !/^[a-f0-9]{64}$/.test(version) ||
      !Number.isInteger(part) || part < 0 || part >= Math.ceil(maxBytes / chunkSize)) throw invalid();
  const ref = recordRef(owner, id);
  const meta = await ref.get();
  if (meta.get('version') !== version || part >= meta.get('parts')) {
    throw new HttpsError('aborted', 'Record changed while downloading.');
  }
  const data = await ref.collection('chunks').doc(`${version}-${part}`).get();
  if (!data.exists) throw new HttpsError('data-loss', 'Missing sync data.');
  return { chunk: Buffer.from(data.get('bytes')).toString('base64') };
});

exports.syncStage = onCall(options, async (req) => {
  const owner = db.doc(`accounts/${verified(req)}`);
  const { id, version, part, chunk } = req.data || {};
  if (!kindPattern.test(id) || !/^[a-f0-9]{64}$/.test(version) ||
      !Number.isInteger(part) || part < 0 || part >= Math.ceil(maxBytes / chunkSize) ||
      typeof chunk !== 'string' || chunk.length > chunkSize * 4 / 3 ||
      !/^[A-Za-z0-9+/]+={0,2}$/.test(chunk)) throw invalid();
  const bytes = Buffer.from(chunk, 'base64');
  if (!bytes.length || bytes.length > chunkSize) throw invalid();
  await db.runTransaction(async tx => {
    const account = await tx.get(owner);
    if (account.get('deleting') === true) throw invalid();
    const ref = recordRef(owner, id).collection('chunks').doc(`${version}-${part}`);
    const previous = await tx.get(ref);
    if (previous.exists && !Buffer.from(previous.get('bytes')).equals(bytes)) throw invalid();
    if (!previous.exists) {
      const day = new Date().toISOString().slice(0, 10);
      const daily = account.get('uploadDay') === day ? account.get('uploadBytes') || 0 : 0;
      const total = account.get('storedBytes') || 0;
      if (daily + bytes.length > 128 * 1024 * 1024 || total + bytes.length > 512 * 1024 * 1024) {
        throw new HttpsError('resource-exhausted', 'Cloud upload storage limit reached.');
      }
      tx.create(ref, { bytes });
      tx.set(owner, { uploadDay: day, uploadBytes: daily + bytes.length, storedBytes: total + bytes.length }, { merge: true });
    }
  });
  return {};
});

exports.syncCommit = onCall({ ...options, memory: '512MiB' }, async (req) => {
  const owner = db.doc(`accounts/${verified(req)}`);
  const { id, base, version, parts } = req.data || {};
  if (!kindPattern.test(id) || (base !== null && !/^[a-f0-9]{64}$/.test(base)) ||
      (version !== null && !/^[a-f0-9]{64}$/.test(version)) ||
      !Number.isInteger(parts) || parts < 0 || parts > Math.ceil(maxBytes / chunkSize) ||
      (version === null) !== (parts === 0)) throw invalid();
  const ref = recordRef(owner, id);
  return db.runTransaction(async (tx) => {
    const [account, previous] = await tx.getAll(owner, ref);
    if (account.get('deleting') === true) throw invalid();
    const current = previous.get('version') ?? null;
    if (current === version) return { record: previous.data() ?? null };
    if (current !== base) return { conflict: previous.data() ?? null };
    let length = 0;
    if (parts) {
      const chunks = await tx.getAll(...Array.from({length: parts}, (_, i) =>
        ref.collection('chunks').doc(`${version}-${i}`)));
      if (chunks.some(chunk => !chunk.exists)) throw invalid();
      const digest = createHash('sha256');
      for (const chunk of chunks) {
        const bytes = chunk.get('bytes');
        length += bytes.length;
        digest.update(bytes);
      }
      if (length > maxBytes || digest.digest('hex') !== version) throw invalid();
    }
    const seq = (account.get('seq') || 0) + 1;
    const record = { id, version, parts, seq, length };
    const storedBytes = Math.max(0, (account.get('storedBytes') || 0) - (previous.get('length') || 0));
    tx.set(owner, { seq, storedBytes }, { merge: true });
    tx.set(ref, record);
    if (current !== null && current !== version) {
      for (let part = 0; part < previous.get('parts'); part++) {
        tx.delete(ref.collection('chunks').doc(`${current}-${part}`));
      }
    }
    return { record };
  });
});

// Keep the account deletion fence until its Auth identity is removed.
exports.deleteAccount = onCall({ ...options, timeoutSeconds: 120 }, async (req) => {
  const uid = verified(req);
  if (Date.now() / 1000 - req.auth.token.auth_time > 300) {
    throw new HttpsError('failed-precondition', 'Sign in again to delete your account.');
  }
  const owner = db.doc(`accounts/${uid}`);
  await owner.set({ deleting: true }, { merge: true });
  for (const collection of await owner.listCollections()) await db.recursiveDelete(collection);
  await getAuth().deleteUser(uid);
  // Keep the deletion fence. Existing ID tokens can outlive the deleted Auth user.
  return {};
});
