import Foundation

public struct ArgumentParser {
    /// Flags that never take a value, so they cannot swallow the argument after them.
    private static let switches: Set<String> = ["pinned", "failed", "yes", "y", "purge", "no-chsh", "help", "h"]

    public let subcommand: String?
    public var positional: [String] = []
    public var flags: [String: String] = [:]

    public init(args: [String]) {
        guard let first = args.first else { subcommand = nil; return }
        if first.hasPrefix("-") { subcommand = nil; positional = args; return }
        subcommand = first
        var i = 1
        while i < args.count {
            let a = args[i]
            i += 1
            if a == "--" { positional += args[i...]; return }
            guard a.hasPrefix("-"), a.count > 1 else { positional.append(a); continue }
            let name = String(a.drop { $0 == "-" })
            if let eq = name.firstIndex(of: "=") {
                flags[String(name[..<eq])] = String(name[name.index(after: eq)...])
            } else if !Self.switches.contains(name), i < args.count, !args[i].hasPrefix("--") {
                flags[name] = args[i]
                i += 1
            } else {
                flags[name] = "true"
            }
        }
    }

    public func isSet(_ names: String...) -> Bool { names.contains { flags[$0] == "true" } }
}
