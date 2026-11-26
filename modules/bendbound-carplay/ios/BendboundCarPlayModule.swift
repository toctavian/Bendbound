import ExpoModulesCore

public final class BendboundCarPlayModule: Module {
  private var observer: NSObjectProtocol?
  public func definition() -> ModuleDefinition {
    Name("BendboundCarPlay")
    Events("stateChanged")
    OnCreate {
      self.observer = NotificationCenter.default.addObserver(forName: Notification.Name("BendboundCarPlayStateChanged"), object: nil, queue: .main) { [weak self] _ in
        self?.sendEvent("stateChanged", [:])
      }
    }
    OnDestroy {
      if let observer = self.observer { NotificationCenter.default.removeObserver(observer) }
    }
    AsyncFunction("setLibrary") { (json: String) async throws in
      try await MainActor.run { try BendboundCarPlayController.shared.setLibrary(json) }
    }
    AsyncFunction("setGroup") { (json: String) async throws in
      try await MainActor.run { try BendboundCarPlayController.shared.syncGroup(json) }
    }
    AsyncFunction("getState") { () async -> String in
      await MainActor.run { BendboundCarPlayController.shared.stateJSON() }
    }
    AsyncFunction("syncRide") { (json: String, revision: Int) async throws in
      try await MainActor.run { try BendboundCarPlayController.shared.syncPhone(json, revision: revision) }
    }
    AsyncFunction("completeRequest") { (id: String, json: String) async throws in
      try await MainActor.run { try BendboundCarPlayController.shared.completeRequest(id, json: json) }
    }
    AsyncFunction("reportError") { (message: String) async in
      await MainActor.run { BendboundCarPlayController.shared.showError(message) }
    }
  }
}
