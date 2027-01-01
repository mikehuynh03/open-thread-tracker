#if !os(macOS)
import Foundation

/// Programs around a terminal session that are no app with a window: shells, and what keeps sessions or starts other programs.
private let withoutWindow = Set("""
    sh bash zsh fish dash ksh nu pwsh powershell cmd elvish xonsh tcsh csh wsl wslhost conhost openconsole tmux screen zellij dtach abduco script \
    node bun deno npm npx python python3 sudo su doas env nohup setsid timeout login sshd sshd-session mosh-server \
    systemd init explorer svchost services wininit winlogon userinit sihost claude codex opencode gemini git make direnv
    """.split(separator: " ").map(String.init))

/// How apps call themselves, where that isn't the name of their program.
private let names = [
    "code": "Visual Studio Code", "code-insiders": "VS Code Insiders", "codium": "VSCodium", "cursor": "Cursor", "windsurf": "Windsurf", "kiro": "Kiro", "antigravity": "Antigravity",
    "zed": "Zed", "zed-editor": "Zed", "warp": "Warp", "warp-terminal": "Warp", "warp-terminal-preview": "Warp", "orca-ide": "Orca",
    "windowsterminal": "Windows Terminal", "gnome-terminal-server": "Terminal", "kgx": "Console", "ptyxis-agent": "Ptyxis", "xfce4-terminal": "Terminal", "wezterm-gui": "WezTerm",
    "alacritty": "Alacritty", "kitty": "kitty", "ghostty": "Ghostty", "konsole": "Konsole", "idea64": "IntelliJ IDEA", "pycharm64": "PyCharm", "webstorm64": "WebStorm",
    "cmd": "Command Prompt", "powershell": "Windows PowerShell", "pwsh": "PowerShell",
]

/// Without folder and `.exe`, in small letters.
public func programName(_ path: String) -> String {
    let name = folders(in: path).last.map { $0.lowercased() } ?? ""
    return name.hasSuffix(".exe") ? String(name.dropLast(4)) : name
}

func appName(_ app: URL) -> String {
    let name = programName(app.path)
    return names[name] ?? name.prefix(1).uppercased() + name.dropFirst()
}

/// The innermost program that can have a window. Neither system says which one that is, so what surely has none is passed over.
func appAround(_ programs: [String]) -> URL? {
    programs.first { path in
        let name = programName(path)
        return !name.isEmpty && !withoutWindow.contains(name) && !withoutWindow.contains(String(name.prefix { $0 != "-" }))
            && name.wholeMatch(of: #/python[\d.]+|(gnome|plasma|cinnamon|xfce4|mate|lxqt|ksm)-?(shell|session.*|server)|plasmashell|sway|hyprland|i3|xfwm4|openbox|dwm|kwin.*|gdm.*|sddm.*|lightdm.*/#) == nil
    }.map { URL(filePath: $0) }
}
#endif
