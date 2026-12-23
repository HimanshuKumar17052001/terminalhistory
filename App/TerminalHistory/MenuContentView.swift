import SwiftUI
import THCore

struct MenuContentView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    private let refreshTimer = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    private var accent: Color { Color(hex: model.config.theme.accentHex) }

    var body: some View {
        VStack(spacing: 0) {
            if let notice { noticeBar(notice) }
            if model.days.isEmpty && model.pinned.isEmpty { emptyState } else { list }
            Divider()
            footer
        }
        .frame(width: 380)
        .onAppear { model.reloadConfig(); model.refresh() }
        .onReceive(refreshTimer) { _ in model.refresh() }
    }

    private var notice: String? {
        if let p = model.problem { return p }
        guard model.pendingCount > 0 else { return nil }
        return "\(model.pendingCount) \(model.pendingCount == 1 ? "session" : "sessions") waiting to be saved to the database"
    }

    private func noticeBar(_ text: String) -> some View {
        HStack(alignment: .top) {
            Label(text, systemImage: "exclamationmark.triangle.fill").font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer()
            if model.problem != nil {
                Button { model.problem = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain).accessibilityLabel("Dismiss")
            }
        }
        .padding(10)
        .background(Color.orange.opacity(0.18))
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "terminal").font(.largeTitle).foregroundStyle(.secondary)
            Text("No sessions yet").font(.headline)
            Text("Run `th setup`, then open a new terminal window.").font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 40)
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !model.pinned.isEmpty { section("Pinned", model.pinned, showDay: true) }
                ForEach(model.days, id: \.name) { section($0.name, $0.sessions, showDay: false) }
            }
            .padding(6)
        }
        .frame(height: 420)
    }

    @ViewBuilder
    private func section(_ name: String, _ sessions: [Session], showDay: Bool) -> some View {
        Text(name).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 2)
        // A pinned session is also listed under its day. Two rows with one id would leave the second blank.
        ForEach(sessions.map { (key: "\(name)/\($0.id)", session: $0) }, id: \.key) { _, s in
            SessionRow(session: s, accent: accent, showDay: showDay, replay: { dismiss(); model.replay(id: s.id) }, togglePin: { model.togglePin(s) }, delete: { model.delete(s) })
        }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            FooterButton("Search…", "magnifyingglass") { dismiss(); SearchWindow.shared.show() }.keyboardShortcut("f")
            FooterButton("Open data folder", "folder") { dismiss(); NSWorkspace.shared.open(AppSupport.url()) }
            FooterButton("Preferences…", "gearshape") { dismiss(); PreferencesWindow.shared.show() }.keyboardShortcut(",")
            FooterButton("Quit TerminalHistory", "power") { NSApp.terminate(nil) }.keyboardShortcut("q")
        }
        .padding(6)
    }
}

private struct SessionRow: View {
    let session: Session
    let accent: Color
    let showDay: Bool
    let replay: () -> Void
    let togglePin: () -> Void
    let delete: () -> Void
    @State private var hovering = false
    @State private var confirming = false

    var body: some View {
        // Asked in the row itself: a dialog would take the focus and close the menu behind it.
        Group { if confirming { confirmation } else { row } }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 5).fill(confirming ? Color.red.opacity(0.12) : Color.primary.opacity(hovering ? 0.08 : 0)))
            .onHover { hovering = $0 }
            .onDisappear { confirming = false }
    }

    private var confirmation: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(session.pinned ? "Delete this pinned session for good?" : "Delete this session for good?")
                Text(SessionFormat.title(session)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button("Cancel") { confirming = false }
            Button("Delete", role: .destructive) { confirming = false; delete() }
        }
        .controlSize(.small)
    }

    private var row: some View {
        HStack(spacing: 8) {
            Button(action: replay) {
                HStack(spacing: 8) {
                    Image(systemName: session.status == .active ? "circle.fill" : "play.fill")
                        .font(.system(size: 8)).foregroundStyle(session.status == .active ? accent : .secondary).frame(width: 10)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(SessionFormat.title(session)).lineLimit(1).truncationMode(.tail)
                        Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Replay in a new terminal window")
            // A running session would be written back by its recorder.
            if hovering && session.status != .active {
                Button { confirming = true } label: { Image(systemName: "trash").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).help("Delete").accessibilityLabel("Delete")
            }
            Button(action: togglePin) {
                Image(systemName: session.pinned ? "star.fill" : "star").foregroundStyle(session.pinned ? accent : .secondary)
            }
            .buttonStyle(.plain)
            .opacity(session.pinned || hovering ? 1 : 0.35)
            .help(session.pinned ? "Unpin" : "Pin: keep this session forever")
            .accessibilityLabel(session.pinned ? "Unpin" : "Pin")
        }
        .contextMenu {
            Button("Delete…") { confirming = true }.disabled(session.status == .active)
        }
    }

    private var detail: String {
        let start = Date(timeIntervalSince1970: Double(session.startedAt) / 1000)
        var parts = [start.formatted(date: .omitted, time: .shortened)]
        if showDay { parts.insert(SessionFormat.day(session), at: 0) }
        parts.append(session.status == .active ? "running" : SessionFormat.duration(session))
        parts.append(SessionFormat.lines(session.lines))
        parts.append(((session.cwdFinal ?? session.cwdInitial) as NSString).abbreviatingWithTildeInPath)
        return parts.joined(separator: " · ")
    }
}

private struct FooterButton: View {
    let title: String, icon: String, action: () -> Void
    @State private var hovering = false
    init(_ title: String, _ icon: String, _ action: @escaping () -> Void) { self.title = title; self.icon = icon; self.action = action }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) { Image(systemName: icon).frame(width: 16); Text(title); Spacer() }
                .padding(.horizontal, 8).padding(.vertical, 5).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(hovering ? 0.08 : 0)))
        .onHover { hovering = $0 }
    }
}
