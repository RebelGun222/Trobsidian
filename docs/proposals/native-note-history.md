# Note navigation within Trobsidian (§4.1.1)

Keep a bounded history for the notes pane, separate from TrorPad's open files. The buttons operate only inside the note reader; this slice neither registers shortcuts in the editor nor restores scroll positions. It does not persist note paths.

1. Reproduce duplicate opens, Back/Forward, a failed read, a replacement forward branch and the history limit with built WASM.
2. Store paths only after successful read. Reopening the exact same visit should not create a duplicate. A successful new visit after Back truncates the forward list; a failed read preserves the current note and history cursor.
3. Clear history when the project root or independent vault changes. Match the panel event's grant for a modern vault before issuing reads. Leave native files and permissions unchanged.
4. Test this in the worker separately from the active native-picker acceptance branch. A future native GUI test must verify button placement and reader scroll before making this part of an archive.
