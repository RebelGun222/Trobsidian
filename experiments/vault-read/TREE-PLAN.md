# Selected-folder sidebar tree (§3.1)
1. Add contract tests on two real, separate synthetic folders with duplicate paths, an empty directory, hidden/config entries, non-Markdown files, a rejected link and bounded scans. Run the contract with an empty implementation first.
2. Enumerate via the selected handle. Reuse the read policy for relative paths and for traversing folders. Return only file/folder names, exact relative identifiers, and the partial flag; do not read note contents to build the tree.
3. Check ordering, UTF-8/JSON compatibility with the native renderer, the count, depth and encoded size. Run on Linux and Windows before connecting it to the picker. Keep this experiment outside the shipped build.
