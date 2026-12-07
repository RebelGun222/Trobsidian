use trobsidian_panel_bridge_probe::{Accepted, Frame, LOCAL_ORIGIN, MAX_MESSAGE, MAX_REQUESTS, Payload, Reject, Session};

fn trusted() -> Frame<'static> { Frame {origin:LOCAL_ORIGIN,view_id:7,top_level:true} }
fn session() -> Session { Session::new(7, "vault-test", 2).unwrap() }
fn wire(id: &str, action: &str, payload: &str) -> String {
    format!(r#"{{"version":1,"requestId":"{id}","workspaceId":"vault-test","generation":2,"action":"{action}","payload":{payload}}}"#)
}

#[test]
fn accepts_only_two_explicit_typed_probe_messages() {
    let mut s = session();
    assert_eq!(s.accept(trusted(),wire("r-1","ping","{}").as_bytes()), Ok(Accepted {
        request_id: "r-1".into(), generation:2, payload:Payload::Ping,
    }));
    assert_eq!(s.accept(trusted(),wire("r-2","surface-ready",r#"{"width":960,"height":600}"#).as_bytes()).unwrap().payload,
        Payload::SurfaceReady {width:960,height:600});
    for action in ["read_file","write_file","open_url","network","invoke","exec","PING"] {
        assert_eq!(s.accept(trusted(),wire("r-3",action,"{}").as_bytes()),Err(Reject::UnsupportedAction));
    }
}

#[test]
fn verifies_native_origin_view_and_top_frame_before_reading_payload() {
    let mut s = session();
    let w = wire("r-1","ping","{}");
    for frame in [
        Frame {origin:"https://trobsidian.invalid.example",..trusted()},
        Frame {origin:"https://trobsidian.invalid/",..trusted()},
        Frame {origin:"about:blank",..trusted()},
        Frame {view_id:8,..trusted()},
        Frame {top_level:false,..trusted()},
    ] {
        assert_eq!(s.accept(frame,b"not JSON"),Err(Reject::UntrustedFrame));
        assert_eq!(s.accept(frame,w.as_bytes()),Err(Reject::UntrustedFrame));
    }
    assert!(s.accept(trusted(),w.as_bytes()).is_ok());
}

#[test]
fn rejects_stale_vault_or_generation_and_unsupported_protocol_version() {
    let mut s = session();
    let w = wire("r-1","ping","{}");
    for (from,to) in [("\"generation\":2","\"generation\":1"),("vault-test","somewhere-else")] {
        assert_eq!(s.accept(trusted(),w.replace(from,to).as_bytes()),Err(Reject::StaleSession));
    }
    assert_eq!(s.accept(trusted(),w.replace("\"version\":1","\"version\":9").as_bytes()),Err(Reject::Version));
    assert!(Session::new(0,"vault-test",2).is_err());
    assert!(Session::new(7,"vault-test",0).is_err());
    assert!(Session::new(7,"vault-test",9_007_199_254_740_992).is_err());
    assert!(Session::new(7,"",2).is_err());
    assert!(s.accept(trusted(),w.as_bytes()).is_ok());
}

#[test]
fn strict_schema_denies_extra_and_duplicate_fields_without_consuming_request_id() {
    let mut s = session();
    let w = wire("r-1","surface-ready",r#"{"width":1,"height":2}"#);
    for invalid in [
        w.replace("\"version\":1","\"version\":1,\"version\":1"),
        w.replace("\"version\":1","\"version\":1,\"origin\":\"https://trobsidian.invalid\""),
        w.replace("r-1","has spaces"),
    ] { assert_eq!(s.accept(trusted(),invalid.as_bytes()),Err(Reject::Malformed)); }
    for payload in [
        r#"{"width":1,"width":2,"height":2}"#, r#"{"width":1,"height":2,"extra":false}"#,
        r#"{"width":"960","height":2}"#, r#"{"width":0,"height":200}"#,
        r#"{"width":1,"height":8193}"#, "{}",
    ] { assert_eq!(s.accept(trusted(),wire("r-1","surface-ready",payload).as_bytes()),Err(Reject::BadPayload)); }
    assert_eq!(s.accept(trusted(),wire("p","ping",r#"{"path":"anything"}"#).as_bytes()),Err(Reject::BadPayload));
    assert!(s.accept(trusted(),w.as_bytes()).is_ok());
}

#[test]
fn rejects_large_and_invalid_utf8_inputs_before_dispatch() {
    let mut s = session();
    assert_eq!(s.accept(trusted(),&vec![b' ';MAX_MESSAGE+1]),Err(Reject::TooLarge));
    assert_eq!(s.accept(trusted(),&[0xff,0xff]),Err(Reject::Malformed));
    let w = wire("r-1","ping","{}");
    let padded = format!("{w}{}", " ".repeat(MAX_MESSAGE-w.len()));
    assert_eq!(padded.len(),MAX_MESSAGE);
    assert!(s.accept(trusted(),padded.as_bytes()).is_ok());
}

#[test]
fn replay_window_does_not_evict_or_grow_after_cap() {
    let mut s = session();
    for i in 0..MAX_REQUESTS {
        assert!(s.accept(trusted(),wire(&format!("r-{i}"),"ping","{}").as_bytes()).is_ok());
    }
    assert_eq!(s.accept(trusted(),wire("r-0","ping","{}").as_bytes()),Err(Reject::Replay));
    assert_eq!(s.accept(trusted(),wire("new","ping","{}").as_bytes()),Err(Reject::WindowFull));
    let mut next = Session::new(7, "vault-test", 3).unwrap();
    let fresh = wire("r-0","ping","{}").replace("\"generation\":2","\"generation\":3");
    assert!(next.accept(trusted(),fresh.as_bytes()).is_ok());
}

#[test]
fn arrays_are_not_wire_or_payload_objects() {
    let mut s = session();
    assert_eq!(s.accept(trusted(), br#"[1,"x","vault-test",2,"ping",{}]"#), Err(Reject::Malformed));
    assert_eq!(s.accept(trusted(), wire("x","ping","[]").as_bytes()), Err(Reject::BadPayload));
    assert_eq!(s.accept(trusted(), wire("x","surface-ready","[960,600]").as_bytes()), Err(Reject::BadPayload));
    assert!(s.accept(trusted(), wire("x","ping","{}").as_bytes()).is_ok());
}
