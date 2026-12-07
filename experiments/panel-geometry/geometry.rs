#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Bounds { pub x: i32, pub y: i32, pub width: i32, pub height: i32 }

/// Convert a visible pane and its clip rectangle, both in parent-client logical
/// points, to physical client coordinates. Reject invalid or empty geometry.
///
/// This is a geometry probe, not a windowing/composition integration. The host
/// must supply the actual current scale and hide the child on modal overlap.
pub fn child_bounds(
    panel: [f64; 4],
    clip: [f64; 4],
    client_px: [i32; 2],
    scale: f64,
    visible: bool,
) -> Option<Bounds> {
    let sane = |r: [f64; 4]| r.iter().all(|n| n.is_finite()) && r[0] < r[2] && r[1] < r[3];
    if !visible || !scale.is_finite() || scale <= 0.0 ||
        client_px.iter().any(|&v| v <= 0) || !sane(panel) || !sane(clip) {
        return None;
    }
    let within = |point: f64, axis: usize| (point * scale).clamp(0.0, f64::from(client_px[axis]));
    // Round edges inward so the native surface never draws outside the clip,
    // including gaps smaller than a physical pixel.
    let x = within(panel[0].max(clip[0]), 0).ceil() as i32;
    let y = within(panel[1].max(clip[1]), 1).ceil() as i32;
    let right = within(panel[2].min(clip[2]), 0).floor() as i32;
    let bottom = within(panel[3].min(clip[3]), 1).floor() as i32;
    if right <= x || bottom <= y { return None; }
    Some(Bounds { x, y, width: right - x, height: bottom - y })
}

#[cfg(test)]
mod tests {
    use super::*;
    const WIDE: [f64; 4] = [0.0, 0.0, 1000.0, 1000.0];

    #[test]
    fn clips_inwards_when_scale_is_fractional() {
        let panel = [10.25, 30.25, 206.75, 120.75];
        assert_eq!(child_bounds(panel, WIDE, [960, 720], 1.25, true),
            Some(Bounds { x:13, y:38, width:245, height:112 }));
        assert_eq!(child_bounds(panel, WIDE, [960, 720], 1.50, true),
            Some(Bounds { x:16, y:46, width:294, height:135 }));
    }

    #[test]
    fn limits_to_visible_dock_clip_and_physical_client() {
        let panel = [-4.0, -70.0, 500.0, 1000.0];
        let clip = [-67.0, 10.1, 150.25, 900.0];
        assert_eq!(child_bounds(panel, clip, [220, 100], 1.50, true),
            Some(Bounds { x:0, y:16, width:220, height:84 }));
    }

    #[test]
    fn hidden_or_subpixel_child_has_no_window_bounds() {
        assert_eq!(child_bounds(WIDE, WIDE, [960, 720], 1.0, false),None);
        assert_eq!(child_bounds([3.2, 4.2, 3.7, 4.7], WIDE, [960, 720], 1.0, true),None);
        assert_eq!(child_bounds([1000.0,0.0,1001.0,1.0], WIDE, [960,720], 1.0, true),None);
        assert_eq!(child_bounds([-2.0,-2.0,0.0,0.0], WIDE, [960,720], 1.0, true),None);
    }

    #[test]
    fn nonfinite_or_invalid_inputs_do_not_place_a_child() {
        assert_eq!(child_bounds(WIDE,WIDE,[960,720],f64::NAN,true),None);
        assert_eq!(child_bounds([0.0,0.0,f64::INFINITY,120.0],WIDE,[960,720],1.0,true),None);
        assert_eq!(child_bounds(WIDE,[30.0,50.0,20.0,80.0],[960,720],1.0,true),None);
        assert_eq!(child_bounds(WIDE,WIDE,[0,720],1.0,true),None);
        assert_eq!(child_bounds(WIDE,WIDE,[960,720],0.0,true),None);
    }
}
