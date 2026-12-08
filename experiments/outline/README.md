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

## Integration in slices

- [x] Serialize the heading's 1-based Markdown model index (1–512) and
  nesting level (1–6) on the same native widget that displays it. The WASM
  test runs real MD4C with duplicate Unicode labels, setext headings, quotes,
  BOM/CRLF, a fenced decoy, and 514 rendered headings. The last two remain
  readable but have no anchor. Older hosts ignore both extra fields.
- [ ] In the preview host, read only heading IDs and levels inside the
  current reader pane. Scope the outline controls to the current vault,
  note visit and render revision; keep the pending jump host-local.
- [ ] Prove the scroll bridge in a headless egui frame with actual response
  rectangles: jump to the second of two equal titles, including a wrapped
  title and a target near the bottom. Consume the target once after layout;
  do not displace restored scroll in a different note or vault.
- [ ] Put the outline control inside Trobsidian. Wide windows may show it
  beside the note; narrow windows may toggle a view inside the same tab.
  Keep keyboard focus usable. Run a Windows desktop test with real clicks
  and keys, verifying outline position, duplicate headings, window resize,
  file tree, Back/Forward, unchanged files, and no new top-level tab.

The ordinal is not a permanent wiki-link identifier and only has meaning in
the exact parsed view; it must not be persisted in note history as a link.

The separate egui 0.37 layout probe now exercises the scroll primitive on
actual widget rectangles, including a wrapped duplicate and a clamped jump at
the end of a note. It is not wired into TrorPad's reader yet. Use a host-local
one-shot request; prevent an older animated scroll from taking priority on its
application frame. The probe explicitly disables the ScrollArea animation for
that frame so the target appears on the next layout, then restores the normal
ScrollArea behavior.

Run: `cargo +1.100.1 test --locked --manifest-path experiments/outline/native-scroll/Cargo.toml`.

The preview host patch `docs/proposals/native-outline.patch` now mounts the
outline in the reader, with a right rail when wide and an in-pane drawer when
narrow. It takes the renderer's actual heading rectangles and has no path or
file actions. The candidate is experimental. The workflow tests Windows
separately before it can be considered for a downloadable build. The current
dev.8 download does not contain this feature.
