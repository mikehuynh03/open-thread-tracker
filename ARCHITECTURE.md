# Open Thread Tracker internals

## Follow a session

1. [Refresher](Sources/TrackerCore/Refresher.swift) joins [Facts](Sources/TrackerCore/Transcript.swift) (history) and [Live](Sources/TrackerCore/LiveSessions.swift) (current location and status). [OtherAgents](Sources/TrackerCore/OtherAgents.swift) coordinates non-Claude readers. Preserve agent prefixes and native IDs. Share Orca lists through [OnePass](Sources/TrackerCore/OnePass.swift) and retry failed sources independently.
2. [Threads](Sources/TrackerCore/Threads.swift) groups sessions. [PageState](Sources/TrackerCore/PageState.swift) supplies actions to [row.js](Sources/TrackerApp/Web/row.js). The UI returns the original session, reply and target IDs. Keep grouping and selection stable across refreshes.
3. [Actions](Sources/TrackerCore/Actions.swift) rechecks ownership and current state. Orca uses pane checks. [AnswerRoutes](Sources/TrackerCore/AnswerRoutes.swift) handles Claude plugin and T3 replies where supported. Keep OpenCode and Gemini open-only. See [platform support](README.md#what-works-where).
4. [Store](Sources/TrackerCore/Store.swift) saves local settings and session metadata in `state.json`. Read external session stores without changing them. [T3Threads](Sources/TrackerCore/T3Threads.swift) snapshots SQLite and its write-ahead log.

## Pick the right host

| Change | Start here |
| --- | --- |
| macOS app and web bridge | [App](Sources/TrackerApp/App.swift) and [Page](Sources/TrackerApp/Page.swift) |
| Linux or Windows | [Electron](desktop/main.js), [preload](desktop/preload.js) and [Swift host](Sources/TrackerHost/main.swift) |
| Editor terminal selection | [EditorWindows](Sources/TrackerCore/EditorWindows.swift), [desktop adapter](desktop/editors.js), [extension](editors/vscode/extension.js) and [checks](Tests/EditorChecks.js) |
| Another reader | Follow [Gemini](Sources/TrackerCore/GeminiSessions.swift) or [OpenCode](Sources/TrackerCore/OpenCodeSessions.swift). Test ambiguous matches and unavailable stores before adding actions. |

## Past issues

Use `git show <hash>` for the original change. Search the linked test file for the named case.

| Symptom | Cause and guard | Regression |
| --- | --- | --- |
| T3 blocked Claude or Codex replies | A running child marked the parent busy. Exempt only separate, running T3-owned children. Keep active parent checks. | `cd8ab47` [aRunningT3ChildDoesNotHoldUpAnAnswerToItsFinishedParent](Tests/TrackerCoreTests/T3RouteTests.swift) |
| T3 cards disappeared | A failed read looked like a missing database. Keep the last list until absence is confirmed. | `c8583f4` [aFolderHeMayNotReadRightNowKeepsTheLastAnswer](Tests/TrackerCoreTests/T3ThreadsTests.swift) |
| Wrong terminal owner | A reused PID matched a cached parent. Reject parents newer than their children. | `0eafb1c` [aNumberThatWentToALaterProgramIsNoParent](Tests/TrackerCoreTests/OtherSystemsTests.swift) |
| Expensive icon refresh | Unchanged icons were reread. Reuse the hash while the cached copy exists. | `d040846` [unchangedIconsReuseTheirCopyAndMissingCopiesAreRebuilt](Tests/TrackerCoreTests/ProjectLooksTests.swift) |

See [design regressions](DESIGN.md#regressions-to-check) for shortcuts and motion.
