# Per-note scrolling in the native reader (§4.1.1)

1. Verify the WASM reader publishes a page key after a read succeeds, retains it on a failed read, and changes scope when a vault is changed. Keep exact path spelling and do not persist keys.
2. On transition only, set the native ScrollArea's initial offset to the recorded value for the displayed note, or zero when it has none. Read the actual clamped offset back from egui after paint. Do not force the offset every frame. Keep at most 32 entries in memory, scoped to the current vault. Reset them when the scope changes.
3. Apply this only to the split reader. The files sidebar and native editor retain their existing scroll behavior. Carry out a real GUI test before adding this to a Windows preview: long note A scroll, switch B starts from top, Back restores A, switching to a new vault resets. No shortcuts or installation bundle in this experiment.
