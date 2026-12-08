# Native surface comparison, Trobsidian plan §2.3.1

Goal: check whether a natively drawn note can live in the same `trobsidian/notes`
pane without booting a browser runtime. This is a throwaway host patch against
TrorPad `7e1d1c76e7dc260ae9b06bef247e95cefe7f2695`, not a plugin update.
It is separate from the WebView2 patch. No dependency or lockfile changes in
the host; the fixture uses the host's exact egui version in a small test crate.

1. Assert the native path can paint a title and body, scroll to the end and
   accept a real egui text event without losing the buffer on a mode switch.
2. Integrate only into the existing, registered note pane, behind both
   `trobsidian-native-spike` and `TROR_NATIVE_SPIKE=1`. Reuse the host's UI clip
   and theme. No child window, browser, editor buffer API, disk or network
   access in the surface module. Content is synthetic and in memory.
3. Build and run the exact fixture tests against the patched pinned host on
   Windows. Then add an actual desktop smoke: open the same plugin from its
   menu, check paint/input/wheel and native PHP isolation. Compare eligible
   WFP traffic with a stock-host control, accounting for unrelated host
   connections. Local tests and a Windows build alone do not prove this.
4. Keep §2.1 open for IME, screen reader and mixed DPI until verified on the OS.
   Evaluate host shortcut routing separately: native widgets share the
   host's event loop, unlike the WebView2 child.

The reader understands only the synthetic subset (heading, prose, bullets,
literal text). It is not CommonMark, not ready for note links or user files,
not Live Preview, and not a substitute for the API/distribution decision.
