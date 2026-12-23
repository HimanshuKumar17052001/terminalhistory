import THCore

extension Subcommands {
    static func completions(_ p: ArgumentParser) throws {
        let words = names.joined(separator: " ")
        switch p.positional.first {
        case "zsh": print("#compdef th\n_th() { (( CURRENT == 2 )) && compadd -- \(words) || _files }\nif [[ $funcstack[1] == _th ]]; then _th \"$@\"; else compdef _th th; fi")
        case "bash": print("_th() { [ \"$COMP_CWORD\" -eq 1 ] && COMPREPLY=($(compgen -W '\(words)' -- \"${COMP_WORDS[1]}\")); }\ncomplete -o default -F _th th")
        case "fish": print("complete -c th -n __fish_use_subcommand -f -a '\(words)'")
        default: throw UsageError(usage: "usage: th completions zsh|bash|fish")
        }
    }
}
