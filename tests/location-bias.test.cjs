const { test } = require('node:test');
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const ts = require('typescript');
const code = ts.transpileModule(readFileSync('src/hooks/useLocationBias.ts', 'utf8'), { compilerOptions: { module: ts.ModuleKind.CommonJS } }).outputText;
const flush = () => new Promise(resolve => setImmediate(resolve));
const point = { latitude: 53.48, longitude: -2.24 };
const fresh = { latitude: 53.49, longitude: -2.25 };
function harness({ granted = true, enabled = true, cached = point, lookup = async () => ({ coords: fresh }) } = {}) {
  let value = null, cleanup, onState, requests = 0, cacheReads = 0;
  const permission = { granted };
  const mod = { exports: {} };
  new Function('require', 'module', 'exports', code)(name => ({
    react: { useRef: value => ({ current: value }), useCallback: fn => fn, useState: () => [value, next => { value = next; }], useEffect: fn => { cleanup = fn(); } },
    'react-native': { AppState: { addEventListener: (_, fn) => { onState = fn; return { remove() {} }; } } },
    'expo-location': {
      Accuracy: { Balanced: 3 }, getForegroundPermissionsAsync: async () => permission,
      hasServicesEnabledAsync: async () => enabled,
      getLastKnownPositionAsync: async options => { cacheReads++; assert.equal(options.maxAge, 60000); return cached ? { coords: cached } : null; },
      getCurrentPositionAsync: async () => { requests++; return lookup(); },
    },
  })[name], mod, mod.exports);
  const [, update] = mod.exports.useLocationBias();
  return { get value() { return value; }, get requests() { return requests; }, get cacheReads() { return cacheReads; }, update, permission, state: next => onState(next), cleanup: () => cleanup() };
}
test('enabled location provides a quick cached bias then refreshes the current position', async () => {
  let resolve;
  const h = harness({ lookup: () => new Promise(r => { resolve = r; }) });
  await flush(); assert.deepEqual(h.value, point);
  resolve({ coords: fresh }); await flush(); assert.deepEqual(h.value, fresh);
  h.cleanup();
});
test('disabled permission or services never requests coordinates or prompts for permission', async () => {
  for (const options of [{ granted: false }, { enabled: false }]) {
    const h = harness(options); await flush();
    assert.equal(h.value, null); assert.equal(h.requests, 0); assert.equal(h.cacheReads, 0); h.cleanup();
  }
});
test('permission enabled in Settings is picked up when returning to the app', async () => {
  const h = harness({ granted: false }); await flush(); assert.equal(h.value, null);
  h.permission.granted = true; h.state('active'); await flush(); assert.deepEqual(h.value, fresh);
  h.permission.granted = false; h.state('active'); await flush(); assert.equal(h.value, null); h.cleanup();
});
test('late lookups cannot overwrite manual location or publish after unmount', async () => {
  for (const cancel of ['manual', 'unmount', 'background']) {
    let resolve;
    const h = harness({ cached: null, lookup: () => new Promise(r => { resolve = r; }) });
    await flush();
    if (cancel === 'manual') h.update(point);
    else if (cancel === 'unmount') h.cleanup();
    else h.state('background');
    resolve({ coords: fresh }); await flush();
    assert.deepEqual(h.value, cancel === 'manual' ? point : null);
    h.cleanup();
  }
});
test('GPS failure leaves a usable cached bias and invalid coordinates are ignored', async () => {
  const h = harness({ lookup: async () => { throw new Error('No fix'); } });
  await flush(); assert.deepEqual(h.value, point); h.cleanup();
  const invalid = harness({ cached: null, lookup: async () => ({ coords: { latitude: NaN, longitude: 190 } }) });
  await flush(); assert.equal(invalid.value, null); invalid.cleanup();
});
