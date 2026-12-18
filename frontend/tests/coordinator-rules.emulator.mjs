// Run against the local demo Firestore emulator with the coordinator rules loaded.
import assert from 'node:assert/strict';
import { initializeApp } from 'firebase/app';
import { connectFirestoreEmulator, doc, getDoc, getFirestore, serverTimestamp, setDoc, terminate } from 'firebase/firestore';

const projectId = 'demo-yellowbird';
const base = 'http://127.0.0.1:8187/v1/projects/' + projectId + '/databases/(default)/documents';
const seed = await fetch(base + '/coordinator_views/c1', {
  method: 'PATCH', headers: { Authorization: 'Bearer owner', 'Content-Type': 'application/json' },
  body: JSON.stringify({ fields: { is_active: { booleanValue: true }, bus: { mapValue: { fields: {
    id: { stringValue: 'bus-A' }, school_id: { stringValue: 'school-A' },
  } } } } }),
});
assert.equal(seed.status, 200);
const clients = [];
function client(uid, role) {
  const db = getFirestore(initializeApp({ projectId, apiKey: 'demo', appId: 'demo' }, uid));
  connectFirestoreEmulator(db, '127.0.0.1', 8187, { mockUserToken: { sub: uid, role, school_id: 'school-A' } });
  clients.push(db);
  return db;
}
try {
  const db = client('c1', 'bus_coordinator');
  const other = client('c2', 'bus_coordinator');
  const path = 'coordinator_views/c1/submissions/' + '1'.repeat(32);
  const proposal = { bus_id: 'bus-A', name: 'Route A', submitted_at: serverTimestamp(), stops: [{name:'Park',latitude:10,longitude:20}] };
  assert.ok((await getDoc(doc(db, 'coordinator_views/c1'))).exists());
  await setDoc(doc(db, path), proposal);
  assert.ok((await getDoc(doc(db, path))).exists());
  await assert.rejects(setDoc(doc(db, path), proposal), { code: 'permission-denied' });
  await assert.rejects(getDoc(doc(other, path)), { code: 'permission-denied' });
  await assert.rejects(setDoc(doc(db, path.replaceAll('1111','2222')), {...proposal,bus_id:'bus-B'}), {code:'permission-denied'});
  console.log('Coordinator submission, immutability, ownership and bus scope passed.');
} finally {
  await Promise.all(clients.map(terminate));
}
