# Open Thread Tracker

A small app for macOS, Linux and Windows that shows local Claude Code sessions in a floating row. Point at a project icon to see its open threads. Each card shows one session and the app it runs in, with a picture from the conversation when there is one.

<img src="docs/demo.gif" width="960" alt="A short clip in four steps. The app is installed with three commands. Claude Code runs in Cursor and Warp. A red dot appears on a project in the tracker. A click on its card brings the right Cursor terminal to the front.">

<sub>The tracker in this clip is its real interface with made-up sessions. The windows around it are drawn.</sub>

A red dot means a session needs you. A blue dot means one is working. Click a card to switch back to its terminal or app.

The row appears after you send a message in a terminal or in T3 Code. It skips editor chat panels and background jobs. Sessions linked by a handoff or a numbered thread name can share a card. If the same session runs twice, the tracker leaves it out until it can tell which copy to show.

## Install

### macOS

You need macOS 15 or later and a Swift 6.2 or newer toolchain with the macOS SDK, such as Xcode 26 or its command line tools. No signing identity is required.

```sh
git clone https://github.com/mikehuynh03/open-thread-tracker
cd open-thread-tracker
bash scripts/bundle.sh --install
```

This builds the app on your Mac, puts it in `~/Applications` and starts it. If you keep projects in Documents, Desktop or Downloads, macOS asks whether the tracker may read files there. It needs that for project names and icons. Answer the question soon, because other apps can hang on those folders while it is open. To have it start by itself, click its icon in the menu bar and pick Start at login.

For VS Code or an editor built on it, run the command for your editor, then reload its windows once. You can also give the path to the editor's `.app`.

```sh
bash scripts/connect-editor.sh "Visual Studio Code"
bash scripts/connect-editor.sh Cursor
```

To remove it, quit it from its menu bar icon and delete `~/Applications/Open Thread Tracker.app`. Its data is in `~/Library/Application Support/open-thread-tracker`.

### Linux and Windows

You need [Swift](https://www.swift.org/install/) 6.2 or newer and [Node.js](https://nodejs.org) 22 or newer. On Windows, Swift also needs the Visual Studio build tools that its install page names.

```sh
git clone https://github.com/mikehuynh03/open-thread-tracker
cd open-thread-tracker
node scripts/bundle.mjs --install
```

This builds the app, puts it in `~/.local/opt/open-thread-tracker` or `%LOCALAPPDATA%\Programs\Open Thread Tracker`, adds it to your applications and starts it. On a system that doesn't let programs lock in their own pages, such as Ubuntu 24.04, it asks for your password once to give one file to root. Its menu is on the tray icon, with Start at login. If your desktop shows no tray icons, start the app a second time to get the menu.

For VS Code or an editor built on it, run this with the editor's command, then reload its windows once.

```sh
node scripts/connect-editor.mjs code
node scripts/connect-editor.mjs cursor
```

To remove it, turn off Start at login in its menu, quit it there and delete the folder above. If you connected an editor, uninstall the Open Thread Tracker extension in it. On Linux also delete `open-thread-tracker.desktop` in `~/.local/share/applications` and `~/.config/autostart`, on Windows its shortcut in the Start menu. Its data is in `~/.local/share/open-thread-tracker` or `%LOCALAPPDATA%\open-thread-tracker`.

## What works where

| App | A click on a session | Answer from the card |
| --- | --- | --- |
| Orca | Shows the session's pane using the CLI in `/Applications/Orca.app` | Yes, for a question with an empty prompt |
| Warp | Shows the pane when Warp supplies its session link. Otherwise the app comes forward | No |
| VS Code, Cursor, Kiro, Antigravity | The extension selects the terminal if it can match its process in a local window. Otherwise the app comes forward | No |
| T3 Code | Opens the thread by its `t3code://` link, even after T3 Code ends an idle Claude | No |
| Zed | Shows the window that has the session's folder open, not the exact terminal. A session started in a subfolder opens that subfolder in a new window | No |
| Terminal, iTerm and others | The app comes forward if macOS can identify it, but not one exact window. A detached shell such as tmux may have no app to open | No |

The row shows T3 Code's active Claude threads for a week after the last turn. Settling or archiving a thread takes it off the row. A snoozed thread returns if the snooze ends within that week. Even if you use T3 Code in a browser, the computer needs an app that opens `t3code://` links.

On Linux and Windows a click brings the terminal's window forward. If one terminal program has several windows, as GNOME Terminal does, that can be another of them. Programs under Wayland can't raise each other's windows, so there it only works for programs that still use X11. An editor with the extension selects the right terminal there too, but its window can stay behind. Claude Code inside WSL counts as another computer and doesn't show.

On the Mac, if the app is on another Space, the tracker goes there first, and says so when it can't. If the app has windows on several Spaces, the tracker can't tell which one has your session. It then helps to turn on "When switching to an application, switch to a Space with open windows" in System Settings, under Desktop & Dock.

Use **Find a session** to search closed threads or show the ones active in the last seven days. A T3 Code result opens by link even if its folder is gone. T3 Code starts Claude itself.

Click a closed terminal session to resume it if its folder still exists.

- For a session last seen in Orca, the tracker uses a matching workspace if Orca is running.
- For a supported editor, the extension can start Claude in a new terminal in a trusted local window containing that folder.
- Without a matching editor window, with Orca closed, or when the tracker never saw the session open, it copies a command to paste into zsh or bash, or into PowerShell on Windows. Check the terminal first if the tracker says it couldn't confirm a start.

## Show questions on the card

To show questions on cards, add this instruction to `~/.claude/CLAUDE.md`.

```
End every turn with one last line: `For you: <question> (<answer> / <answer>)` when you need me to go on, else `For you: nothing`.
```

Without a question line, the red dot still appears when Claude waits at a menu such as a permission prompt. Answer those prompts in the terminal, even in Orca.

## What it reads, and what it doesn't do

- It reads session files and transcripts in `~/.claude` without editing them. It also looks for Git roots and project icons in your working folders.
- For T3 Code 0.1.18, it reads `environment-id` in `~/.t3/userdata`. Set `T3CODE_HOME` for the tracker to use another T3 home. It reads the thread list from a private temporary copy of `statev2.sqlite` and its write-ahead log, then removes the copy. If a read fails, the row keeps the last good list and the tracker won't start a second Claude.
- It checks process ancestry and reads process information, on the Mac with `ps`. It keeps only `TERM_PROGRAM`, `ORCA_PANE_KEY` and `WARP_FOCUS_URL` from the environment.
- It saves its settings, session notes, app paths, project and app icons, and copies of session pictures in its data folder.
- The tracker has no analytics and uses local connections only. Claude Code and apps you open have their own network behavior.
- The extension listens on a private Unix socket, or on Windows on a named pipe. Other processes running as your user can also request a terminal switch or a resume.
- Removing a card gives you eight seconds to undo. Only Orca panes can be closed, with confirmation for work in progress. In other apps the session keeps running and can reappear after your next message.

[Lavish](https://www.npmjs.com/package/lavish-axi) is optional. The tracker reads project settings and page status in `~/.lavish-axi`. When it recognizes an active page for a thread, a button opens the session and the page together. Starting a stopped Lavish server requires `npx` and a local or cached copy of `lavish-axi`.

## Tests

```sh
swift test
node --test Tests/EditorChecks.js
bash Tests/PageChecks/run.sh
```

The editor checks use Node.js with a simulated editor. The page checks run in headless browsers and use `npx` to fetch `agent-browser`. On Linux and Windows, `node Tests/DesktopChecks.mjs` checks the built app with the real pointer and keyboard, so leave both alone while it runs.

## Licence

[MIT](LICENSE)
