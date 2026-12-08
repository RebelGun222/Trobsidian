mod layout_jump;
pub use layout_jump::LayoutJump;

#[cfg(test)]
mod tests {
    use super::*;
    use egui::{Context, Pos2, RawInput, Rect, ScrollArea, Vec2};

    #[derive(Debug)]
    struct Frame {
        top: f32,
        first: Rect,
        second: Rect,
        viewport: Rect,
        applied: bool,
    }

    fn draw(
        ctx: &Context,
        width: f32,
        jump: &mut LayoutJump,
        user_offset: Option<f32>,
        tail: f32,
    ) -> Frame {
        let mut frame = None;
        let mut output = ctx.run_ui(
            RawInput {
                screen_rect: Some(Rect::from_min_size(Pos2::ZERO, Vec2::new(width, 420.0))),
                ..Default::default()
            },
            |ui| {
                let mut area = ScrollArea::vertical()
                    .id_salt("notes")
                    .animated(!jump.is_pending())
                    .max_height(240.0)
                    .auto_shrink([false, false]);
                if let Some(offset) = user_offset {
                    area = area.vertical_scroll_offset(offset);
                }
                let laid_out = area.show(ui, |ui| {
                    let title = "Повтор: одинаковый заголовок, который переносится на несколько строк в узком окне";
                    let first = ui.add(egui::Label::new(title).wrap()).rect;
                    jump.observe(1, first);
                    ui.add_space(700.0);
                    let second = ui.add(egui::Label::new(title).wrap()).rect;
                    jump.observe(2, second);
                    ui.add_space(tail);
                    (first, second, jump.finish(ui))
                });
                frame = Some(Frame {
                    top: laid_out.state.clamped_offset().y,
                    first: laid_out.inner.0,
                    second: laid_out.inner.1,
                    viewport: laid_out.inner_rect,
                    applied: laid_out.inner.2,
                });
            },
        );
        output.textures_delta.clear();
        frame.expect("egui must lay out the reader")
    }

    #[test]
    fn enters_the_second_identically_named_heading_using_the_actual_wrapped_rect() {
        for width in [180.0, 620.0] {
            let ctx = Context::default();
            let baseline = draw(&ctx, width, &mut LayoutJump::new(0), None, 300.0);
            assert!(baseline.second.top() > baseline.viewport.bottom());
            if width < 200.0 {
                assert!(baseline.second.height() > 48.0, "{baseline:?}");
            }
            let mut jump = LayoutJump::new(2);
            let request = draw(&ctx, width, &mut jump, None, 300.0);
            assert!(request.applied);
            let after = draw(&ctx, width, &mut jump, None, 300.0);
            assert!(!after.applied);
            assert!(after.top > 650.0, "{after:?}");
            assert!(
                after.second.top() >= after.viewport.top() - 3.0,
                "{after:?}"
            );
            assert!(after.second.bottom() < after.viewport.bottom(), "{after:?}");
            assert!(after.first.bottom() < after.viewport.top(), "{after:?}");
            let manually_scrolled = draw(&ctx, width, &mut jump, Some(325.0), 300.0);
            assert_eq!(manually_scrolled.top, 325.0);
        }
    }

    #[test]
    fn short_tail_clamps_the_jump_without_hiding_the_target() {
        let ctx = Context::default();
        draw(&ctx, 180.0, &mut LayoutJump::new(0), None, 18.0);
        let mut jump = LayoutJump::new(2);
        let request = draw(&ctx, 180.0, &mut jump, None, 18.0);
        assert!(request.applied);
        let after = draw(&ctx, 180.0, &mut jump, None, 18.0);
        assert!(!after.applied);
        assert!(after.top < 720.0, "{after:?}");
        assert!(after.second.top() > after.viewport.top(), "{after:?}");
        assert!(after.second.bottom() < after.viewport.bottom(), "{after:?}");
    }

    #[test]
    fn unknown_or_invalid_anchor_never_disturbs_the_existing_scroll_offset() {
        let ctx = Context::default();
        for anchor in [0, 3, 513] {
            let mut jump = LayoutJump::new(anchor);
            let frame = draw(&ctx, 300.0, &mut jump, Some(110.0), 300.0);
            assert_eq!(frame.top, 110.0);
            assert!(!frame.applied);
        }
    }
}
