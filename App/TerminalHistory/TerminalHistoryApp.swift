import SwiftUI
import THCore

@main
struct TerminalHistoryApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared

    init() {
        // `th uninstall` calls this: only the app itself may remove its login item.
        if CommandLine.arguments.contains("--unregister-login-item") {
            LoginItemController.removeForUninstall()
            exit(0)
        }
        LoginItemController.shared.registerOnFirstLaunch()
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContentView(model: model)
        } label: {
            // A finished image, because colours computed inside the label send macOS 26 into a layout loop.
            Image(nsImage: Theme.menuBarIcon(model.config.theme.iconVariant, warning: model.pendingCount > 0))
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Opening the app while it runs. When the menu bar is full, macOS hides the icon
    /// behind the notch or the menus, and this is the only way in.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        SessionsWindow.shared.show()
        return false
    }
}
