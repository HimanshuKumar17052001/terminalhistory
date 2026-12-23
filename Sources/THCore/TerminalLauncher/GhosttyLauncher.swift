public final class GhosttyLauncher: TerminalLauncher {
    public let name = "ghostty"
    public init() {}
    public func commands(scriptPath: String) -> [LaunchCommand] {
        [LaunchCommand(executable: "/usr/bin/open", arguments: ["-na", "Ghostty", "--args", "-e", "/bin/sh", scriptPath])]
    }
}
