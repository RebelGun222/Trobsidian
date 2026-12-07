# Trobsidian: exact text format inspection

Independent prototype for the byte-preservation part of §3.2.1. It accepts
bytes already obtained by the future authorized native reader. Original
bytes are borrowed unchanged; UTF-8 text exposes the original newline
sequences, an explicit leading-BOM flag, and LF/CRLF/CR/mixed/none
metadata. Unsupported encoding is exposed without editable text or
lossy conversion. Files over 512 KiB are rejected, including any BOM.

This code does not do filesystem I/O, provide an editing conversion,
issue revisions, or save bytes. The native adapter must enforce scope
and bound the actual read; revision and save/conflict handling are separate
gates.

Run `rustc --edition 2024 -D warnings --test note_text.rs -o note-text-tests`,
then `./note-text-tests`.
