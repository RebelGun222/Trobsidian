# In-note anchor request model

Isolated proof for workspace-plan 4.1.2, 5.1.2 and 6.2.2. No native tab,
filesystem call, or visual navigation is implemented here.

1. Give each rendered document an opaque view token bound to the granted
   vault, note, and content revision. Repainting an identical document keeps
   the token. Reopening it after visiting another note does not.
2. Use generated heading IDs, not heading labels, for routing. Duplicate
   labels can resolve to two different IDs. This model does not extract
   headings; it consumes the IDs supplied by the renderer.
3. Accept at most one explicit scroll request for the active view. Consume
   once only after the current reader layout can resolve that exact heading.
   Do not reuse stale requests from a different note, vault, revision, or
   earlier visit. The previous scroll history remains a separate concern.
4. Integration gate: use actual rendered heading bounds in the same reader
   pane. Test duplicate headings, wrapped/narrow layouts, rapid navigation,
   and stale clicks on real Windows before including this in a preview.

Run: `node --test experiments/outline/anchor-requests.test.mjs`.
