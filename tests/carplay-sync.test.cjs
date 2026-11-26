const { test } = require('node:test');
const assert = require('node:assert/strict');
const ts = require('typescript');
const { readFileSync } = require('node:fs');
function load(path, imports = {}) {
  const source = ts.transpileModule(readFileSync(path, 'utf8'), { compilerOptions: { module: ts.ModuleKind.CommonJS } }).outputText;
  const mod = { exports: {} };
  new Function('require', 'module', 'exports', source)(name => imports[name] ?? require(name), mod, mod.exports);
  return mod.exports;
}
const { carPlayRoute } = load('src/services/carplay/routes.ts');
const sample = (title = 'Test') => ({ title, profile: 'fast', curves: 0, distanceKm: 1, durationMin: 2,
  route: [{ latitude: 51, longitude: 0 }, { latitude: 51.001, longitude: 0 }],
  maneuvers: [{ type: 4, instruction: 'Arrive', beginShapeIndex: 1, endShapeIndex: 1, bearingAfter: 10 }] });
const flush = () => new Promise(resolve => setImmediate(resolve));
function harness(t, state, { existing = null, permitted = true, motorcycle = 'adventure', requestHandler = async () => ({ places: [] }) } = {}) {
  let active = existing;
  const starts = [], errors = [], snapshots = [], libraries = [], saved = [], settings = [], ended = [];
  let cleanup, poll;
  const replies = [];
  t.mock.method(global, 'setInterval', fn => { poll = fn; return 123; });
  t.mock.method(global, 'clearInterval', () => {});
  const native = {
    getState: async () => JSON.stringify(state),
    syncRide: async (json, revision) => snapshots.push({ ...JSON.parse(json), revision }),
    setLibrary: async json => libraries.push(JSON.parse(json)),
    completeRequest: async (id, json) => { replies.push({ id, ...JSON.parse(json) }); if (state.request?.id === id) delete state.request; },
    reportError: async message => errors.push(message),
    addListener: () => ({ remove() {} }),
  };
  const app = { ready: true, tours: [], activeRoute: null, settings: { voiceGuidance: true, routeColor: 'red', motorcycleType: motorcycle },
    setActiveRoute: route => { app.activeRoute = route; }, saveTour: tour => saved.push(tour), updateSettings: value => settings.push(value) };
  const { useCarPlay } = load('src/hooks/useCarPlay.ts', {
    react: { useRef: value => ({ current: value }), useEffect: fn => { const result = fn(); if (result) cleanup = result; } },
    'expo-location': { getBackgroundPermissionsAsync: async () => ({ granted: permitted }) },
    '@/state/AppProvider': { useApp: () => app },
    '@/services/rideStore': { readRideState: () => ({ active }) },
    '@/services/rideTracking': {
      recoverRide: async () => active,
      startRide: async (mode, route) => { starts.push(route); active = { mode, route, session: { activeSince: 1 } }; },
      pauseRide: async () => { if (active) active.session.activeSince = null; },
      resumeRide: async () => { if (active) active.session.activeSince = 1; },
      endRide: async discard => { ended.push(discard); active = null; return discard ? null : { id: 'recorded' }; },
    },
    '@/services/carplay/search': { executeCarPlayRequest: requestHandler },
    '@/services/carplay/groups': load('src/services/carplay/groups.ts'),
    '@/services/groups/live': { groupLiveState: () => ({ room: null }), subscribeGroupLive: () => () => {}, refreshGroupLive: async () => {} },
    '@/services/auth/cognito': { accountSession: { state: () => ({ account: null }), accessToken: async () => '', subscribe: () => () => {} } },
    '@/services/auth/groupSessions': { groupSessionApi: null },
    '@/services/groups/lobby': { roomClient: null },
    '@/services/carplay/native': { carPlay: native, setCarPlayConnected() {} },
    '@/services/carplay/routes': load('src/services/carplay/routes.ts'),
    '@/data/routeColors': { routeColors: { red: { value: '#ec3347' } } },
    '@/utils/mapStyle': load('src/utils/mapStyle.ts'),
    '@/theme': load('src/theme.ts'),
    '@/data/motorcycles': load('src/data/motorcycles.ts'),
  });
  useCarPlay();
  t.after(() => cleanup?.());
  return { starts, errors, snapshots, libraries, saved, settings, ended, app, replies, poll: () => poll(), dispose: () => cleanup?.() };
}
const carState = (command, extra = {}) => ({ connected: true, revision: 1, command, paused: false, voice: true, ...extra });
test('vehicle start establishes the shared recorder and acknowledges its revision', async t => {
  const route = carPlayRoute(sample());
  const h = harness(t, carState('start', { route })); await flush();
  assert.equal(h.starts.length, 1); assert.equal(h.errors.length, 0);
  assert.equal(h.snapshots[0].route.id, route.id); assert.equal(h.snapshots[0].revision, 1);
  assert.deepEqual(JSON.parse(h.libraries[0].mapStyleJSON), load('src/utils/mapStyle.ts').rideMapStyle);
  assert.deepEqual(h.libraries[0].appearance, load('src/theme.ts').colors);
  assert.equal(h.libraries[0].motorcycle, 'adventure');
});
test('vehicle cannot overwrite an existing different ride', async t => {
  const existing = { mode: 'navigation', route: sample('Original'), session: { activeSince: 1 } };
  const h = harness(t, carState('start', { route: carPlayRoute(sample('Other')) }), { existing }); await flush();
  assert.equal(h.starts.length, 0); assert.equal(h.errors.length, 1);
  assert.equal(h.snapshots[0].route.title, 'Original');
});
test('permission failure does not leave a pretend active CarPlay recording', async t => {
  const h = harness(t, carState('start', { route: carPlayRoute(sample()) }), { permitted: false }); await flush();
  assert.equal(h.starts.length, 0); assert.match(h.errors[0], /Always/);
  assert.equal(h.snapshots[0].route, null);
});
test('car mute is not immediately overwritten by the previous phone preference', async t => {
  const h = harness(t, carState('voice', { voice: false })); await flush();
  assert.equal(h.settings[0].voiceGuidance, false); assert.equal(h.libraries[0].voice, false);
});
test('end from the vehicle saves via the existing ride handoff', async t => {
  const h = harness(t, carState('end'), { existing: { mode: 'navigation', route: sample(), session: { activeSince: 1 } } }); await flush();
  assert.deepEqual(h.ended, [false]); assert.equal(h.saved[0].id, 'recorded'); assert.equal(h.app.activeRoute, null); assert.equal(h.snapshots[0].route, null);
});

test('discard from the vehicle stops the active test ride without adding a saved tour', async t => {
  const h = harness(t, carState('discard'), { existing: { mode: 'navigation', route: sample(), session: { activeSince: 1 } } }); await flush();
  assert.deepEqual(h.ended, [true]); assert.equal(h.saved.length, 0); assert.equal(h.app.activeRoute, null); assert.equal(h.snapshots[0].route, null);
});

test('CarPlay receives the selected phone motorcycle with its shared palette', async t => {
  const h = harness(t, carState('none'), { motorcycle: 'funventure' }); await flush();
  assert.equal(h.libraries[0].motorcycle, 'funventure');
  assert.equal(h.libraries[0].appearance.charcoal, '#17181b');
  assert.equal(h.libraries[0].appearance.action, '#149ed0');
});

test('slow CarPlay requests run without blocking recorder synchronization and are not duplicated', async t => {
 let resolve, calls=0;
 const state=carState('none',{request:{id:'lookup',kind:'search',query:'Cafe',center:{latitude:51,longitude:0}}});
 const h=harness(t,state,{requestHandler:()=>{calls++;return new Promise(r=>{resolve=r;});}});
 await flush();assert.equal(calls,1);assert.equal(h.snapshots.length,1);
 await h.poll();assert.equal(calls,1);assert.equal(h.snapshots.length,2);
 resolve({places:[]});await flush();assert.equal(h.replies[0].id,'lookup');
});
test('superseded and disconnected CarPlay searches cannot publish stale results', async t => {
 const resolutions=[];
 const state=carState('none',{request:{id:'old',kind:'search',query:'Cafe',center:{latitude:51,longitude:0}}});
 const h=harness(t,state,{requestHandler:(_request,_settings,signal)=>new Promise(resolve=>resolutions.push({resolve,signal}))});
 await flush();state.request={...state.request,id:'new'};await h.poll();
 assert.equal(resolutions[0].signal.aborted,true);
 resolutions[0].resolve({places:[{name:'Old'}]});await flush();assert.equal(h.replies.length,0);
 state.connected=false;await h.poll();assert.equal(resolutions[1].signal.aborted,true);
 resolutions[1].resolve({places:[]});await flush();assert.equal(h.replies.length,0);
});
test('CarPlay request failures are returned to the correct request', async t => {
 const h=harness(t,carState('none',{request:{id:'failed',kind:'route'}}),{requestHandler:async()=>{throw new Error('No road route');}});
 await flush();assert.deepEqual(h.replies,[{id:'failed',error:'No road route'}]);
});
