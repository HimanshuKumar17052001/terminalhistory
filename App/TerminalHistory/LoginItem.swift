import Foundation
import ServiceManagement
import THCore

@MainActor
final class LoginItemController: ObservableObject {
    static let shared = LoginItemController()
    @Published private(set) var enabled = false
    private let service = SMAppService.mainApp

    private init() { refresh() }

    func refresh() { enabled = service.status == .enabled }

    /// On by default, but only once, so that turning it off lasts.
    func registerOnFirstLaunch() {
        let key = "didRegisterLoginItem"
        guard !UserDefaults.standard.bool(forKey: key), Bundle.main.bundlePath.hasPrefix("/Applications/") else { return }
        UserDefaults.standard.set(true, forKey: key)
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
