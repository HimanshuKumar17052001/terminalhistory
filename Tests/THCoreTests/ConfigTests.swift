import Foundation
import Testing
@testable import THCore

@Suite struct ConfigTests {
    @Test func roundTrip() throws {
        let dir = TempDir()
        var cfg = Config(directory: dir.url)
        cfg.userShell = "/bin/zsh"
        cfg.defaultTerminal = "iterm"
        cfg.captureEnabled = false
        cfg.hideSecrets = false
        cfg.retention = RetentionPolicy(maxAgeDays: 30, maxBytes: 1024)
        cfg.theme = ThemeConfig(iconVariant: .dark, accentHex: "#ff00aa")
        try cfg.save()
        #expect(Config(directory: dir.url) == cfg)
    }
    @Test func missingFileGivesDefaults() {
        let cfg = Config(directory: TempDir().url)
        #expect(cfg.userShell == nil && cfg.captureEnabled && cfg.hideSecrets && cfg.theme.iconVariant == .auto)
    }
    /// The exact file version 0.1's install.sh wrote. It could not be read, so `th` started itself.
    @Test func readsFileWrittenByOldInstaller() throws {
        let dir = TempDir()
        try Data("""
        { "userShell": "/bin/bash", "previousShell": "/bin/zsh", "defaultTerminal": null, "retention": { "maxAgeDays": 9, "maxBytes": 5368709120 }, "theme": { "iconVariant": "auto", "accentHex": "system" } }
        """.utf8).write(to: dir.file("config.json"))
        let cfg = Config(directory: dir.url)
        #expect(cfg.userShell == "/bin/bash" && cfg.previousShell == "/bin/zsh" && cfg.retention.maxAgeDays == 9)
    }
    @Test func oneBadValueKeepsTheOthers() throws {
        let dir = TempDir()
        try Data(#"{"userShell":"/bin/bash","retention":"nonsense","theme":{"iconVariant":"pink"}}"#.utf8).write(to: dir.file("config.json"))
        let cfg = Config(directory: dir.url)
        #expect(cfg.userShell == "/bin/bash" && cfg.retention == .default)
    }
    @Test func resolverNeverReturnsTHOrMissingShell() throws {
        let dir = TempDir()
        let th = dir.file("th"), link = dir.file("myshell")
        #expect(FileManager.default.createFile(atPath: th.path, contents: Data(), attributes: [.posixPermissions: 0o755]))
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: th)
        #expect(ShellResolver.resolve([th.path, link.path, "/no/such/shell", nil, "zsh", "/bin/bash"]) == "/bin/bash")
        #expect(ShellResolver.resolve([th.path]) == "/bin/zsh")
    }
    @Test func logRedactsSecrets() {
        #expect(Log.redact("run API_KEY=abc123 token=x ok") == "run API_KEY=[redacted] token=[redacted] ok")
    }
}
