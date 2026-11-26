const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs'), ts = require('typescript');
const moduleUnderTest = { exports: {} };
new Function('module', 'exports', ts.transpileModule(fs.readFileSync('src/services/carplay/groups.ts', 'utf8'), { compilerOptions: { module: ts.ModuleKind.CommonJS } }).outputText)(moduleUnderTest, moduleUnderTest.exports);
const { createCarPlayGroupBridge } = moduleUnderTest.exports;
const flush = () => new Promise(resolve => setImmediate(resolve));
function harness() {
  const room = { id: 'a'.repeat(64), revision: 1, expiresAt: Date.now() + 3600000, state: 'riding', members: [{ userId: 'own' }] };
  const current = { accountId: 'own', logoutPending: false, room };
  const sends = [], behavior = { token: async () => 'short-lived-access', refresh: async () => {} };
  const bridge = createCarPlayGroupBridge({ endpoint: 'https://rooms.test', sessionEndpoint: 'https://sessions.test', state: () => current,
    token: () => behavior.token(), refresh: () => behavior.refresh(), send: async json => { sends.push(JSON.parse(json)); } });
  return { bridge, current, sends, behavior, connect: () => bridge.context({ connected: true, groupConnectionId: 'connection-1', groupRevision: 4 }) };
}
test('CarPlay receives only ephemeral read authorization; viewing does not request location permission or start sharing', async () => {
  const h = harness(); h.connect(); await flush();
  assert.equal(h.sends.length, 1); assert.equal(h.sends[0].revision, 5);
  assert.equal(h.sends[0].access.accessToken, 'short-lived-access');
  assert.equal(h.sends[0].access.ownId, 'own');
  assert.equal(h.sends[0].access.roomId, 'a'.repeat(64));
  assert.equal(h.sends[0].access.members, undefined); assert.equal(h.sends[0].access.refreshToken, undefined);
  await h.bridge.update(); assert.equal(h.sends.length, 1);
});
test('logout clears native access immediately, even while token refresh is pending', async () => {
  const h = harness(); let finish;
  h.behavior.token = () => new Promise(resolve => { finish = resolve; });
  h.connect(); await flush();
  h.current.accountId = undefined; h.current.logoutPending = true;
  await h.bridge.update();
  assert.equal(h.sends.at(-1).access, null);
  finish('old-user-token'); await flush();
  assert.equal(h.sends.some(value => value.access?.accessToken === 'old-user-token'), false);
});
test('leave, absent membership, room end and disconnect clear the group without touching phone consent', async () => {
  for (const change of [h => h.current.room = null, h => h.current.room.members = [], h => h.current.room.state = 'ended']) {
    const h = harness(); h.connect(); await flush(); change(h); await h.bridge.update();
    assert.equal(h.sends.at(-1).access, null);
  }
  const h = harness(); h.connect(); await flush();
  h.bridge.context({ connected: false, groupConnectionId: 'connection-1', groupRevision: 5 }); await flush();
  assert.equal(h.sends.at(-1).access, null);
});
test('superseded room/account and a disconnected scene cannot receive a late credential result', async () => {
  const h = harness(); let finish;
  h.behavior.token = () => new Promise(resolve => { finish = resolve; }); h.connect(); await flush();
  h.bridge.dispose(); finish('old-scene-token'); await flush();
  assert.equal(h.sends.some(value => value.access?.accessToken === 'old-scene-token'), false);
  assert.equal(h.sends.at(-1).access, null);
});
test('connection revision advances native clears beyond earlier in-flight access writes', async () => {
  const h = harness(); h.connect(); await flush();
  h.current.accountId = undefined; await h.bridge.update();
  assert.ok(h.sends[1].revision > h.sends[0].revision);
  assert.equal(h.sends[1].connectionId, h.sends[0].connectionId);
});
