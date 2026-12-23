import Foundation

/// The block `th setup` adds to the shell's startup file. It tells the recorder the working
/// directory and every command. Recording works without it, but then commands cannot be listed.
/// See `CommandLog` for the format.
public enum ShellHook {
    static let begin = "# >>> terminalhistory >>> (removed by `th uninstall`)"
    static let end = "# <<< terminalhistory <<<"

    /// The startup file and code for `shell`, or nil if it is not a supported shell.
    public static func target(shell: String, home: URL, zdotdir: String? = nil) -> (file: URL, code: String)? {
        let fm = FileManager.default
        // The tty check keeps shells in other terminals, which may inherit the variables, from reporting here.
        switch (shell as NSString).lastPathComponent {
        case "zsh":
            let dir = zdotdir.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) } ?? home
            return (dir.appendingPathComponent(".zshrc"), """
            if [[ -n "$TH_SESSION_DIR" && "$TTY" == "$TH_SESSION_TTY" ]]; then
              zmodload zsh/datetime 2>/dev/null
              __th_preexec() { __th_ran=1; { print -rN -- S $$ "$EPOCHREALTIME" "$PWD" "${1:-$3}" >>| "$TH_SESSION_DIR/commands" } 2>/dev/null }
              __th_precmd() {
                local s=$?
                { print -r -- "$PWD" >| "$TH_SESSION_DIR/cwd" } 2>/dev/null
                [[ -n "${__th_ran-}" ]] && { print -rN -- E $$ "$EPOCHREALTIME" $s >>| "$TH_SESSION_DIR/commands" } 2>/dev/null
                __th_ran=
              }
              precmd_functions=(__th_precmd ${precmd_functions:#__th_precmd})
              preexec_functions=(${preexec_functions:#__th_preexec} __th_preexec)
            fi
            """)
        case "bash":
            // Login shells read only the first of these that exists.
            let file = [".bash_profile", ".bash_login", ".profile"].map { home.appendingPathComponent($0) }.first { fm.fileExists(atPath: $0.path) }
            return (file ?? home.appendingPathComponent(".bash_profile"), """
            if [ -n "$TH_SESSION_DIR" ] && [ -n "$BASH_VERSION" ] && [ "$(tty)" = "$TH_SESSION_TTY" ]; then
              __th_precmd() {
                local s=$? n=0 last re='^ *([0-9]+)[* ] *([0-9]+) (.*)$'
                { printf '%s\\n' "$PWD" >| "$TH_SESSION_DIR/cwd"; } 2>/dev/null
                last=$(HISTTIMEFORMAT='%s ' history 1)
                if [[ $last =~ $re ]]; then
                  n=${BASH_REMATCH[1]}
                  if [ "${__th_last:-$n}" != "$n" ]; then
                    { printf '%s\\0' S $$ "${BASH_REMATCH[2]}" "$__th_dir" "${BASH_REMATCH[3]}" E $$ "$(date +%s)" $s >> "$TH_SESSION_DIR/commands"; } 2>/dev/null
                  fi
                fi
                __th_last=$n __th_dir=$PWD
                return $s
              }
              case "${PROMPT_COMMAND-}" in *__th_precmd*) ;; *) PROMPT_COMMAND="__th_precmd${PROMPT_COMMAND:+; $PROMPT_COMMAND}" ;; esac
            fi
            """)
        case "fish":
            return (home.appendingPathComponent(".config/fish/config.fish"), """
            if set -q TH_SESSION_DIR; and test (tty) = "$TH_SESSION_TTY"
                function __th_precmd --on-event fish_prompt
                    echo $PWD >"$TH_SESSION_DIR/cwd" 2>/dev/null
                end
                function __th_preexec --on-event fish_preexec
                    printf '%s\\0' S $fish_pid (date +%s) "$PWD" "$argv[1]" >>"$TH_SESSION_DIR/commands" 2>/dev/null
                end
                function __th_postexec --on-event fish_postexec
                    set -l s $status
                    printf '%s\\0' E $fish_pid (date +%s) $s >>"$TH_SESSION_DIR/commands" 2>/dev/null
                end
            end
            """)
        default: return nil
        }
    }

    /// Adds the block, replacing an earlier one. Leaves the rest of the file untouched.
    public static func install(_ code: String, into file: URL) throws {
        let old = try read(file)
        var text = remove(from: old)
        if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
        text += "\n\(begin)\n\(code)\n\(end)\n"
        if text != old { try write(text, file) }
    }

    /// Returns whether there was anything to remove.
    @discardableResult
    public static func uninstall(from file: URL) throws -> Bool {
        let old = try read(file)
        let text = remove(from: old)
        if text == old { return false }
        try write(text, file)
        return true
    }

    static func remove(from text: String) -> String {
        var t = text
        let blocks = [
            "\n?" + NSRegularExpression.escapedPattern(for: begin) + "\n[\\s\\S]*?" + NSRegularExpression.escapedPattern(for: end) + "\n?",
            "\n?# terminalhistory: cwd sidecar[^\n]*\n[\\s\\S]*?\nesac\n?",      // version 0.1
        ]
        for b in blocks { t = t.replacingOccurrences(of: b, with: "", options: .regularExpression) }
        return t
    }

    private static func read(_ file: URL) throws -> String {
        // A file that exists but cannot be read must not be mistaken for an empty one and overwritten.
        FileManager.default.fileExists(atPath: file.path) ? try String(contentsOf: file, encoding: .utf8) : ""
    }
    private static func write(_ text: String, _ file: URL) throws {
        // Follow symlinks, so that a dotfiles repository keeps its link.
        let real = file.resolvingSymlinksInPath()
        let fm = FileManager.default
        try fm.createDirectory(at: real.deletingLastPathComponent(), withIntermediateDirectories: true)
        let mode = try? fm.attributesOfItem(atPath: real.path)[.posixPermissions]
        try Data(text.utf8).write(to: real, options: .atomic)
        if let mode { try? fm.setAttributes([.posixPermissions: mode], ofItemAtPath: real.path) }
    }
}
