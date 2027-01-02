# Open Thread Tracker

[Build](README.md#working-on-the-tracker) · [Tests](README.md#tests) · [Session and action flow](ARCHITECTURE.md) · [Past issues](ARCHITECTURE.md#past-issues)

Read [DESIGN.md](DESIGN.md) before changing UI, motion or copy. Update the affected guide in the same change. For recurring bugs, link the fix and regression test.

This app tracks Claude Code, Codex, OpenCode and Gemini CLI. Check [compatibility](README.md#compatibility) before changing platform support. Keep discovery on the same `Facts` and `Live` model. Preserve editor routing and the macOS 15 minimum. Keep the public build independent of private integrations.

- Swift decides which actions a card can offer. The web view renders those choices and returns the original session, reply and target identifiers.
- Recheck ownership and current state before sending, closing or resuming. A cached display or an app label cannot authorize an action. Leave ambiguous sessions alone.
- Share unchanged reads across each refresh. Keep source failures independent and retry failed reads. Read external session stores without modifying them.
- Group visible threads once per redraw. Preserve the selected card, priority order and Undo when a refresh arrives.
- Add a regression test for each bug fix. Use synthetic sessions in tests. Keep real conversations and keys out of logs and fixtures.

## Keep changes small

- Check the existing readers, editor routes and fixtures before adding another. Share setup when the same behavior would otherwise need fixing in several places.
- Keep session and action rules in Swift tests, editor routing in editor checks, and user interactions and bridge messages in page checks. Add cases to the closest test when only the inputs change.
- Inspect one refresh result per state. Repeat a read only when the repeat matters, such as testing a cache or retry.
- Before removing code, check the macOS app, desktop host, web bridge, editor extension, saved data, scripts and `tracker-dump`. Before merging tests, identify where each distinct failure is still covered.

Run `swift test` and `bash Tests/PageChecks/run.sh`. Run `node --test Tests/EditorChecks.js` for editor behavior. Use headless browsers. Building a bundle for verification must leave the installed app running.

## Finish each task

- Put temporary test data and logs in a fresh directory for the task. Use a separate Swift scratch path when a build cache already exists. On macOS, set a short, unique `DIRHELPER_USER_DIR_SUFFIX` for Swift tests and check `NSTemporaryDirectory()`. Foundation can ignore `TMPDIR`.
- After verification, delete the temporary files and disposable build caches you created. Clean up on failure too, once diagnostics are captured and no process needs the files.
- Only remove a worktree's build cache if you created it for this task and the worktree is clean, unlocked and idle. Never delete a shared cache or sweep files by age or name.
- Keep source changes, deliverables, installed apps, session data, recordings and user scratch files. Leave anything of uncertain ownership alone.
- Verify cleanup before reporting completion. Mention any temporary files left behind and why.
