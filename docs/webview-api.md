# Trobsidian: proposed host integration (not implemented by API 8)

Target: upstream TrorPad 0.54.0. Do not invoke unknown host methods.

- src/app/actions.rs: Action::Preview opens a browser, not a plugin panel.
- src/text/preview.rs: local HTML server, no plugin bridge.
- src/app/plugins/ui.rs: generic widgets and hardcoded special panels.
- src/plugins/wasm.rs: host dispatch, no list_dir or mkdir.

Requested: docked ui.webview with offline assets, sandbox, typed bidirectional events; host sends note identity, text, revision and theme; JS sends validated open/edit/save intents. No shell, raw filesystem access, arbitrary native commands or remote pages in the bridge. External navigation separately approved. Add list_dir and mkdir under fs grant with canonical root containment, symlink checks and bounded enumeration. Version edits and preserve native undo/save. Provide a native fallback for unsupported platforms. Acceptance: real reading view inside dock tab, one source document, no external browser or chat UI, no shell confirmation for normal browsing. This is a proposal, not supported functionality in API 8.
