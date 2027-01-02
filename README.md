# Open Thread Tracker

A small app for macOS, Linux and Windows that shows local Claude Code, Codex, OpenCode and Gemini CLI sessions in a floating row. Point at a project icon to see its open threads. Each card shows the agent and the app it runs in, with a picture from the conversation when there is one.

<img src="docs/demo.gif" width="960" alt="A short clip in six steps. The app is installed with three commands. Claude runs in Orca and Codex in Warp. While someone types in Warp, Claude asks a question and its card opens by itself. Control+Option+1 answers it, with an Undo before the answer reaches Claude. A finished OpenCode session is removed from the row, also with an Undo. A click on Claude's card brings its terminal in Orca to the front.">

<sub>The tracker in this clip is its real interface with made-up sessions. The windows and keys around it are drawn.</sub>

A red dot means a session needs you. A blue dot means one is working. Click a card to switch back to its terminal or app.

On macOS a card opens by itself when a session asks something. It stays for 8 seconds, and the pointer on it stops the time. Control+Option+1 to 3 press the card's buttons while it is open. Otherwise those keys are free.

A question opens a card only if the session ends its turn with the line from [Show questions on the card](#show-questions-on-the-card). A menu the tracker can detect, such as Claude's permission prompts, opens one without it.

At most one card a minute opens for a new question. Others wait behind "1 more" on an open card or as red dots. In a call or a game, or with the screen locked, cards wait until afterwards. No card opens for a session in front of you. Outside Orca and T3 Code the tracker can't tell which terminal you see, so none opens for any session in the app in front. In tmux it doesn't know the app at all, so a card can open there for the session you are looking at. While the row is tucked away, no card opens.

To switch this off, click the tracker's icon in the menu bar and pick "Open a card when a session asks". The check mark is on at first. Linux and Windows show only the red dot.

The row appears after you send a message in a terminal or in T3 Code. It skips editor chat panels and background jobs. Claude sessions linked by a handoff or a numbered thread name can share a card. If the same session runs twice, the tracker leaves it out until it can tell which copy to show.

## Compatibility

The tracker recognizes **Claude Code, Codex, OpenCode and Gemini CLI** by the local sessions they create. You can switch models without changing the tracker. For example, an OpenCode session using a model through OpenRouter still appears as OpenCode. The tracker needs no model API key. In T3 Code, the supported drivers are `claudeAgent` and `codex`.

| Where you run the agent | macOS 15+ | Linux | Windows |
| --- | --- | --- | --- |
| Claude Code in a local terminal | Yes | Yes | Yes |
| Codex CLI in a local terminal | Yes | Yes | No |
| OpenCode or Gemini CLI in a local terminal | Yes | Yes | No |
| Claude Code or Codex in local T3 Code | Yes | Yes | Yes |

An IDE's integrated terminal counts as a local terminal. Sessions inside WSL and remote editor windows are outside the local tracker. See [What works where](#what-works-where) for editor support and reply options.

## Install

All supported agents use the same tracker installation. In an interactive terminal the installer offers optional connections for the tools it finds. Press Return to skip any prompt. A noninteractive install skips all prompts. Tracking requires no reply plugin.

### macOS

You need macOS 15 or later and a Swift 6.2 or newer toolchain with the macOS SDK, such as Xcode 26 or its command line tools. No signing identity is required.

```sh
git clone https://github.com/mikehuynh03/open-thread-tracker
cd open-thread-tracker
bash scripts/bundle.sh --install
```

This builds the app on your Mac, puts it in `~/Applications`, stops running copies of Open Thread Tracker and starts the installed build. If you keep projects in Documents, Desktop or Downloads, macOS asks whether the tracker may read files there. It needs that for project names and icons. Answer the question soon, because other apps can hang on those folders while it is open. To have it start by itself, click its icon in the menu bar and pick Start at login.

To revisit setup, run `bash scripts/setup.sh`. You can also connect an editor individually. Reload its windows once after connecting. You can also give the path to the editor's `.app`.

```sh
bash scripts/connect-editor.sh "Visual Studio Code"
bash scripts/connect-editor.sh Cursor
bash scripts/connect-editor.sh Kiro
bash scripts/connect-editor.sh "Antigravity IDE"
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

To connect a VS Code-based editor later, use its command below. Reload its windows once after connecting.

```sh
node scripts/connect-editor.mjs code
node scripts/connect-editor.mjs cursor
```

To remove it, turn off Start at login in its menu, quit it there and delete the folder above. If you connected an editor, uninstall the Open Thread Tracker extension in it. On Linux also delete `open-thread-tracker.desktop` in `~/.local/share/applications` and `~/.config/autostart`, on Windows its shortcut in the Start menu. Its data is in `~/.local/share/open-thread-tracker` or `%LOCALAPPDATA%\open-thread-tracker`.

## Optional replies

On macOS and Linux, install the local Claude Code plugin once for all interactive terminals. It delivers the answer to Claude without typing into the terminal. Run `/reload-plugins` in Claude sessions that are already open.

```sh
bash scripts/connect-answers.sh claude
```

On macOS, connect T3 Code separately for Claude and Codex replies. This requires the `t3` command and a running local T3 server with orchestration protocol 2. It grants the tracker orchestration read and operate access for one year. The key stays in the tracker's data folder on this Mac.

```sh
bash scripts/connect-answers.sh t3
```

To disconnect, run the corresponding command below before removing the app. To renew an expired T3 key, disconnect T3 and connect it again.

```sh
bash scripts/connect-answers.sh --undo-claude
bash scripts/connect-answers.sh --undo-t3
```

## What works where

| App | A click on a session | Claude replies | Codex replies |
| --- | --- | --- | --- |
| Orca | Selects the session's pane | Empty prompt | Verified idle pane with an empty prompt |
| T3 Code | Opens its `t3code://` thread link | T3 connection | T3 connection |
| VS Code, Cursor, Kiro, Antigravity IDE, Windsurf and compatible editors | The extension selects the matching local terminal. Otherwise the tracker opens the app | Claude plugin | No |
| Warp | Selects the pane when Warp supplies a link. Otherwise it opens the app | Claude plugin | No |
| Zed | Opens the session folder on macOS. A subfolder may open in a new window | Claude plugin | No |
| Terminal, iTerm, PyCharm and other terminal hosts | Activates the app when the tracker can identify it | Claude plugin | No |

For **OpenCode and Gemini CLI**, click the card to return to the session. Answer in its terminal. Removing the card hides it and leaves the terminal running, including in Orca. If several sessions share a folder and the tracker cannot tell which one is active, you may see a terminal card without a conversation title.

For Gemini CLI, a reply with no `For you:` line may be indistinguishable from a pause before a tool runs. The tracker leaves the status unknown in that case.

OpenCode does not record every session switch. The card can show the previous conversation until your next message. While a terminal could be using a session, the tracker leaves that session out of Find to avoid opening a second copy.

For Codex replies in Orca, add `session-id` to the existing `status_line` list under `[tui]` in `~/.codex/config.toml`. The tracker checks the session ID under the prompt against the writer locks and the latest reply. If it cannot confirm the match, use the terminal. Removing a card closes a Codex pane only when the tracker can verify it is idle and the prompt is empty.

The row shows T3 Code's active Claude and Codex threads for a week after the last turn. Settling or archiving a thread takes it off the row. A snoozed thread returns if the snooze ends within that week. Even if you use T3 Code in a browser, the computer needs an app that opens `t3code://` links.

On Linux and Windows a click brings the terminal's window forward. If one terminal program has several windows, as GNOME Terminal does, that can be another of them. Programs under Wayland can't raise each other's windows, so there it only works for programs that still use X11. An editor with the extension selects the right terminal there too, but its window can stay behind.

On the Mac, if the app is on another Space, the tracker goes there first, and says so when it can't. If the app has windows on several Spaces, the tracker can't tell which one has your session. It then helps to turn on "When switching to an application, switch to a Space with open windows" in System Settings, under Desktop & Dock.

Use **Find a session** to search closed threads or show the ones active in the last seven days. A T3 Code result opens by link even if its folder is gone. T3 Code manages the agent itself.

Click a closed terminal session to resume it if its folder still exists. OpenCode history is limited to the 200 most recently updated sessions. Reconnect your editor if you installed the extension before version 1.3.0.

- For a session last seen in Orca, the tracker uses a matching workspace if Orca is running.
- For a supported editor, the extension can run `claude --resume`, `codex resume`, `opencode --session` or `gemini --resume` in a new terminal in a trusted local window containing that folder.
- Without a matching editor window, with Orca closed, or when the tracker never saw the session open, it copies a command to paste into zsh or bash, or into PowerShell on Windows. Check the terminal first if the tracker says it couldn't confirm a start.

## Show questions on the card

To show questions on cards, add this instruction to `~/.claude/CLAUDE.md` for Claude or `~/.codex/AGENTS.md` for Codex.

```
End every turn with one last line: `For you: <question> (<answer> / <answer>)` when you need me to go on, else `For you: nothing`.
```

Without a question line, the red dot still appears when Claude waits at a menu such as a permission prompt. Answer those prompts in the terminal, even in Orca.

## What it reads, and what it doesn't do

- It reads Claude sessions in `~/.claude`. On macOS and Linux it reads Codex rollouts, the session index, status line settings and writer lock information under `~/.codex` or `CODEX_HOME`. The tracker leaves session stores unchanged. It also looks for Git roots and project icons in your working folders.
- On macOS and Linux it reads the OpenCode database and log under `~/.local/share/opencode` and Gemini CLI history under `~/.gemini/tmp`. If you set `XDG_DATA_HOME` for OpenCode or `GEMINI_CLI_HOME` for Gemini, start the tracker with the same value. Custom `OPENCODE_DB` locations are unsupported.
- For T3 Code 0.1.18, it reads `environment-id` in `~/.t3/userdata`. Set `T3CODE_HOME` for the tracker to use another T3 home. It reads the thread list from a private temporary copy of `statev2.sqlite` and its write-ahead log, then removes the copy. If a read fails, the row keeps the last good list and the tracker won't start a second Claude.
- It checks process ancestry and reads process information, on the Mac with `ps`. It keeps `TERM_PROGRAM`, `ORCA_PANE_KEY`, `WARP_FOCUS_URL`, `CODEX_HOME`, `GEMINI_CLI_HOME`, `XDG_DATA_HOME` and `OPENCODE_DB` from the environment.
- On macOS, while cards may open by themselves, each refresh asks the system which app is in front and whether that is a game, whether a microphone or camera is in use, and whether the screen is locked or asleep. This needs no permission. The tracker never listens or records.
- It saves its settings, session notes, app paths, project and app icons, and copies of session pictures in its data folder.
- The tracker has no analytics and uses local connections only. Claude Code and apps you open have their own network behavior.
- The extension listens on a private Unix socket, or on Windows on a named pipe. Other processes running as your user can also request a terminal switch or a resume.
- Removing a card gives you eight seconds to undo. Only Orca panes can be closed, with confirmation for work in progress. In other apps the session keeps running and can reappear after your next message.

[Lavish](https://www.npmjs.com/package/lavish-axi) is optional. The tracker reads project settings and page status in `~/.lavish-axi`. When it recognizes an active page for a thread, a button opens the session and the page together. Starting a stopped Lavish server requires `npx` and a local or cached copy of `lavish-axi`.

## Working on the tracker

[Design](DESIGN.md) covers cards and shortcuts. [Architecture](ARCHITECTURE.md) traces a session across platforms. See [past issues](ARCHITECTURE.md#past-issues) and [agent instructions](AGENTS.md) before a fix.

To build without restarting the installed app, run `bash scripts/bundle.sh` on macOS or `node scripts/bundle.mjs` on Linux and Windows. Both write to `build/`.

## Tests

```sh
swift test
node --test Tests/EditorChecks.js
bash Tests/PageChecks/run.sh
bash Tests/SetupChecks.sh
claude plugin test ./claude-mod
```

The setup checks use temporary command stubs on macOS and Linux. The plugin checks require the Claude CLI. The editor checks use Node.js with a simulated editor. The page checks run in headless browsers and use `npx` to fetch `agent-browser`. On Linux and Windows, `node Tests/DesktopChecks.mjs` checks the built app with the real pointer and keyboard, so leave both alone while it runs.

## Licence

[MIT](LICENSE)
