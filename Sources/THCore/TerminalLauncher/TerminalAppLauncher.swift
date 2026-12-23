public final class TerminalAppLauncher: TerminalLauncher {
    public let name = "terminal"
    public init() {}
    public func commands(scriptPath: String) -> [LaunchCommand] {
        // `open` also works when the user has not allowed control of Terminal through AppleScript.
        [appleScript("tell application \"Terminal\"", "do script \"exec /bin/sh \(scriptPath)\"", "activate", "end tell"), open("Terminal", scriptPath)]
    }
}
