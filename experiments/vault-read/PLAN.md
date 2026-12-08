# Scoped note reads (§3.1)
1. Reproduce the desired read behavior and the explicit refusals on synthetic, disjoint vaults. Establish the missing-behavior failure before implementation.
2. Consume one already selected directory handle. Open path components one at a time without following symbolic links. Limit both the metadata size and actual bytes read, retain UTF-8 bytes when valid, and report typed failure.
3. Verify on Linux with real files and on Windows in CI. Keep this experiment unmounted from the TrorPad worker: the next integration must enforce a local-only system picker and the existing grant generation at delivery. No write/list/rename API in this slice.
