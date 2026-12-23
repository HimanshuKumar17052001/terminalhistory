import Foundation

enum Invocation: Equatable {
    /// `shell` is set only by `--shell`. `loginName`: start the shell as a login shell, by the "-zsh" convention.
    case shell(String?, args: [String], loginName: Bool)
    case command([String])

    static func parse(_ argv: [String], insideSession: Bool, stdinIsTTY: Bool) -> Invocation {
        let args = Array(argv.dropFirst())
        if argv.first?.hasPrefix("-") == true { return .shell(nil, args: args, loginName: true) }

        guard let first = args.first else {
            // Some terminals run the login shell without the leading "-". Someone typing `th` wants help.
            return stdinIsTTY && !insideSession ? .shell(nil, args: [], loginName: true) : .command([])
        }
        if first == "--shell" {
            guard args.count > 1 else { return .command(["--help"]) }
            var rest = Array(args.dropFirst(2))
            if rest.first == "--" { rest.removeFirst() }
            return .shell(args[1], args: rest, loginName: true)
        }
        if ["-h", "--help", "-v", "--version"].contains(first) { return .command(args) }
        // `-c command`, `-l`, `-i` …: what other programs pass to a login shell.
        return first.hasPrefix("-") ? .shell(nil, args: args, loginName: false) : .command(args)
    }
}
