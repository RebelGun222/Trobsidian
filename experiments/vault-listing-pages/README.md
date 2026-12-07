# Trobsidian: listing pages

Independent core for §3.1.3 of the workspace plan. A native enumerator will
provide entries from exactly one authorized directory. This prototype does not
open directories, read files, or establish that a granted root is isolated.

The tree receives folders first and Markdown files next, in deterministic
ordinal order. The exact filename, including case and Unicode spelling, is
preserved. Known app folders and entries already classified as links or other
special files are omitted. Classification and containment are the responsibility
of the future platform adapter, not of string rules in this module.

A listing can be cancelled while the enumerator runs, accepts at most 20,000
inspected entries, and returns at most 128 entries per page. Enumeration
failure or an ambiguous duplicate aborts the listing rather than showing an
apparently complete partial result. Continuations apply to one in-memory
snapshot only; after refresh or navigation, the caller must restart at the
first page. Native filesystem updates can require a refresh; a snapshot here
does not make the underlying enumeration atomic. The cursor is an internal
Rust value, not a WebView capability or a serializable API token.

Run with `rustc --edition 2024 -D warnings --test listing.rs -o listing-tests`,
then `./listing-tests`. It uses synthetic inputs and no dependencies.
