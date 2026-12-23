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
    @ObservedObject var model: AppModel
    @State private var query = ""
    @State private var results: [SearchResult] = []
    @State private var searchedFor = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            TextField("Search everything that was on screen", text: $query)
                .textFieldStyle(.roundedBorder).font(.title3).padding(10).focused($focused)
            if let p = model.problem { Text(p).font(.callout).foregroundStyle(.orange).padding(.horizontal, 10).padding(.bottom, 6) }
            if results.isEmpty {
                Spacer()
                Text(searchedFor.isEmpty ? "Type a command or some output." : "Nothing found for “\(searchedFor)”.").foregroundStyle(.secondary)
                Spacer()
            } else {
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
            }
        }
        .frame(minWidth: 400, minHeight: 280)
        .onAppear { focused = true }
        .task(id: query) {
            // Wait for a pause in typing; a new key press cancels this task.
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            let q = query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else { results = []; searchedFor = ""; return }
            model.search(q) { found in
                guard q == query.trimmingCharacters(in: .whitespaces) else { return }
                results = found
                searchedFor = q
            }
        }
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
