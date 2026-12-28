//! Bounded admission for synchronous host work.
//!
//! HTTP requests get a slot before submitting work to Tokio's blocking pool.
//! There is no HTTP wait queue: a client can retry a busy response. A slot
//! stays with its worker even if the client drops the request or stream.

use std::sync::Arc;

use axum::{
    Json,
    http::StatusCode,
    response::{IntoResponse, Response},
};
use tokio::{
    sync::{OwnedSemaphorePermit, Semaphore},
    task::JoinHandle,
};
use upeg_runtime::{CancellationToken, with_cancellation};

use super::cancel_on_drop::CancelOnDrop;
use crate::domain::execution::dispatch::dispatch_failure;

pub(crate) const HOST_BUSY_CODE: &str = "host_busy";
pub(crate) const HOST_BUSY_MESSAGE: &str = "the host is busy; retry the request shortly";

#[derive(Clone)]
pub(super) struct WorkPool(Arc<Semaphore>);

impl WorkPool {
    pub(super) fn new(limit: usize) -> Self {
        Self(Arc::new(Semaphore::new(limit)))
    }

    pub(super) fn reserve(&self) -> Result<WorkSlot, WorkError> {
        Arc::clone(&self.0)
            .try_acquire_owned()
            .map(WorkSlot)
            .map_err(|_| WorkError::Busy)
    }

    pub(super) async fn run<T: Send + 'static>(
        &self,
        work: impl FnOnce(&CancellationToken) -> T + Send + 'static,
    ) -> Result<T, WorkError> {
        self.reserve()?.run(work).await
    }

    pub(super) async fn respond<R: IntoResponse + 'static>(
        &self,
        work: impl FnOnce(&CancellationToken) -> R + Send + 'static,
    ) -> Response {
        self.run(move |cancel| {
            let response = work(cancel);
            if cancel.is_cancelled() {
                return StatusCode::NO_CONTENT.into_response();
            }
            response.into_response()
        })
        .await
        .unwrap_or_else(IntoResponse::into_response)
    }
}

pub(super) struct WorkSlot(OwnedSemaphorePermit);

impl WorkSlot {
    pub(super) async fn run<T: Send + 'static>(
        self,
        work: impl FnOnce(&CancellationToken) -> T + Send + 'static,
    ) -> Result<T, WorkError> {
        let (_cancel_on_drop, job) = self.spawn(work);
        job.await.map_err(|_| WorkError::WorkerStopped)?
    }

    pub(super) fn spawn<T: Send + 'static>(
        self,
        work: impl FnOnce(&CancellationToken) -> T + Send + 'static,
    ) -> (CancelOnDrop, JoinHandle<Result<T, WorkError>>) {
        let cancellation = CancellationToken::new();
        let guard = CancelOnDrop::new(cancellation.clone());
        let permit = self.0;
        let job = tokio::task::spawn_blocking(move || {
            let _permit = permit;
            if cancellation.is_cancelled() {
                return Err(WorkError::WorkerStopped);
            }
            Ok(with_cancellation(cancellation.clone(), || {
                work(&cancellation)
            }))
        });
        (guard, job)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum WorkError {
    Busy,
    WorkerStopped,
}

impl WorkError {
    pub(super) fn status(self) -> StatusCode {
        match self {
            Self::Busy => StatusCode::SERVICE_UNAVAILABLE,
            Self::WorkerStopped => StatusCode::INTERNAL_SERVER_ERROR,
        }
    }

    pub(super) fn message(self) -> &'static str {
        match self {
            Self::Busy => HOST_BUSY_MESSAGE,
            Self::WorkerStopped => "the host worker stopped before completing the request",
        }
    }
}

impl IntoResponse for WorkError {
    fn into_response(self) -> Response {
        let message = self.message();
        let code = match self {
            Self::Busy => HOST_BUSY_CODE,
            Self::WorkerStopped => "host_worker_stopped",
        };
        let mut body = dispatch_failure(code, message).to_canonical_json();
        if self == Self::Busy {
            body["hint"] = message.into();
        }
        (self.status(), Json(body)).into_response()
    }
}
