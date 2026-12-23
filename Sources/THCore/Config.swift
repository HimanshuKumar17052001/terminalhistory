import Darwin
import Foundation

public enum IconVariant: String, Codable, CaseIterable { case auto, light, dark, monochrome }

public struct ThemeConfig: Codable, Equatable {
    public var iconVariant: IconVariant
    public var accentHex: String
    public init(iconVariant: IconVariant = .auto, accentHex: String = "system") {
        self.iconVariant = iconVariant
        self.accentHex = accentHex
    }
}

public struct Config: Equatable {
    public var userShell: String?
    public var previousShell: String?
    public var defaultTerminal: String?
    /// When off, `th` starts the shell directly and records nothing.
    public var captureEnabled = true
    /// Masks passwords, keys and tokens before a session is saved.
    public var hideSecrets = true
    public var retention = RetentionPolicy.default
    public var theme = ThemeConfig()
    public let directory: URL

    /// Every key is optional: one missing or bad value must not discard the others,
    /// because losing `userShell` means not knowing which shell to start.
    private struct File: Codable {
        var userShell: String?
        var previousShell: String?
        var defaultTerminal: String?
        var captureEnabled: Bool?
        var hideSecrets: Bool?
        var retention: RetentionPolicy?
        var theme: ThemeConfig?

        init(_ c: Config) {
            userShell = c.userShell; previousShell = c.previousShell; defaultTerminal = c.defaultTerminal
            captureEnabled = c.captureEnabled; hideSecrets = c.hideSecrets; retention = c.retention; theme = c.theme
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            userShell = try? c.decode(String.self, forKey: .userShell)
            previousShell = try? c.decode(String.self, forKey: .previousShell)
            defaultTerminal = try? c.decode(String.self, forKey: .defaultTerminal)
            captureEnabled = try? c.decode(Bool.self, forKey: .captureEnabled)
            hideSecrets = try? c.decode(Bool.self, forKey: .hideSecrets)
            retention = try? c.decode(RetentionPolicy.self, forKey: .retention)
            theme = try? c.decode(ThemeConfig.self, forKey: .theme)
        }
    }

    public init(directory: URL = AppSupport.configDirectory()) {
        self.directory = directory
        guard let data = try? Data(contentsOf: fileURL), let f = try? JSONDecoder().decode(File.self, from: data) else { return }
        userShell = f.userShell
        previousShell = f.previousShell
        defaultTerminal = f.defaultTerminal
        captureEnabled = f.captureEnabled ?? true
        hideSecrets = f.hideSecrets ?? true
        retention = f.retention ?? .default
        theme = f.theme ?? ThemeConfig()
    }

    private var fileURL: URL { directory.appendingPathComponent("config.json") }

    public func save() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try enc.encode(File(self)).write(to: fileURL, options: .atomic)
    }
}

/// Decides which real shell to start. This must always find one, and never `th`.
public enum ShellResolver {
    public static func resolve(_ candidates: [String?]) -> String {
        (candidates + ["/bin/zsh", "/bin/bash"]).lazy.compactMap { $0 }.first(where: isUsable) ?? "/bin/sh"
    }

    public static func isUsable(_ path: String) -> Bool {
        guard path.hasPrefix("/"), access(path, X_OK) == 0 else { return false }
        return !isTH(path)
    }

    public static func isTH(_ path: String) -> Bool {
        let real = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        return real.lastPathComponent == "th" || (path as NSString).lastPathComponent == "th"
    }

    /// The login shell on record for this user.
    public static func loginShell() -> String? {
        guard let pw = getpwuid(getuid()), let shell = pw.pointee.pw_shell else { return nil }
        let s = String(cString: shell)
        return s.isEmpty ? nil : s
    }
}
