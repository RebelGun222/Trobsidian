use egui::{Align, Rect, Ui, style::ScrollAnimation};

/// One layout pass in the active reader only. The caller must validate the
/// view token and call finish at the end of that reader's ScrollArea body.
pub struct LayoutJump {
    anchor: Option<u16>,
    bounds: Option<Rect>,
}

impl LayoutJump {
    pub fn new(anchor: u16) -> Self {
        Self {
            anchor: (1..=512).contains(&anchor).then_some(anchor),
            bounds: None,
        }
    }

    pub fn is_pending(&self) -> bool {
        self.anchor.is_some()
    }

    pub fn observe(&mut self, anchor: u16, rect: Rect) {
        if self.anchor == Some(anchor)
            && self.bounds.is_none()
            && rect.is_finite()
            && rect.is_positive()
        {
            self.bounds = Some(rect);
        }
    }

    pub fn finish(&mut self, ui: &Ui) -> bool {
        self.anchor = None;
        let Some(rect) = self.bounds.take() else {
            return false;
        };
        ui.scroll_to_rect_animation(rect, Some(Align::Min), ScrollAnimation::none());
        true
    }
}
