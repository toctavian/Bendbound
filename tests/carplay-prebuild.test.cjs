const assert = require('node:assert/strict');
const { test } = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const source = fs.readFileSync(path.join(__dirname, '../plugins/withCarPlaySceneSupport.js'), 'utf8');
function apply(manifest) {
  const mod = { modResults: { UIApplicationSceneManifest: manifest, CFBundleVersion: '11' } };
  const plugin = { exports: {} };
  new Function('require', 'module', source)(() => ({ withInfoPlist: (_, action) => action(mod) }), plugin);
  return plugin.exports({}).modResults;
}
function ownedManifest() {
  return { UIApplicationSupportsMultipleScenes: false, UISceneConfigurations: {
    UIWindowSceneSessionRoleApplication: [{ UISceneConfigurationName: 'Default Configuration', UISceneDelegateClassName: '$(PRODUCT_MODULE_NAME).BendboundPhoneSceneDelegate' }],
    CPTemplateApplicationSceneSessionRoleApplication: [{ UISceneConfigurationName: 'CarPlay', UISceneClassName: 'CPTemplateApplicationScene', UISceneDelegateClassName: '$(PRODUCT_MODULE_NAME).BendboundCarPlaySceneDelegate' }],
  } };
}
test('repeat prebuild releases only Bendbound’s existing manifest for Expo to regenerate', () => {
  const result = apply(ownedManifest());
  assert.equal(result.UIApplicationSceneManifest, undefined);
  assert.equal(result.CFBundleVersion, '11');
});
test('scene compatibility preserves unfamiliar scene configurations', () => {
  for (const alter of [
    m => { m.UISceneConfigurations.OtherSceneRole = []; },
    m => { m.UIApplicationSupportsMultipleScenes = true; },
    m => { m.UISceneConfigurations.UIWindowSceneSessionRoleApplication[0].UISceneDelegateClassName = 'OtherDelegate'; },
    m => { m.UISceneConfigurations.UIWindowSceneSessionRoleApplication[0].UISceneStoryboardFile = 'Custom'; },
  ]) {
    const manifest = ownedManifest(); alter(manifest);
    assert.equal(apply(manifest).UIApplicationSceneManifest, manifest);
  }
  assert.equal(apply(undefined).UIApplicationSceneManifest, undefined);
});
test('scene plugin ordering runs compatibility before Expo and restores CarPlay last', () => {
  const plugins = require('../app.json').expo.plugins.map(p => Array.isArray(p) ? p[0] : p);
  assert.ok(plugins.indexOf('./plugins/withCarPlay') < plugins.indexOf('expo-build-properties'));
  assert.ok(plugins.indexOf('expo-build-properties') < plugins.indexOf('./plugins/withCarPlaySceneSupport'));
});

test('native CarPlay receives the same build-time routing configuration as the phone', () => {
  const plugin = { exports: {} };
  const mod = { modResults: {} };
  const configPlugins = {
    withInfoPlist: (config, action) => { action(mod); return config; },
    withEntitlementsPlist: config => config,
    withPodfile: config => config,
    withXcodeProject: config => config,
  };
  new Function('require', 'module', 'process', fs.readFileSync(path.join(__dirname, '../plugins/withCarPlay.js'), 'utf8'))(
    name => name === 'expo/config-plugins' ? configPlugins : require(name), plugin,
    { env: { EXPO_PUBLIC_ROUTING_URL: ' https://routing.example.test/// ', EXPO_PUBLIC_ROUTING_TOKEN: ' fixture-token ' } });
  plugin.exports({});
  assert.deepEqual(mod.modResults.BendboundCarPlayRouting, { url: 'https://routing.example.test', token: 'fixture-token' });
});

function addDashboard(manifest) {
  manifest.CPSupportsDashboardNavigationScene = true;
  manifest.UISceneConfigurations.CPTemplateApplicationDashboardSceneSessionRoleApplication = [{
    UISceneConfigurationName: 'CarPlay Dashboard',
    UISceneClassName: 'CPTemplateApplicationDashboardScene',
    UISceneDelegateClassName: '$(PRODUCT_MODULE_NAME).BendboundCarPlayDashboardSceneDelegate',
  }];
  return manifest;
}
test('repeat prebuild adopts the owned Dashboard manifest and preserves foreign Dashboard scenes', () => {
  assert.equal(apply(addDashboard(ownedManifest())).UIApplicationSceneManifest, undefined);
  for (const alter of [
    m => { m.CPSupportsDashboardNavigationScene = false; },
    m => { m.UISceneConfigurations.CPTemplateApplicationDashboardSceneSessionRoleApplication[0].UISceneDelegateClassName = 'OtherDelegate'; },
    m => { m.UISceneConfigurations.CPTemplateApplicationDashboardSceneSessionRoleApplication[0].UISceneStoryboardFile = 'Custom'; },
  ]) {
    const manifest = addDashboard(ownedManifest()); alter(manifest);
    assert.equal(apply(manifest).UIApplicationSceneManifest, manifest);
  }
});
test('CarPlay plugin registers a Dashboard scene alongside phone and full-screen scenes', () => {
  const plugin = { exports: {} };
  const mod = { modResults: {} };
  const configPlugins = {
    withInfoPlist: (config, action) => { action(mod); return config; },
    withEntitlementsPlist: config => config,
    withPodfile: config => config,
    withXcodeProject: config => config,
  };
  new Function('require', 'module', fs.readFileSync(path.join(__dirname, '../plugins/withCarPlay.js'), 'utf8'))(
    name => name === 'expo/config-plugins' ? configPlugins : require(name), plugin);
  plugin.exports({});
  const manifest = mod.modResults.UIApplicationSceneManifest;
  assert.equal(manifest.CPSupportsDashboardNavigationScene, true);
  assert.equal(Object.keys(manifest.UISceneConfigurations).length, 3);
  assert.deepEqual(manifest, addDashboard(ownedManifest()));
  assert.equal(apply(manifest).UIApplicationSceneManifest, undefined);
});
