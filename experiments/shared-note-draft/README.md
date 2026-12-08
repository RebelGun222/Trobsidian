# Shared-note draft (spike, plan §3.2.4)

This prototype tests an in-memory contract, not TrorPad or any storage backend.
Run it with `node --test experiments/shared-note-draft/note-model.test.mjs`.

- The owner creates one model per granted vault and stable note identity, then shares that instance across all panes. A pane submits the generation it rendered; stale edits are rejected, and the pane must re-read or rebase the input gesture. Full-text replacement is a probe, not the planned transport for every keystroke.
- Watch notifications ask the host to read again; only the latest read ticket for this exact model can apply once. The host should coalesce bursts and request an authoritative read after every completed save, including if notifications arrived mid-save. Tickets never cross the process boundary.
- A clean note follows disk. A changed disk version under a draft appears alongside it. Saving is disabled until a fresh explicit review; keeping the draft rebases against the reviewed revision but does not write.
- One save can be in flight per model. The adapter receives the exact submitted text and expected disk revision. Subsequent typing survives a success or conflict. A failed operation does not clear a draft. The adapter must supply content-sensitive revisions and serialise writes across the host; an arbitrary external writer is not bound by them.
- No disk access, on-disk recovery, watcher, overwrite button, cross-process locks or encoding conversion. BOM/encoding/EOL bytes and atomic replacement need their own adapter tests. The UI for reviewing conflicts and handling stale edits still needs integration.
