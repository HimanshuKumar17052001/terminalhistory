public final class ITermLauncher: TerminalLauncher {
    public let name = "iterm"
    public init() {}
    public func commands(scriptPath: String) -> [LaunchCommand] {
        [appleScript("tell application \"iTerm\"", "create window with default profile command \"/bin/sh \(scriptPath)\"", "activate", "end tell"), open("iTerm", scriptPath)]
    }
}
