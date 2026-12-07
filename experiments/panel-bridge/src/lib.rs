//! Test-only decoder: no native bridge or OS actions are attached.
use serde::Deserialize;
use serde_json::value::RawValue;
use std::collections::HashSet;

/// A test origin only. The production adapter must derive the actual origin,
/// top-frame status, and view ID from the trusted native event, not JSON.
pub const LOCAL_ORIGIN: &str = "https://trobsidian.invalid";
pub const MAX_MESSAGE: usize = 4096;
pub const MAX_REQUESTS: usize = 256;
const JS_MAX_INTEGER: u64 = 9_007_199_254_740_991;

#[derive(Clone, Copy, Debug)]
pub struct Frame<'a> {
    pub origin: &'a str,
    pub view_id: u64,
    pub top_level: bool,
}

#[derive(Debug, PartialEq, Eq)]
pub enum Payload {
    Ping,
    SurfaceReady { width: u16, height: u16 },
}

#[derive(Debug, PartialEq, Eq)]
pub struct Accepted {
    pub request_id: String,
    pub generation: u64,
    pub payload: Payload,
}

#[derive(Debug, PartialEq, Eq)]
pub enum Reject {
    UntrustedFrame,
    TooLarge,
    Malformed,
    Version,
    StaleSession,
    UnsupportedAction,
    BadPayload,
    Replay,
    WindowFull,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct Wire<'a> {
    version: u16,
    request_id: String,
    workspace_id: String,
    generation: u64,
    action: String,
    #[serde(borrow)]
    payload: &'a RawValue,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Ping {}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct SurfaceReady {
    width: u16,
    height: u16,
}

#[derive(Debug)]
pub struct Session {
    view_id: u64,
    workspace: String,
    generation: u64,
    seen: HashSet<String>,
}

fn valid_id(id: &str) -> bool {
    !id.is_empty() && id.len() <= 64 &&
        id.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_'))
}

impl Session {
    /// Called by the host for one document lifetime. The host must allocate a
    /// fresh generation on navigation, close/reopen, reconnect, or vault switch.
    pub fn new(view_id: u64, workspace: &str, generation: u64) -> Result<Self, Reject> {
        if view_id == 0 || !valid_id(workspace) || !(1..=JS_MAX_INTEGER).contains(&generation) {
            return Err(Reject::Malformed);
        }
        Ok(Self { view_id, workspace: workspace.into(), generation, seen: HashSet::new() })
    }

    pub fn accept(&mut self, frame: Frame<'_>, bytes: &[u8]) -> Result<Accepted, Reject> {
        if frame.origin != LOCAL_ORIGIN || frame.view_id != self.view_id || !frame.top_level {
            return Err(Reject::UntrustedFrame);
        }
        if bytes.len() > MAX_MESSAGE { return Err(Reject::TooLarge); }
        if !bytes.trim_ascii_start().starts_with(b"{") { return Err(Reject::Malformed); }
        let wire: Wire<'_> = serde_json::from_slice(bytes).map_err(|_| Reject::Malformed)?;
        if !valid_id(&wire.request_id) || !valid_id(&wire.workspace_id) { return Err(Reject::Malformed); }
        if wire.version != 1 { return Err(Reject::Version); }
        if wire.workspace_id != self.workspace || wire.generation != self.generation {
            return Err(Reject::StaleSession);
        }
        let payload = match wire.action.as_str() {
            "ping" => {
                if !wire.payload.get().starts_with('{') { return Err(Reject::BadPayload); }
                let _: Ping = serde_json::from_str(wire.payload.get()).map_err(|_| Reject::BadPayload)?;
                Payload::Ping
            }
            "surface-ready" => {
                if !wire.payload.get().starts_with('{') { return Err(Reject::BadPayload); }
                let s: SurfaceReady = serde_json::from_str(wire.payload.get()).map_err(|_| Reject::BadPayload)?;
                if !(1..=8192).contains(&s.width) || !(1..=8192).contains(&s.height) {
                    return Err(Reject::BadPayload);
                }
                Payload::SurfaceReady { width: s.width, height: s.height }
            }
            _ => return Err(Reject::UnsupportedAction),
        };
        if self.seen.contains(&wire.request_id) { return Err(Reject::Replay); }
        if self.seen.len() >= MAX_REQUESTS { return Err(Reject::WindowFull); }
        self.seen.insert(wire.request_id.clone());
        Ok(Accepted { request_id: wire.request_id, generation: self.generation, payload })
    }
}
