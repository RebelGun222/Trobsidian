# Read-only vault grant lifecycle model

This host-side Rust experiment models ownership and grant invalidation only.
The concrete `Root` must be a validated host-owned folder, and `WorkerId` an identity allocated by the host and never reused for a new worker lifetime. Neither identifier proves permission if accepted from worker input.
The integration must enforce the visible picker gesture, perform bounded reads through a safe filesystem adapter, and check `may_deliver` before returning data. This model does not itself open a dialog or touch disk.

Run from this directory: `rustc --edition 2024 --test grant.rs -o /tmp/vault-grant-test && /tmp/vault-grant-test`.
