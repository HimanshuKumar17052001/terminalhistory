import Foundation

/// Runs a command of the user's choice. `{script}` stands for the replay script and is
/// added at the end if missing. The script is also given on standard input.
public final class CustomLauncher: TerminalLauncher {
    public let command: String
    public var name: String { command }
    public init(command: String) { self.command = command }
    public func commands(scriptPath: String) -> [LaunchCommand] {
        let full = command.contains("{script}") ? command.replacingOccurrences(of: "{script}", with: scriptPath) : "\(command) \(scriptPath)"
        return [LaunchCommand(executable: "/bin/sh", arguments: ["-c", "(\(full)) <\(scriptPath) >/dev/null 2>&1 &"])]
    }
}
