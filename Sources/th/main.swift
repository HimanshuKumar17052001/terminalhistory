import Darwin
import Foundation
import THCore

// `th` is both the user's login shell and a command. It decides which one it is
// from how it was started; in shell mode it must never fail to give the user a shell.
let args = CommandLine.arguments
switch Invocation.parse(args, insideSession: ShellWrapper.isInsideSession(), stdinIsTTY: isatty(STDIN_FILENO) != 0) {
case .shell(let shell, let shellArgs, let loginName):
    ShellWrapper.run(shell: shell, args: shellArgs, loginName: loginName)
case .command(let commandArgs):
    exit(Subcommands.run(commandArgs))
}
