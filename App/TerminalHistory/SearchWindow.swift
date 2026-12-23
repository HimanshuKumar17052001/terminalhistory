import SwiftUI
import THCore

/// A window owned by this menu bar app, which has no Dock icon and so must bring itself forward.
@MainActor
class UtilityWindow {
    private var window: NSWindow?
    private let title: String, size: NSSize, resizable: Bool, content: () -> AnyView

    init(title: String, size: NSSize, resizable: Bool, content: @escaping () -> AnyView) {
        self.title = title; self.size = size; self.resizable = resizable; self.content = content
    }

    func show() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: content()))
            w.title = title
            w.styleMask = resizable ? [.titled, .closable, .resizable, .miniaturizable] : [.titled, .closable]
            w.setContentSize(size)
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

@MainActor
enum SearchWindow {
    static let shared = UtilityWindow(title: "Search Sessions", size: NSSize(width: 560, height: 420), resizable: true) {
        AnyView(SearchView(model: .shared))
    }
}

/// The contents of the menu, for when its icon cannot be seen.
@MainActor
enum SessionsWindow {
    static let shared = UtilityWindow(title: "TerminalHistory", size: NSSize(width: 380, height: 570), resizable: false) {
        AnyView(MenuContentView(model: .shared))
    }
}

struct SearchView: View {
    private enum Scope { case screen, commands }
    /// Everything the results depend on.
    private struct Request: Equatable { var text: String, scope: Scope, failedOnly: Bool }

    @ObservedObject var model: AppModel
    @State private var query = ""
    @State private var scope = Scope.screen
    @State private var failedOnly = false
    @State private var results: [SearchResult] = []
    @State private var commands: [Command] = []
    @State private var shown: Request?
    @FocusState private var focused: Bool

    private var request: Request { Request(text: query.trimmingCharacters(in: .whitespaces), scope: scope, failedOnly: failedOnly) }

    var body: some View {
        VStack(spacing: 0) {
            TextField(scope == .screen ? "Search everything that was on screen" : "Search the commands you ran", text: $query)
                .textFieldStyle(.roundedBorder).font(.title3).padding([.horizontal, .top], 10).focused($focused)
            HStack {
                Picker("Search in", selection: $scope) {
                    Text("Screen text").tag(Scope.screen)
                    Text("Commands").tag(Scope.commands)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                if scope == .commands { Toggle("Only failed", isOn: $failedOnly) }
            }
            .padding(10)
            if let p = model.problem { Text(p).font(.callout).foregroundStyle(.orange).padding(.horizontal, 10).padding(.bottom, 6) }
            if scope == .screen ? results.isEmpty : commands.isEmpty {
                Spacer()
                Text(emptyText).foregroundStyle(.secondary)
                Spacer()
            } else if scope == .screen {
                List(results) { r in
                    Button { model.replay(id: r.sessionID) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(r.title ?? "Session").fontWeight(.medium).lineLimit(1)
                                Spacer()
                                Text(Date(timeIntervalSince1970: Double(r.startedAt) / 1000).formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            snippet(r.snippet).font(.system(.callout, design: .monospaced)).lineLimit(3)
                        }
                        .padding(.vertical, 3).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Replay in a new terminal window")
                }
            } else {
                List(commands) { c in CommandRow(command: c) { model.replay(id: c.sessionID) } }
            }
        }
        .frame(minWidth: 400, minHeight: 280)
        .onAppear { focused = true }
        .task(id: request) {
            let r = request
            // Wait for a pause in typing; a new key press cancels this task.
            if r.text != shown?.text { try? await Task.sleep(nanoseconds: 200_000_000) }
            guard !Task.isCancelled else { return }
            if r.scope == .commands {
                model.commands(r.text, failedOnly: r.failedOnly) { found in
                    guard r == request else { return }
                    commands = found
                    shown = r
                }
            } else if r.text.isEmpty {
                results = []
                shown = r
            } else {
                model.search(r.text) { found in
                    guard r == request else { return }
                    results = found
                    shown = r
                }
            }
        }
    }

    private var emptyText: String {
        guard let shown, shown.scope == scope else { return "" }
        if !shown.text.isEmpty { return "Nothing found for “\(shown.text)”." }
        if scope == .screen { return "Type a command or some output." }
        return shown.failedOnly ? "No failed commands." : "Commands appear here as you run them in new terminal windows."
    }

    /// Shows «matches» in bold.
    private func snippet(_ s: String) -> Text {
        var text = Text("")
        for (i, part) in s.split(separator: "«", omittingEmptySubsequences: false).enumerated() {
            let halves = part.split(separator: "»", maxSplits: 1, omittingEmptySubsequences: false)
            if i > 0, halves.count == 2 {
                text = text + Text(halves[0]).bold().foregroundColor(.accentColor) + Text(halves[1]).foregroundColor(.secondary)
            } else {
                text = text + Text(part).foregroundColor(.secondary)
            }
        }
        return text
    }
}

private struct CommandRow: View {
    let command: Command
    let replay: () -> Void
    @State private var copied = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: replay) {
                HStack(spacing: 8) {
                    Image(systemName: icon).foregroundStyle(command.failed ? Color.red : .secondary).frame(width: 16)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(SessionFormat.oneLine(command)).font(.system(.body, design: .monospaced)).lineLimit(2)
                        Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Replay its session in a new terminal window")
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command.text, forType: .string)
                copied = true
            } label: { Image(systemName: copied ? "checkmark" : "doc.on.doc").foregroundStyle(.secondary).frame(width: 16) }
                .buttonStyle(.plain).help("Copy the command").accessibilityLabel("Copy the command")
        }
        .padding(.vertical, 3)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            copied = false
        }
    }

    private var icon: String { command.exitCode == nil ? "minus" : command.failed ? "xmark.circle.fill" : "checkmark" }

    private var detail: String {
        var parts = [Date(timeIntervalSince1970: Double(command.startedAt) / 1000).formatted(date: .abbreviated, time: .shortened)]
        if let d = SessionFormat.duration(command) { parts.append(d) }
        if let code = command.exitCode, code != 0 { parts.append("exit \(code)") }
        parts.append((command.cwd as NSString).abbreviatingWithTildeInPath)
        return parts.joined(separator: " · ")
    }
}
