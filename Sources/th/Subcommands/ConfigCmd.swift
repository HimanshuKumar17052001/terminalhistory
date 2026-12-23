import Foundation
import THCore

extension Subcommands {
    private static let keys = ["default_terminal", "capture", "hide_secrets", "user_shell", "previous_shell", "retention_max_days", "retention_max_bytes", "theme_icon", "theme_accent"]

    static func config(_ p: ArgumentParser) throws {
        var c = Config()
        switch (p.positional.first, p.positional.count) {
        case (nil, _):
            for k in keys { print("\(k) = \(try value(k, c))") }
        case ("get", 2):
            print(try value(p.positional[1], c))
        case ("set", 3):
            try set(p.positional[1], p.positional[2], &c)
            try c.save()
        default:
            throw UsageError(usage: "usage: th config [get <key> | set <key> <value>]\nkeys: \(keys.joined(separator: ", "))")
        }
    }

    private static func value(_ key: String, _ c: Config) throws -> String {
        switch key {
        case "default_terminal": return c.defaultTerminal ?? "auto"
        case "capture": return c.captureEnabled ? "on" : "off"
        case "hide_secrets": return c.hideSecrets ? "on" : "off"
        case "user_shell": return c.userShell ?? ""
        case "previous_shell": return c.previousShell ?? ""
        case "retention_max_days": return "\(c.retention.maxAgeDays)"
        case "retention_max_bytes": return "\(c.retention.maxBytes)"
        case "theme_icon": return c.theme.iconVariant.rawValue
        case "theme_accent": return c.theme.accentHex
        default: throw UsageError(usage: "unknown setting '\(key)'. Settings: \(keys.joined(separator: ", "))")
        }
    }

    private static func set(_ key: String, _ v: String, _ c: inout Config) throws {
        func bad(_ need: String) -> UsageError { UsageError(usage: "\(key) needs \(need)") }
        switch key {
        case "default_terminal":
            guard v == "auto" || TerminalLauncherRegistry().launcher(for: v) != nil else { throw bad("auto, terminal, iterm, warp, ghostty or a command") }
            c.defaultTerminal = v == "auto" ? nil : v
        case "capture":
            guard ["on", "off"].contains(v) else { throw bad("on or off") }
            c.captureEnabled = v == "on"
        case "hide_secrets":
            guard ["on", "off"].contains(v) else { throw bad("on or off") }
            c.hideSecrets = v == "on"
        case "user_shell", "previous_shell":
            guard ShellResolver.isUsable(v) else { throw bad("the full path of a shell other than th") }
            if key == "user_shell" { c.userShell = v } else { c.previousShell = v }
        case "retention_max_days":
            guard let n = Int(v), (1...36_500).contains(n) else { throw bad("a number of days") }
            c.retention.maxAgeDays = n
        case "retention_max_bytes":
            guard let n = Int64(v), n > 0 else { throw bad("a number of bytes") }
            c.retention.maxBytes = n
        case "theme_icon":
            guard let i = IconVariant(rawValue: v) else { throw bad(IconVariant.allCases.map(\.rawValue).joined(separator: ", ")) }
            c.theme.iconVariant = i
        case "theme_accent":
            guard v == "system" || v.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil else { throw bad("system or a colour like #0a84ff") }
            c.theme.accentHex = v
        default: _ = try value(key, c)
        }
    }
}
