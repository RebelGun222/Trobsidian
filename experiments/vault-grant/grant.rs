#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct WorkerId(pub u64);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct PickerTicket(WorkerId, u64);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ReadTicket(WorkerId, u64);

pub struct VaultGrant<Root> {
    owner: WorkerId,
    serial: u64,
    picker: Option<u64>,
    grant: Option<(u64, Root)>,
}

impl<Root> VaultGrant<Root> {
    pub fn new(owner: WorkerId) -> Self {
        Self { owner, serial: 0, picker: None, grant: None }
    }

    /// Called by the host after a visible action, not by a generic worker event.
    pub fn begin_picker(&mut self, owner: WorkerId) -> Option<PickerTicket> {
        if owner != self.owner {
            return None;
        }
        self.serial = self.serial.checked_add(1)?;
        self.picker = Some(self.serial);
        Some(PickerTicket(owner, self.serial))
    }

    /// The host validates the folder before passing it. None is Cancel.
    /// True acknowledges the active dialog, and does not imply a new grant.
    pub fn complete_picker(&mut self, ticket: PickerTicket, root: Option<Root>) -> bool {
        if ticket.0 != self.owner || self.picker != Some(ticket.1) {
            return false;
        }
        self.picker = None;
        if let Some(root) = root {
            self.grant = Some((ticket.1, root));
        }
        true
    }

    pub fn begin_read(&self, owner: WorkerId) -> Option<(ReadTicket, &Root)> {
        if owner != self.owner {
            return None;
        }
        let (generation, root) = self.grant.as_ref()?;
        Some((ReadTicket(owner, *generation), root))
    }

    pub fn may_deliver(&self, ticket: ReadTicket) -> bool {
        self.begin_read(ticket.0).is_some_and(|(current, _)| ticket == current)
    }

    pub fn revoke(&mut self) {
        self.picker = None;
        self.grant = None;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    const W: WorkerId = WorkerId(8);

    #[test]
    fn read_only_after_the_right_worker_has_a_chosen_folder() {
        let mut grant = VaultGrant::new(W);
        assert!(grant.begin_read(W).is_none());
        assert!(grant.begin_picker(WorkerId(9)).is_none());
        let ticket = grant.begin_picker(W).unwrap();
        assert!(grant.complete_picker(ticket, Some("A")));
        assert!(grant.begin_read(WorkerId(9)).is_none());
        assert_eq!(grant.begin_read(W).unwrap().1, &"A");
    }

    #[test]
    fn cancellation_keeps_current_folder_and_valid_reads() {
        let mut grant = VaultGrant::new(W);
        let first = grant.begin_picker(W).unwrap();
        assert!(grant.complete_picker(first, Some("A")));
        let (before, _) = grant.begin_read(W).unwrap();
        let second = grant.begin_picker(W).unwrap();
        assert!(grant.complete_picker(second, None));
        assert_eq!(grant.begin_read(W).unwrap().1, &"A");
        assert!(grant.may_deliver(before));
    }

    #[test]
    fn folder_change_invalidates_pending_reads_but_not_current_reads_until_confirmed() {
        let mut grant = VaultGrant::new(W);
        let first = grant.begin_picker(W).unwrap();
        grant.complete_picker(first, Some("A"));
        let (old, _) = grant.begin_read(W).unwrap();
        let second = grant.begin_picker(W).unwrap();
        assert!(grant.may_deliver(old));
        assert!(grant.complete_picker(second, Some("B")));
        assert!(!grant.may_deliver(old));
        let (current, root) = grant.begin_read(W).unwrap();
        assert_eq!(root, &"B");
        assert!(grant.may_deliver(current));
    }

    #[test]
    fn stale_picker_reply_cannot_override_newer_choice() {
        let mut grant = VaultGrant::new(W);
        let old = grant.begin_picker(W).unwrap();
        let current = grant.begin_picker(W).unwrap();
        assert!(!grant.complete_picker(old, Some("A")));
        assert!(grant.complete_picker(current, Some("B")));
        assert!(!grant.complete_picker(current, Some("A")));
        assert_eq!(grant.begin_read(W).unwrap().1, &"B");
    }

    #[test]
    fn revocation_blocks_pending_reads_and_pending_picker_replies() {
        let mut grant = VaultGrant::new(W);
        let first = grant.begin_picker(W).unwrap();
        grant.complete_picker(first, Some("A"));
        let (read, _) = grant.begin_read(W).unwrap();
        let picker = grant.begin_picker(W).unwrap();
        grant.revoke();
        assert!(!grant.may_deliver(read));
        assert!(!grant.complete_picker(picker, Some("B")));
        assert!(grant.begin_read(W).is_none());
        let new = grant.begin_picker(W).unwrap();
        assert!(grant.complete_picker(new, Some("C")));
        assert!(!grant.may_deliver(read));
    }

    #[test]
    fn worker_restart_cannot_inherit_or_accept_tickets_from_a_previous_worker() {
        let mut first = VaultGrant::new(W);
        let choose = first.begin_picker(W).unwrap();
        first.complete_picker(choose, Some("A"));
        let (old_read, _) = first.begin_read(W).unwrap();
        let delayed = first.begin_picker(W).unwrap();
        let new_id = WorkerId(9);
        let mut replacement = VaultGrant::new(new_id);
        assert!(replacement.begin_read(new_id).is_none());
        assert!(!replacement.may_deliver(old_read));
        assert!(!replacement.complete_picker(delayed, Some("A")));
    }
}
