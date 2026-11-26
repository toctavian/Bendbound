const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs'), ts = require('typescript');
function load(file, imports) {
  const module = { exports: {} };
  const code = ts.transpileModule(fs.readFileSync(file, 'utf8'), { compilerOptions: { module: ts.ModuleKind.CommonJS } }).outputText;
  new Function('require', 'module', 'exports', code)(name => { if (!(name in imports)) throw new Error(name); return imports[name]; }, module, module.exports);
  return module.exports;
}
const limits = load('src/types/groupRide.ts', {});
const clock = load('src/utils/groups/clock.ts', {});
const location = load('src/utils/groups/location.ts', { '@/types/groupRide': limits, './clock': clock });
const upload = load('src/services/groupUpload.ts', { '@/types/groupRide': limits, '@/utils/groups/location': location });
const client = load('src/services/groups/client.ts', {});
const id = 'a'.repeat(64), own = 'own-account', t0 = 1_800_000_000_000;
function harness(t, saved) {
  let now = t0; t.mock.method(Date, 'now', () => now);
  let consumer, listener, state = { account: { id: own }, logoutPending: false }, epoch = 0;
  const room = { version: 1, id, revision: 1, title: 'Ride', expiresAt: t0 + 3600000, state: 'riding', members: [{ userId: own, sharing: !!saved, fix: null }] };
  const database = new Map(); if (saved) database.set('bendbound.group.sharing.v1', JSON.stringify(saved));
  const calls = { sends: [], starts: 0, stops: 0, commands: [] };
  const behavior = { stopOffline: false, status: 200, permitted: true, token: async () => 'proof', write: async () => {} };
  const service = load('src/services/groups/live.ts', {
    'expo-secure-store': { AFTER_FIRST_UNLOCK_THIS_DEVICE_ONLY: 'protected', getItemAsync: async key => database.get(key) ?? null, setItemAsync: async (key, value) => { await behavior.write(); database.set(key, value); }, deleteItemAsync: async key => { database.delete(key); } },
    'expo-location': { getBackgroundPermissionsAsync: async () => ({ granted: behavior.permitted }) },
    '@/services/auth/cognito': { accountSession: { state: () => state, restore: async () => {}, accessToken: () => behavior.token(), subscribe: fn => { listener = fn; } } },
    '@/services/auth/groupSessions': { groupSessionApi: { sampleClock: async (_, __, read) => clock.sampleServerClock(read(), read(), now) } },
    '@/services/groupUpload': { ...upload, createHttpGroupSender: base => upload.createHttpGroupSender(base, async (url, options) => {
      calls.sends.push({ url, options }); return { ok: behavior.status === 200, status: behavior.status, json: async () => behavior.status === 200 ? ({ version: 1, sequence: JSON.parse(options.body).fix.sequence, receivedAt: now }) : ({ error: 'SHARING_NOT_ACTIVE' }) };
    }) },
    '@/services/locationConsumers': { registerSharingConsumer: value => { consumer = value; } },
    '@/services/rideTracking': { startSharingLocationUpdates: async () => { calls.starts++; }, stopSharingLocationUpdates: async () => { calls.stops++; } },
    './lobby': { groupCommand: () => ({ id: `00000000-0000-4000-8000-${String(++epoch).padStart(12, '0')}`, createdAt: now }), readLobby: async () => ({ roomId: id }), roomClient: {
      baseUrl: 'https://groups.test', read: async () => room,
      sharing: async (_, command, enabled) => {
        calls.commands.push({ enabled, command }); if (!enabled && behavior.stopOffline) throw new Error('offline');
        room.members[0].sharing = enabled;
        return { room, lease: enabled ? { roomId: id, deviceEpoch: command.id, expiresAt: room.expiresAt } : null };
      },
    } },
    './client': client, '@/utils/groups/clock': clock,
  });
  return { service, calls, behavior, database, room, consumer: () => consumer,
    time: ms => { now = t0 + ms; }, account: value => { state = value; listener(value); } };
}
const sample = (time, latitude = 51) => ({ timestamp: t0 + time, coords: { latitude, longitude: 0, accuracy: 5, heading: 0, speed: 3 } });
const consent = () => ({ kind: 'active', accountId: own, endpoint: 'https://groups.test', roomId: id, lease: { roomId: id, deviceEpoch: 'old-epoch-00000000000000', expiresAt: t0 + 3600000 } });

test('explicit consent starts shared GPS, uploads only newest fresh fixes, and stops independently', async t => {
  const h = harness(t); await h.service.restoreGroupLive();
  assert.equal(h.consumer().active(), false); assert.equal(h.calls.starts, 0);
  await h.service.enableGroupSharing(); assert.equal(h.calls.starts, 1);
  await h.consumer().locations([sample(-20000, 52), sample(-1000, 51.1), sample(0, 51.2)]);
  assert.equal(h.calls.sends.length, 1);
  const body = JSON.parse(h.calls.sends[0].options.body);
  assert.equal(body.fix.latitude, 51.2); assert.equal(body.fix.capturedAt, t0); assert.equal(body.fix.sequence, 0);
  assert.equal(body.userId, undefined);
  assert.equal([...h.database.values()].some(value => value.includes('latitude')), false);
  await h.service.stopGroupSharing();
  assert.equal(h.consumer().active(), false); assert.equal(h.database.size, 0);
  h.time(10000); await h.consumer().locations([sample(10000)]); assert.equal(h.calls.sends.length, 1);
});
test('offline stop persists a revocation intent, never resumes uploads, and retries with a fresh command after expiry', async t => {
  const h = harness(t); await h.service.enableGroupSharing(); h.behavior.stopOffline = true;
  await h.service.stopGroupSharing();
  assert.equal(h.consumer().active(), false);
  assert.equal(JSON.parse([...h.database.values()][0]).kind, 'stop');
  h.time(130000); h.behavior.stopOffline = false; await h.service.refreshGroupLive();
  assert.equal(h.database.size, 0);
  assert.equal(h.calls.commands.at(-1).command.createdAt, t0 + 130000);
  assert.equal(h.calls.commands.at(-1).enabled, false);
});
test('cold background delivery stays off until an explicit new start, with no old sequence replay', async t => {
  const saved = consent(), h = harness(t, saved);
  await h.consumer().locations([sample(-20000), sample(0)]);
  assert.equal(h.consumer().active(), false); assert.equal(h.calls.sends.length, 0);
  await h.service.enableGroupSharing(); await h.consumer().locations([sample(0)]);
  assert.equal(h.consumer().active(), true);
  const fix = JSON.parse(h.calls.sends[0].options.body).fix;
  assert.notEqual(fix.sessionEpoch, saved.lease.deviceEpoch); assert.equal(fix.sequence, 0); assert.equal(fix.capturedAt, t0);
});
test('server-removed consent is never silently re-enabled on cold launch', async t => {
  const h = harness(t, consent()); h.room.members[0].sharing = false;
  await h.service.restoreGroupLive();
  assert.equal(h.calls.commands.length, 0); assert.equal(h.consumer().active(), false); assert.equal(h.database.size, 0);
});
test('sign-out during token refresh prevents publication and clears local sharing', async t => {
  const h = harness(t); await h.service.enableGroupSharing();
  let resolve; h.behavior.token = () => new Promise(r => { resolve = r; });
  const pending = h.consumer().locations([sample(0)]);
  await new Promise(r => setImmediate(r));
  h.account({ account: null, logoutPending: true }); resolve('old-token'); await pending;
  assert.equal(h.calls.sends.length, 0); assert.equal(h.consumer().active(), false); assert.equal(h.database.size, 0);
});
test('sign-out while consent persistence is pending cannot revive GPS after logout', async t => {
  const h = harness(t); let release, entered;
  const writing = new Promise(resolve => { entered = resolve; });
  h.behavior.write = () => { entered(); return new Promise(resolve => { release = resolve; }); };
  const pending = h.service.enableGroupSharing(); await writing;
  h.account({ account: null, logoutPending: true }); release();
  await assert.rejects(pending, /session changed/);
  assert.equal(h.calls.starts, 0); assert.equal(h.consumer().active(), false); assert.equal(h.database.size, 0);
});
test('server publication denial stops the epoch and revokes its saved consent', async t => {
  const h = harness(t); await h.service.enableGroupSharing(); h.behavior.status = 403;
  await h.consumer().locations([sample(0)]); await new Promise(r => setImmediate(r));
  assert.equal(h.consumer().active(), false); assert.equal(h.database.size, 0);
  assert.equal(h.calls.commands.at(-1).enabled, false);
});
test('Always permission is checked before changing server sharing consent', async t => {
  const h = harness(t); h.behavior.permitted = false;
  await assert.rejects(h.service.enableGroupSharing(), /Always/); assert.equal(h.calls.commands.length, 0); assert.equal(h.calls.starts, 0);
});

const peers = load('src/utils/groups/peers.ts', { './clock': clock, './location': location, '@/data/motorcycles': { motorcycleTypeOrDefault: value => value } });
test('peer map excludes self, non-sharing/expired/hidden fixes, uses original position and marks stale/offline honestly', () => {
  const reading = { wallTimeMs: t0, monotonicTimeMs: 1000 }, calibration = clock.sampleServerClock(reading, reading, t0);
  const fix = { latitude: 51, longitude: 0, accuracyM: 5, capturedAt: t0, receivedAt: t0, sessionEpoch: 'a'.repeat(32), sequence: 0, headingDeg: 90, speedMps: 3 };
  const member = { userId: 'peer', sharing: true, fix, displayName: 'Peer', motorcycleType: 'sports' };
  const room = { state: 'riding', expiresAt: t0 + 3600000, members: [member, { ...member, userId: own }, { ...member, userId: 'off', sharing: false }] };
  assert.equal(peers.groupMapPeers(room, own, calibration, reading).length, 1);
  assert.deepEqual(peers.groupMapPeers(room, own, calibration, reading)[0].point, { latitude: 51, longitude: 0 });
  const older = age => ({ ...member, fix: { ...fix, capturedAt: t0 - age, receivedAt: t0 - age } });
  room.members = [older(21000)]; assert.equal(peers.groupMapPeers(room, own, calibration, reading)[0].freshness, 'stale');
  room.members = [older(60000)]; assert.equal(peers.groupMapPeers(room, own, calibration, reading)[0].freshness, 'offline');
  room.members = [older(300000)]; assert.equal(peers.groupMapPeers(room, own, calibration, reading).length, 0);
  room.members = [member]; assert.equal(peers.groupMapPeers(room, own, null, reading).length, 0);
});

test('a non-sharing viewer cannot retain another account’s peer snapshot after logout or account change', async t => {
  const h = harness(t); await h.service.restoreGroupLive();
  assert.equal(h.service.groupLiveState().room.id, id);
  assert.equal(h.service.groupLiveState().sharing, false);
  h.account({ account: { id: 'different-account' }, logoutPending: false });
  assert.equal(h.service.groupLiveState().room, null);
  assert.equal(h.service.groupLiveState().clock, null);
});
