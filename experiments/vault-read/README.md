# Scoped Markdown read experiment

Consume a host-owned directory handle. This prototype does not open the system picker or store a directory string. It also does not grant writes or integrate with the plugin. Scope/lifetime and redelivery are the job of the separate grant module. Validate the selected local root before constructing the handle; leave TrorPad's project root unchanged.

The read API accepts portable relative Markdown paths, opens one component at a time without following links and limits total input to 512 KiB. It checks the opened descriptor for file type, Windows reparse attributes, and multiple hard links. UTF-8 bytes are preserved, including BOM and CRLF. This does not certify mount policy, concurrent rename behavior on every filesystem, or the native picker. The next integration still needs a policy for removable/network folders and explicit review of concurrent namespace changes before shipping.

Upstream APIs: [directory handle](https://docs.rs/cap-std/4.0.3/cap_std/fs/struct.Dir.html), [directory no-follow](https://docs.rs/cap-fs-ext/4.0.3/cap_fs_ext/trait.DirExt.html), [file no-follow](https://docs.rs/cap-fs-ext/4.0.3/cap_fs_ext/trait.OpenOptionsFollowExt.html).

Run: `cargo test --locked`. The real tests use disposable folders; Windows uses a junction on its local filesystem. The experiment is not included in dev.6.

## Sidebar tree
`list_notes()` sends the existing `items` / `partial` contract: directory ids use `d:`, file ids use `n:`, and ids preserve each relative path. One root handle is used for both listing and opening. Listing checks metadata and file handles without reading file contents, and never reconstructs an absolute path for traversal.
The response scans at most 512 entries across the tree (including ignored entries), at most 12 folder levels, and stays within a conservative 128 KiB compact JSON budget. If the limit or a transient filesystem error hides entries, `partial` is set. Truncation does not establish a stable snapshot or pagination. Filenames are sorted folder first within the included subset. This is still an experiment, not the picker or dev.6.
