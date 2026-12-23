import AppKit

public struct LaunchCommand: Equatable {
    public var executable: String
    public var arguments: [String]
}

public enum LaunchError: Error, CustomStringConvertible {
    case unknownTerminal(String), failed(String, String)
    public var description: String {
        switch self {
        case .unknownTerminal(let n): return "unknown terminal '\(n)' (use terminal, iterm, warp, ghostty or a command)"
        case .failed(let n, let why): return "could not open \(n): \(why)"
        }
    }
}

public protocol TerminalLauncher {
    var name: String { get }
    /// Ways to run the script in a new window, best first. Later ones are tried if earlier ones fail.
    func commands(scriptPath: String) -> [LaunchCommand]
}

extension TerminalLauncher {
    public func launch(scriptPath: String) throws {
        var why = "no command"
        for command in commands(scriptPath: scriptPath) {
            let p = Process(), err = Pipe()
            p.executableURL = URL(fileURLWithPath: command.executable)
            p.arguments = command.arguments
            p.standardOutput = FileHandle.nullDevice
            p.standardError = err
            do { try p.run() } catch { why = error.localizedDescription; continue }
            let message = err.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            if p.terminationStatus == 0 { return }
            why = String(decoding: message, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        throw LaunchError.failed(name, why)
    }

    func open(_ app: String, _ path: String) -> LaunchCommand { LaunchCommand(executable: "/usr/bin/open", arguments: ["-a", app, path]) }
    func appleScript(_ lines: String...) -> LaunchCommand {
        LaunchCommand(executable: "/usr/bin/osascript", arguments: lines.flatMap { ["-e", $0] })
    }
}

public final class TerminalLauncherRegistry {
    /// Built-in terminals in order of preference: configuration name, display name, bundle id.
    public static let builtIn: [(name: String, title: String, bundleID: String)] = [
        ("iterm", "iTerm2", "com.googlecode.iterm2"),
        ("terminal", "Terminal", "com.apple.Terminal"),
        ("warp", "Warp", "dev.warp.Warp-Stable"),
        ("ghostty", "Ghostty", "com.mitchellh.ghostty"),
    ]
    public init() {}

    public func launcher(for name: String) -> TerminalLauncher? {
        switch name {
        case "terminal": return TerminalAppLauncher()
        case "iterm": return ITermLauncher()
        case "warp": return WarpLauncher()
        case "ghostty": return GhosttyLauncher()
        default: return name.contains("/") || name.contains(" ") ? CustomLauncher(command: name) : nil
        }
    }

    public func isInstalled(_ name: String) -> Bool {
        guard let t = Self.builtIn.first(where: { $0.name == name }) else { return false }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: t.bundleID) != nil
    }
    public func detectInstalled() -> String { Self.builtIn.first { isInstalled($0.name) }?.name ?? "terminal" }
}
