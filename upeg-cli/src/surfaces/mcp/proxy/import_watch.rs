//! Relay the host's completed import phase to one stdio session.

use std::io::Write;
use std::sync::mpsc::{self, RecvTimeoutError, TryRecvError};
use std::thread::{Builder, JoinHandle};
use std::time::Duration;

use serde_json::Value;

use crate::infrastructure::attach::healthz_json;
use crate::infrastructure::discovery::DiscoveredHost;
use crate::infrastructure::mcp_imports::{
    IMPORTS_PENDING_FIELD, IMPORTS_PENDING_MCP_META, MCP_IMPORTS_FIELD,
};

const POLL_INTERVAL: Duration = Duration::from_millis(500);
const MAX_MISSED_PROBES: u8 = 3;
const STOP_GRACE: Duration = Duration::from_millis(500);

pub(super) fn pending_after_initialize(frame: &str) -> bool {
    let Ok(response) = serde_json::from_str::<Value>(frame) else {
        return false;
    };
    let result = &response[super::FIELD_RESULT];
    result["capabilities"]["tools"]["listChanged"] == true
        && result["_meta"][IMPORTS_PENDING_MCP_META] == true
}

pub(super) struct Watch {
    stop: mpsc::Sender<()>,
    finished: mpsc::Receiver<()>,
    worker: Option<JoinHandle<()>>,
}

impl Watch {
    pub(super) fn start(
        host: DiscoveredHost,
        mut out: impl Write + Send + 'static,
    ) -> Option<Self> {
        let (stop, stopped) = mpsc::channel();
        let (signal_finished, finished) = mpsc::channel();
        let worker = Builder::new()
            .name("upeg-mcp-import-watch".into())
            .spawn(move || {
                let _signal_finished_on_drop = signal_finished;
                let mut missed = 0;
                while stopped.recv_timeout(POLL_INTERVAL) == Err(RecvTimeoutError::Timeout) {
                    let health = healthz_json(&host);
                    match health
                        .as_ref()
                        .and_then(|body| body[IMPORTS_PENDING_FIELD].as_bool())
                    {
                        Some(true) => missed = 0,
                        Some(false) => {
                            if health.is_some_and(|body| body[MCP_IMPORTS_FIELD]["state"] == "done")
                                && host.verify().is_ok()
                                && stopped.try_recv() == Err(TryRecvError::Empty)
                            {
                                crate::surfaces::mcp::write_tools_list_changed(&mut out);
                            }
                            return;
                        }
                        None => {
                            missed += 1;
                            if missed == MAX_MISSED_PROBES {
                                return;
                            }
                        }
                    }
                }
            })
            .ok()?;
        Some(Self {
            stop,
            finished,
            worker: Some(worker),
        })
    }
}

impl Drop for Watch {
    fn drop(&mut self) {
        let _ = self.stop.send(());
        // A blocked stdout pipe must not hold session shutdown open.
        if self.finished.recv_timeout(STOP_GRACE) == Err(RecvTimeoutError::Disconnected)
            && let Some(worker) = self.worker.take()
        {
            let _ = worker.join();
        }
    }
}
