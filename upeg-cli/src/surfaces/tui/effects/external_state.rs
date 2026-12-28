//! Poll shared state on a separate cadence from terminal input and rendering.

use std::time::{Duration, Instant, SystemTime};

use upeg_core::prefs::Tweaks;
use upeg_sources::pegboard;

use super::{State, read_locale_hint_from_env};

/// External edits should show up promptly without reading the store for each
/// keystroke or live-output frame.
const EXTERNAL_STATE_POLL_INTERVAL: Duration = Duration::from_millis(500);

fn external_state_poll_due(next: &mut Instant, now: Instant) -> bool {
    if now < *next {
        return false;
    }
    *next = now + EXTERNAL_STATE_POLL_INTERVAL;
    true
}

pub(super) struct ExternalState {
    next_poll: Instant,
    pegboard_revision: Option<u64>,
    tweaks_mtime: Option<SystemTime>,
}

impl ExternalState {
    pub(super) fn new() -> Self {
        Self {
            next_poll: Instant::now() + EXTERNAL_STATE_POLL_INTERVAL,
            pegboard_revision: pegboard::state_change_rev(),
            tweaks_mtime: tweaks_modified_time(),
        }
    }

    pub(super) fn poll(&mut self, state: &mut State) {
        if !external_state_poll_due(&mut self.next_poll, Instant::now()) {
            return;
        }
        if state.can_reload_external_pegboard()
            && let Ok(revision) = pegboard::probe_state_change_rev()
        {
            reload_external_pegboard_if_changed(
                state,
                &mut self.pegboard_revision,
                revision,
                load_current_pegboard_state,
            );
        }
        if state.can_reload_external_tweaks() {
            reload_external_tweaks_if_changed(
                state,
                &mut self.tweaks_mtime,
                tweaks_modified_time(),
                load_current_tweaks,
            );
        }
    }

    pub(super) fn pegboard_saved(&mut self) {
        if let Ok(revision) = pegboard::probe_state_change_rev() {
            self.pegboard_revision = revision;
        }
    }

    pub(super) fn tweaks_saved(&mut self) {
        self.tweaks_mtime = tweaks_modified_time();
    }
}

/// Pick up another surface's pegboard edits. Change detection is the
/// store's write revision ([`pegboard::state_change_rev`]) — under WAL
/// the database file's mtime does not reliably move on commit, so an
/// mtime probe here would silently stop seeing desktop edits.
pub(super) fn reload_external_pegboard_if_changed(
    state: &mut State,
    seen_rev: &mut Option<u64>,
    current_rev: Option<u64>,
    load_state: impl FnOnce() -> Option<pegboard::PegboardState>,
) {
    if current_rev == *seen_rev || !state.can_reload_external_pegboard() {
        return;
    }
    let Some(next) = load_state() else {
        return;
    };
    state.replace_pegboard_from_external_change(next);
    *seen_rev = current_rev;
}

fn load_current_pegboard_state() -> Option<pegboard::PegboardState> {
    let path = pegboard::state_path_from_env()?;
    pegboard::load_state_from_path(&path).ok()
}

pub(super) fn reload_external_tweaks_if_changed(
    state: &mut State,
    seen_mtime: &mut Option<SystemTime>,
    current_mtime: Option<SystemTime>,
    load_tweaks: impl FnOnce() -> Option<Tweaks>,
) {
    if current_mtime == *seen_mtime || !state.can_reload_external_tweaks() {
        return;
    }
    let Some(next) = load_tweaks() else {
        return;
    };
    state.replace_tweaks(next);
    *seen_mtime = current_mtime;
}

fn tweaks_modified_time() -> Option<SystemTime> {
    upeg_core::paths::tweaks_path()
        .as_deref()
        .and_then(upeg_runtime::persistence::modified_time)
}

fn load_current_tweaks() -> Option<Tweaks> {
    let path = upeg_core::paths::tweaks_path()?;
    let hint = read_locale_hint_from_env();
    Some(upeg_runtime::persistence::bootstrap_tweaks(&path, &hint))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn external_state_poll_waits_between_frames_and_does_not_catch_up() {
        let start = Instant::now();
        let mut next = start + EXTERNAL_STATE_POLL_INTERVAL;
        for millis in 0..100 {
            assert!(!external_state_poll_due(
                &mut next,
                start + Duration::from_millis(millis)
            ));
        }
        let late = start + 3 * EXTERNAL_STATE_POLL_INTERVAL;
        assert!(external_state_poll_due(&mut next, late));
        assert!(!external_state_poll_due(&mut next, late));
        assert!(external_state_poll_due(
            &mut next,
            late + EXTERNAL_STATE_POLL_INTERVAL
        ));
    }
}
