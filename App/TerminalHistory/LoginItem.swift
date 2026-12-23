import Foundation
import ServiceManagement
import THCore

@MainActor
final class LoginItemController: ObservableObject {
    static let shared = LoginItemController()
    @Published private(set) var enabled = false
    private let service = SMAppService.mainApp

    private static let registeredKey = "didRegisterLoginItem"

    private init() { refresh() }

    /// For `th uninstall`. Also forgets the first launch, so that installing again starts afresh.
    static func removeForUninstall() {
        try? SMAppService.mainApp.unregister()
        UserDefaults.standard.removeObject(forKey: registeredKey)
        UserDefaults.standard.synchronize()
    }

    func refresh() { enabled = service.status == .enabled }

    /// On by default, but only once, so that turning it off lasts.
    func registerOnFirstLaunch() {
        guard !UserDefaults.standard.bool(forKey: Self.registeredKey), Bundle.main.bundlePath.hasPrefix("/Applications/") else { return }
        UserDefaults.standard.set(true, forKey: Self.registeredKey)
        setEnabled(true)
    }

    func setEnabled(_ on: Bool) {
        do { if on { try service.register() } else { try service.unregister() } } catch {
            Log.error("login item: \(error)")
        }
        refresh()
        if on && service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }
}
