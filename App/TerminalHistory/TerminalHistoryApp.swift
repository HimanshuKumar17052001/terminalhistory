import SwiftUI
import ServiceManagement
import THCore

@main
struct TerminalHistoryApp: App {
    @StateObject private var model = AppModel.shared

    init() {
        // `th uninstall` calls this: only the app itself may remove its login item.
        if CommandLine.arguments.contains("--unregister-login-item") {
            try? SMAppService.mainApp.unregister()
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
