import SwiftUI
import THCore

@MainActor
enum PreferencesWindow {
    static let shared = UtilityWindow(title: "TerminalHistory Preferences", size: NSSize(width: 480, height: 330), resizable: false) {
        AnyView(PreferencesView(model: .shared))
    }
}

/// Changes apply at once; there is nothing to save.
struct PreferencesView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var loginItem = LoginItemController.shared
    @State private var pruneResult = ""

    private static let accents = [("System", "system"), ("Blue", "#0a84ff"), ("Purple", "#af52de"), ("Pink", "#ff2d92"), ("Orange", "#ff9f0a"), ("Green", "#34c759")]
    private static let sizes: [Int64] = [1, 2, 5, 10, 20, 50].map { $0 << 30 }

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gear") }
            theme.tabItem { Label("Theme", systemImage: "paintbrush") }
            storage.tabItem { Label("Storage", systemImage: "internaldrive") }
        }
        .padding(16)
        .frame(width: 480, height: 330)
        .onAppear { model.reloadConfig(); loginItem.refresh() }
    }

    private var general: some View {
        Form {
            Toggle("Record new terminal sessions", isOn: $model.config.captureEnabled)
            Toggle("Hide passwords, keys and tokens", isOn: $model.config.hideSecrets)
            Toggle("Open TerminalHistory at login", isOn: Binding(get: { loginItem.enabled }, set: { loginItem.setEnabled($0) }))
            Picker("Replay sessions in", selection: $model.config.defaultTerminal) {
                Text("Automatic").tag(String?.none)
                ForEach(TerminalLauncherRegistry.builtIn, id: \.name) { t in
                    if TerminalLauncherRegistry().isInstalled(t.name) || model.config.defaultTerminal == t.name { Text(t.title).tag(String?.some(t.name)) }
                }
                if let c = model.config.defaultTerminal, !TerminalLauncherRegistry.builtIn.contains(where: { $0.name == c }) {
                    Text(c).tag(String?.some(c))
                }
            }
        }
        .formStyle(.grouped)
    }

    private var theme: some View {
        Form {
            Picker("Menu bar icon", selection: $model.config.theme.iconVariant) {
                Text("Automatic").tag(IconVariant.auto)
                Text("Light").tag(IconVariant.light)
                Text("Dark").tag(IconVariant.dark)
                Text("Monochrome").tag(IconVariant.monochrome)
            }
            Picker("Accent colour", selection: $model.config.theme.accentHex) {
                ForEach(Self.accents, id: \.1) { Text($0.0).tag($0.1) }
                if !Self.accents.contains(where: { $0.1 == model.config.theme.accentHex }) {
                    Text(model.config.theme.accentHex).tag(model.config.theme.accentHex)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var storage: some View {
        Form {
            Stepper("Delete sessions after \(model.config.retention.maxAgeDays) days", value: $model.config.retention.maxAgeDays, in: 1...3650)
            Picker("Use at most", selection: $model.config.retention.maxBytes) {
                ForEach(Self.sizes, id: \.self) { Text("\($0 >> 30) GB").tag($0) }
                if !Self.sizes.contains(model.config.retention.maxBytes) {
                    Text(ByteCountFormatter.string(fromByteCount: model.config.retention.maxBytes, countStyle: .file)).tag(model.config.retention.maxBytes)
                }
            }
            Text("Pinned sessions are never deleted.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Clean up now") { model.prune { pruneResult = $0 } }
                Button("Open data folder") { NSWorkspace.shared.open(AppSupport.url()) }
            }
            if !pruneResult.isEmpty { Text(pruneResult).font(.caption) }
        }
        .formStyle(.grouped)
    }
}
