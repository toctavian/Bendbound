import UIKit
import CarPlay
internal import Expo
import React
internal import BendboundCarPlay

// Start the shared React runtime on a car-only cold launch. Reuse this same root
// when the phone scene appears, so there is only one recorder and AppProvider.
@MainActor
final class BendboundCarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
  private weak var carWindow: CPWindow?

  func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController, to window: CPWindow) {
    carWindow = window
    window.overrideUserInterfaceStyle = scene.contentStyle
    startCarPlayRuntimeIfNeeded()
    BendboundCarPlayController.shared.connect(interfaceController, window: window)
  }

  func templateApplicationScene(_ scene: CPTemplateApplicationScene, didDisconnectInterfaceController interfaceController: CPInterfaceController, from window: CPWindow) {
    carWindow = nil
    BendboundCarPlayController.shared.disconnect()
  }
  func contentStyleDidChange(_ contentStyle: UIUserInterfaceStyle) {
    carWindow?.overrideUserInterfaceStyle = contentStyle
  }
}

@MainActor
final class BendboundPhoneSceneDelegate: ExpoAppSceneDelegate {
  override func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
    guard let root = BendboundCarPlayController.shared.phoneRoot,
          let windowScene = scene as? UIWindowScene,
          let provider = UIApplication.shared.delegate as? ExpoReactNativeFactoryProvider else {
      super.scene(scene, willConnectTo: session, options: connectionOptions)
      window?.overrideUserInterfaceStyle = .dark
      return
    }
    let window = UIWindow(windowScene: windowScene)
    window.overrideUserInterfaceStyle = .dark
    let controller = UIViewController()
    controller.view = root
    window.rootViewController = controller
    self.window = window
    provider.window = window
    BendboundCarPlayController.shared.phoneRoot = nil
    window.makeKeyAndVisible()
    // The regular Expo scene path forwards deep links at connection time.
    for context in connectionOptions.urlContexts {
      _ = RCTLinkingManager.application(UIApplication.shared, open: context.url)
    }
    for activity in connectionOptions.userActivities {
      _ = RCTLinkingManager.application(UIApplication.shared, continue: activity, restorationHandler: { _ in })
    }
  }
}

// Dashboard is a separate map surface, not a second navigation/recording owner.
@MainActor
final class BendboundCarPlayDashboardSceneDelegate: UIResponder, CPTemplateApplicationDashboardSceneDelegate {
  func templateApplicationDashboardScene(_ scene: CPTemplateApplicationDashboardScene, didConnect dashboardController: CPDashboardController, to window: UIWindow) {
    startCarPlayRuntimeIfNeeded()
    BendboundCarPlayController.shared.connectDashboard(window: window)
  }

  func templateApplicationDashboardScene(_ scene: CPTemplateApplicationDashboardScene, didDisconnect dashboardController: CPDashboardController, from window: UIWindow) {
    BendboundCarPlayController.shared.disconnectDashboard(window: window)
  }
}

@MainActor
private func startCarPlayRuntimeIfNeeded() {
  if let provider = UIApplication.shared.delegate as? ExpoReactNativeFactoryProvider,
     provider.window == nil, BendboundCarPlayController.shared.phoneRoot == nil,
     let factory = provider.reactNativeFactory {
    BendboundCarPlayController.shared.phoneRoot = factory.rootViewFactory.view(withModuleName: provider.reactNativeFactoryModuleName, initialProperties: nil, launchOptions: nil)
  }
}
