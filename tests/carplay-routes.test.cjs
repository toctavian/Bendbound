const { test } = require('node:test');
const assert = require('node:assert/strict');
const ts = require('typescript');
const { readFileSync } = require('node:fs');
const code = ts.transpileModule(readFileSync('src/services/carplay/routes.ts', 'utf8'), { compilerOptions: { module: ts.ModuleKind.CommonJS } }).outputText;
const mod = { exports: {} };
new Function('require', 'module', 'exports', code)(require, mod, mod.exports);
const { carPlayRoute, carPlayLibrary } = mod.exports;
const draft = () => ({ title: 'Test route', profile: 'winding', curves: 1, durationMin: 10, distanceKm: 2,
  route: [{ latitude: 51, longitude: 0 }, { latitude: 51.001, longitude: 0 }, { latitude: 51.002, longitude: 0 }],
  maneuvers: [{ type: 1, instruction: 'Head north', beginShapeIndex: 0, endShapeIndex: 1 }, { type: 15, instruction: 'Turn left', beginShapeIndex: 1, endShapeIndex: 2 }, { type: 4, instruction: 'Arrive', beginShapeIndex: 2, endShapeIndex: 2 }] });
test('GPX-only routes cannot be presented as turn-by-turn CarPlay routes', () => {
  assert.equal(carPlayRoute({ ...draft(), maneuvers: undefined }), null);
});
test('rejects malformed maneuver indices and unordered maneuvers', () => {
  const bad = draft(); bad.maneuvers[1].beginShapeIndex = 500;
  assert.equal(carPlayRoute(bad), null);
  const unordered = draft(); unordered.maneuvers.reverse();
  assert.equal(carPlayRoute(unordered), null);
});
test('invalid coordinates and nonpositive durations never reach the native map', () => {
  assert.equal(carPlayRoute({ ...draft(), durationMin: 0 }), null);
  const invalid = draft(); invalid.route[1].latitude = NaN;
  assert.equal(carPlayRoute(invalid), null);
});
test('route identity survives phone/native round-trip but changes with the route', () => {
  const route = carPlayRoute(draft());
  assert.equal(carPlayRoute({ ...route, curves: 0 }).id, route.id);
  assert.notEqual(carPlayRoute({ ...draft(), title: 'Other' }).id, route.id);
});
test('library deduplicates active and saved routes and excludes recordings', () => {
  const route = draft();
  const saved = { ...route, id: 'saved', saved: true, completed: false };
  assert.equal(carPlayLibrary([saved], route).length, 1);
  assert.equal(carPlayLibrary([{ ...saved, recording: { segments: [] } }, { ...saved, saved: false }], null).length, 0);
});

test('a zero-length geometry is rejected even when a saved distance claims otherwise', () => {
  const route = draft(); route.route = [route.route[0], route.route[0], route.route[0]];
  assert.equal(carPlayRoute(route), null);
});

test('native search identity survives recording persistence and synchronization', () => {
  const native = { ...draft(), id: 'carplay-test-session', carPlayId: 'carplay-test-session' };
  const recorded = JSON.parse(JSON.stringify({ ...native, curves: 0 }));
  const sync = carPlayRoute(recorded);
  assert.equal(sync.id, native.id);
  assert.equal(sync.carPlayId, native.id);
  assert.equal(carPlayRoute(JSON.parse(JSON.stringify(sync))).id, native.id);
  assert.equal(carPlayLibrary([], recorded)[0].id, native.id);
  assert.equal(carPlayRoute({ ...native, maneuvers: [] }), null);
});
