# Reader history toolbar and Windows check (§4.1.1)

1. Build the WASM fixture first. A host that advertises `workspace_native_history` receives the existing Back/Forward button nodes in a bounded `workspace_navigation` row, outside the reader document. Hosts without that optional capability keep the original inline controls.
2. Draw the row above the split reader's ScrollArea; do not add a native editor tab, menu item, keyboard shortcut, or host filesystem access. Keep the existing per-vault scroll state and validate note generations as before.
3. In an independent Windows-only verification workflow, open a real test vault through the system picker, choose a long note, scroll it, choose a second, Back, Forward. Require the previous actual ScrollArea offset, zero for the new note, and the same two button widgets visibly actionable. Use only ephemeral synthetic notes and debug-opt-in telemetry. No archive from this workflow.
