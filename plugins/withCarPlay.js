const { withInfoPlist, withEntitlementsPlist, withXcodeProject, withPodfile } = require('expo/config-plugins');
const fs = require('node:fs');
const path = require('node:path');

module.exports = function withCarPlay(config) {
  config = withPodfile(config, (mod) => {
    const marker = '# Bendbound CarPlay shares the MapLibre React Native SPM product';
    if (!mod.modResults.contents.includes(marker)) {
      const anchor = '$MLRN.post_install(installer)';
      if (!mod.modResults.contents.includes(anchor)) throw new Error('CarPlay requires the MapLibre post-install hook.');
      mod.modResults.contents = mod.modResults.contents.replace(anchor, `${anchor}
    ${marker}
    carplay_target = installer.pods_project.targets.find { |t| t.name == 'BendboundCarPlay' }
    raise 'BendboundCarPlay pod target missing' unless carplay_target
    $MLRN._add_spm_to_target(installer.pods_project, carplay_target,
      $MLRN_SPM_SPEC[:url], $MLRN_SPM_SPEC[:requirement], $MLRN_SPM_SPEC[:product_name])`);
    }
    return mod;
  });
  config = withEntitlementsPlist(config, (mod) => {
    mod.modResults['com.apple.developer.carplay-maps'] = true;
    return mod;
  });
  config = withInfoPlist(config, (mod) => {
    // These EXPO_PUBLIC values already ship in the JS bundle. Give the native
    // CarPlay client the same endpoint without waiting for a phone React view.
    mod.modResults.BendboundCarPlayRouting = {
      url: (process.env.EXPO_PUBLIC_ROUTING_URL ?? '').trim().replace(/\/+$/, ''),
      token: (process.env.EXPO_PUBLIC_ROUTING_TOKEN ?? '').trim(),
    };
    // A bundle-wide dark appearance also affects system-rendered CarPlay
    // templates. Apply the phone preference only to its own window instead.
    delete mod.modResults.UIUserInterfaceStyle;
    const manifest = mod.modResults.UIApplicationSceneManifest ?? {};
    manifest.UIApplicationSupportsMultipleScenes = false;
    manifest.CPSupportsDashboardNavigationScene = true;
    manifest.UISceneConfigurations ??= {};
    manifest.UISceneConfigurations.UIWindowSceneSessionRoleApplication = [{
      UISceneConfigurationName: 'Default Configuration',
      UISceneDelegateClassName: '$(PRODUCT_MODULE_NAME).BendboundPhoneSceneDelegate',
    }];
    manifest.UISceneConfigurations.CPTemplateApplicationSceneSessionRoleApplication = [{
      UISceneConfigurationName: 'CarPlay',
      UISceneClassName: 'CPTemplateApplicationScene',
      UISceneDelegateClassName: '$(PRODUCT_MODULE_NAME).BendboundCarPlaySceneDelegate',
    }];
    manifest.UISceneConfigurations.CPTemplateApplicationDashboardSceneSessionRoleApplication = [{
      UISceneConfigurationName: 'CarPlay Dashboard',
      UISceneClassName: 'CPTemplateApplicationDashboardScene',
      UISceneDelegateClassName: '$(PRODUCT_MODULE_NAME).BendboundCarPlayDashboardSceneDelegate',
    }];
    mod.modResults.UIApplicationSceneManifest = manifest;
    return mod;
  });
  return withXcodeProject(config, (mod) => {
    const name = mod.modRequest.projectName;
    const file = `${name}/BendboundCarPlaySceneDelegate.swift`;
    fs.copyFileSync(path.join(__dirname, 'carplay/BendboundCarPlaySceneDelegate.swift'), path.join(mod.modRequest.platformProjectRoot, file));
    if (!mod.modResults.hasFile(file)) mod.modResults.addSourceFile(file, { target: mod.modResults.getFirstTarget().uuid }, mod.modResults.findPBXGroupKey({ name }));
    return mod;
  });
};
