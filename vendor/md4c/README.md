# MD4C

Upstream: https://github.com/mity/md4c/tree/729e6b8b320caa96328968ab27d7db2235e4fb47 (release 0.5.2).
Upstream license: [LICENSE.md](LICENSE.md).

Trobsidian carries only the parser, entity table and HTML renderer. The local
HTML renderer avoids WASI standard I/O, restricts links to web URLs and
fragments, replaces images with their descriptions (no resource requests),
renders wiki-link labels, and supports simple Obsidian highlights in text
tokens. Raw Markdown HTML is disabled by the calling code.

Local parser patch: heading callbacks also report the first content byte,
so reading and source outline use the same CommonMark parse.
