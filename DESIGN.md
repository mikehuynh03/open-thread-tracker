# Open Thread Tracker

The row shows where work needs attention. A card identifies the session and its app, then gives the user a decision or a way back to that app. Render only the actions Swift supplies.

## Position and overflow

[shape.js](Sources/TrackerApp/Web/shape.js) anchors a horizontal strip to a corner. Keep 40 px tiles with 9 px gaps in a 58 px row. Grow the row with the project count. Reveal tools on hover. Open toward free space, above a bottom row, and centre expanded cards around the icons where space permits. On macOS, [Placement.swift](Sources/TrackerCore/Placement.swift) leaves 40 px for Orca’s tabs when present and moves the panel back inside a smaller display.

[drawCard](Sources/TrackerApp/Web/row.js) shows up to two sessions and a +N count for the rest. Find uses a scrollable list of 50 px rows. Up and Down move the mark and keep it visible. Enter opens the marked result. Preserve selection across updates and disable vanished targets in place.

## Reading a card

Follow [row.css](Sources/TrackerApp/Web/row.css) for system type and contrast. White labels sit on charcoal. Gold marks the current project, red-orange means waiting and blue means running. Use project colour and ink for the card. Follow the image or four-line title cover with app context, question and answers. Avoid repeating the cover title.

When asking, reduce the usual 16 px title to one muted 15 px line. Give the question 17 px and scroll after five lines. On macOS an automatic card shows one question at 19 px with a clock under the answers. Keep answer buttons at least 44 px tall. Keep the five-second answer Undo across refreshes. Preserve typing while the same reply target remains available.

## Regressions to check

Search the [page checks](Tests/PageChecks/row.js) by phrase.

- `ce401f1` corrected cards drifting as the surface widened. Offset the contents against the moving edge during opening, switching and folding. Keep `--outset` on the clip and icons so WebKit retains the surface transitions. Check “around the icons from the start” at intermediate frames and with reduced motion.
- `e43632c` fixed Option+digit shortcuts consuming typed characters on some keyboard layouts. Use Control+Option+1 through 3 on automatic cards only. Keep key hints intact when labels wrap. Check “at most three” and “a long answer leaves its shortcut whole”.
