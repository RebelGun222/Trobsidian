# Stage 1 migration: retire the former vault pane without resetting the dock

## Expected behavior

An upgrade may leave a saved dock entry for an ID that the new manifest no
longer declares. With the patch the new manifest names the former IDs in
`retired_panels`. The loader computes the same persisted key as the original
panel. Only declarations from loaded, non-broken plugins are considered,
are scoped to the declaring plugin ID, and are checked against **all** currently
registered pane keys before removal. Repeating the operation is harmless.

The host strips retired instances from the dock and related detached/window
size records; invalid placement hints anchored to one of these instances are
removed. It does not reset the layout, close native documents, or discard
another plugin's pane. The existing `notes` pane keeps its original ID.
Trobsidian declares `vault` retired. Unmodified TrorPad ignores the new field,
and on that version the old blank pane may still need closing once.

## Run locally

Target: vanilla TrorPad 0.54.0, commit
`7e1d1c76e7dc260ae9b06bef247e95cefe7f2695`. For a **test checkout only**:

```sh
git apply --check /path/to/retired-plugin-panels.patch
git apply /path/to/retired-plugin-panels.patch
cargo test --locked retired
cargo test --locked ui_plugin_panel_upgrade -- --ignored --test-threads=1
```

The first command suite checks stable keys, valid and conflicting declarations,
optional manifest field, idempotency, and cleanup of attached/detached layout
records. The UI test exercises plugin reload using two fixture plugins plus a
native PHP document. The Windows job runs the same tests after the reference
job, in a disposable upstream checkout, without changing upstream.

This is a compatibility patch for a **test build** of TrorPad. It does not
include the new editor surface or independent vault permissions. A patched host
must be accepted or distributed separately before calling the upgrade seamless
for users of current official TrorPad.
