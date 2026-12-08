# Trobsidian Sidebar Implementation Plan

> Follow the accepted workspace plan §4.1.2. Keep the existing one-menu/one-center-tab contract.

1. Add a worker regression: when the host advertises the sidebar, the tree and note belong to different children of the same workspace; older hosts retain the existing view. Run it against dev.5 first.
2. Add a bounded native renderer for those two children. Wide: independent clipped scroll areas. Narrow: switch between Files and Note inside the tab; file selection shows the note, and the next switch returns to the same tree. Do not mount external docks or change file permissions, keys, or the native editor.
3. Add geometry tests including the breakpoint. On Windows, verify at a wide width that the tree and note are side by side, then resize and verify Files → click → Note → Files and preserved expansion with the same window and data. Preserve existing duplicate-name, error, profile and dirty-buffer checks.
4. Save screenshots and checks. Do not replace dev.5 until the exact Windows build passes the new checks.
