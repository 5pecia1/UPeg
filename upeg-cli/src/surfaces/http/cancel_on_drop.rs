//! "The consumer went away" as a value.
//!
//! Buffered requests keep the running dispatch's [`CancellationToken`] in
//! their waiting future. NDJSON and SSE streams move that guard into the
//! response body. A client disconnect drops the guard in either case.

use upeg_runtime::CancellationToken;

/// Cancels its token when dropped.
///
/// Cancelling after the dispatch has already finished — the ordinary end
/// of a stream, where the body is dropped once its last line is read —
/// has no effect on the completed call.
pub(in crate::surfaces::http) struct CancelOnDrop(CancellationToken);

impl CancelOnDrop {
    pub(in crate::surfaces::http) const fn new(token: CancellationToken) -> Self {
        Self(token)
    }
}

impl Drop for CancelOnDrop {
    fn drop(&mut self) {
        self.0.cancel();
    }
}
