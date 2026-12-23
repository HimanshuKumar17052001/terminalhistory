import Foundation
import THCore

struct UsageError: Error { let usage: String }

enum Subcommands {
    static let names = ["setup", "uninstall", "list", "view", "replay", "pin", "unpin", "delete", "search", "commands", "export", "config", "completions"]

    static let help = """
    th: records terminal sessions and replays them

    Usage: th <command> [options]
      list [--limit N] [--day YYYY-MM-DD] [--pinned]   show recorded sessions
      view <id>                                        print a session in this terminal
      replay <id>                                      open a session in a new terminal window
      search <words> [--limit N]                       find sessions by what was on screen
      commands [words] [--failed] [--dir <path>] [--days N] [--limit N]
                                                       find single commands you ran
      pin <id>, unpin <id>                             keep a session forever, or stop keeping it
      delete <id>... [--yes]                           delete sessions for good
      export <id> --format cast|txt --out <path>       save a session to a file
      config [get <key> | set <key> <value>]           show or change settings
      completions zsh|bash|fish                        print a completion script
      setup [--no-chsh]                                make th your login shell
      uninstall [--yes] [--purge]                      undo setup

    <id> can be the last few characters of a session id.
    To open a shell without recording: TH_DISABLE=1 th -l
    """

    static func run(_ args: [String]) -> Int32 {
        let p = ArgumentParser(args: args)
        if p.isSet("help", "h") { print(help); return 0 }
        do {
            switch p.subcommand {
            case "list": try list(p)
            case "view": try view(p)
            case "replay": try replay(p)
            case "pin": try pin(p, true)
            case "unpin": try pin(p, false)
            case "delete": return try delete(p)
            case "search": try search(p)
            case "commands": try commands(p)
            case "export": try export(p)
            case "config": try config(p)
            case "completions": try completions(p)
            case "setup": return Setup.run(p)
            case "uninstall": return Uninstall.run(p)
            case "help": print(help)
            case nil where args.isEmpty || args[0] == "-h" || args[0] == "--help": print(help)
            case "version": print("th 0.2.0")
            case nil where args[0] == "-v" || args[0] == "--version": print("th 0.2.0")
            default: throw UsageError(usage: "unknown command '\(args[0])'. Run: th --help")
            }
            return 0
        } catch let e as UsageError {
            printError(e.usage)
            return 2
        } catch {
            printError("\(error)")
            return 1
        }
    }

    static func printError(_ message: String) { FileHandle.standardError.write(Data("th: \(message)\n".utf8)) }

    static func confirm(_ question: String) -> Bool {
        print("\(question) [y/N] ", terminator: "")
        fflush(stdout)
        return ["y", "yes"].contains(readLine()?.lowercased() ?? "")
    }

    static func openStore() throws -> SessionStore {
        let store = try SessionStore(url: AppSupport.storeURL())
        Maintenance.recover(store)
        return store
    }

    static func session(_ p: ArgumentParser, _ store: SessionStore, usage: String) throws -> Session {
        guard let id = p.positional.first else { throw UsageError(usage: "usage: \(usage)") }
        return try store.resolve(id)
    }

    static func limit(_ p: ArgumentParser, _ fallback: Int) throws -> Int { try number(p, "limit") ?? fallback }

    static func number(_ p: ArgumentParser, _ flag: String) throws -> Int? {
        guard let text = p.flags[flag] else { return nil }
        guard let n = Int(text), n > 0 else { throw UsageError(usage: "--\(flag) needs a number above 0") }
        return n
    }
}
