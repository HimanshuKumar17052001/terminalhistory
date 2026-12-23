public final class WarpLauncher: TerminalLauncher {
    public let name = "warp"
    public init() {}
    // Warp has no URL that runs a command, but it registers as a handler for shell scripts.
    public func commands(scriptPath: String) -> [LaunchCommand] { [open("Warp", scriptPath)] }
}
