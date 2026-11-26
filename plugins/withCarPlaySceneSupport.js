const { withInfoPlist } = require('expo/config-plugins');

// Register after expo-build-properties: Info.plist mods run in reverse plugin
// order. On repeat prebuilds, let Expo adopt the phone lifecycle first, then
// withCarPlay restores our phone, CarPlay and Dashboard scene delegates. Only reset the
// manifest we own; leave any unfamiliar app/third-party scene setup untouched.
module.exports = function withCarPlaySceneSupport(config) {
  return withInfoPlist(config, (mod) => {
    const manifest = mod.modResults.UIApplicationSceneManifest;
    const scenes = manifest?.UISceneConfigurations;
    const phone = scenes?.UIWindowSceneSessionRoleApplication;
    const car = scenes?.CPTemplateApplicationSceneSessionRoleApplication;
    const dashboard = scenes?.CPTemplateApplicationDashboardSceneSessionRoleApplication;
    const ownedDashboard = manifest?.CPSupportsDashboardNavigationScene === true
      && Array.isArray(dashboard) && dashboard.length === 1
      && Object.keys(dashboard[0]).every(key => ['UISceneConfigurationName', 'UISceneClassName', 'UISceneDelegateClassName'].includes(key))
      && dashboard[0].UISceneConfigurationName === 'CarPlay Dashboard'
      && dashboard[0].UISceneClassName === 'CPTemplateApplicationDashboardScene'
      && dashboard[0].UISceneDelegateClassName === '$(PRODUCT_MODULE_NAME).BendboundCarPlayDashboardSceneDelegate';
    const owned = manifest?.UIApplicationSupportsMultipleScenes === false
      && Object.keys(manifest).every(key => ['UIApplicationSupportsMultipleScenes', 'UISceneConfigurations', 'CPSupportsDashboardNavigationScene'].includes(key))
      && scenes && (Object.keys(scenes).length === 2 && dashboard === undefined && manifest.CPSupportsDashboardNavigationScene === undefined
        || Object.keys(scenes).length === 3 && ownedDashboard)
      && Array.isArray(phone) && phone.length === 1
      && Object.keys(phone[0]).every(key => ['UISceneConfigurationName', 'UISceneDelegateClassName'].includes(key))
      && phone[0].UISceneConfigurationName === 'Default Configuration'
      && phone[0].UISceneDelegateClassName === '$(PRODUCT_MODULE_NAME).BendboundPhoneSceneDelegate'
      && Array.isArray(car) && car.length === 1
      && Object.keys(car[0]).every(key => ['UISceneConfigurationName', 'UISceneClassName', 'UISceneDelegateClassName'].includes(key))
      && car[0].UISceneConfigurationName === 'CarPlay'
      && car[0].UISceneClassName === 'CPTemplateApplicationScene'
      && car[0].UISceneDelegateClassName === '$(PRODUCT_MODULE_NAME).BendboundCarPlaySceneDelegate';
    if (owned) delete mod.modResults.UIApplicationSceneManifest;
    return mod;
  });
};
