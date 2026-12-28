use std::fs;
use std::future::{Future, pending};
use std::io;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::Duration;

use serde::Serialize;
use tokio::io::{AsyncReadExt as _, AsyncWriteExt as _};
use tokio::runtime::{Builder, Handle, RuntimeFlavor};
use tokio::time::{Instant, sleep_until};
use upeg_core::ToolResult;
use upeg_runtime::{CancellationToken, active_cancellation};

use crate::NativeError;

const MAX_RESPONSE_BYTES: u64 = upeg_core::MAX_UNTRUSTED_OUTPUT_WIRE_BYTES;
const PROCESS_TIMEOUT: Duration = Duration::from_secs(120);
pub(super) const EXIFTOOL_DIR_ENV: &str = "UPEG_EXIFTOOL_DIR";

#[cfg(any(unix, windows))]
type ManagedChild = command_group::AsyncGroupChild;
#[cfg(not(any(unix, windows)))]
type ManagedChild = tokio::process::Child;

struct ChildGuard {
    child: ManagedChild,
    killed: bool,
}

impl ChildGuard {
    fn direct_child(&mut self) -> &mut tokio::process::Child {
        #[cfg(any(unix, windows))]
        {
            self.child.inner()
        }
        #[cfg(not(any(unix, windows)))]
        {
            &mut self.child
        }
    }

    fn kill(&mut self) {
        if !self.killed {
            self.killed = true;
            let _ = self.child.start_kill();
        }
    }
}

impl Drop for ChildGuard {
    fn drop(&mut self) {
        self.kill();
    }
}

fn exiftool_dir_for_host(executable: &Path) -> Option<PathBuf> {
    let bin_dir = executable.parent()?;
    if cfg!(target_os = "macos") && bin_dir.ends_with(Path::new("Contents/MacOS")) {
        return Some(bin_dir.parent()?.join("Resources/exiftool"));
    }
    Some(bin_dir.join("exiftool"))
}

pub(super) fn set_sidecar_resources(command: &mut Command, tool_id: &str) {
    command.env_remove(EXIFTOOL_DIR_ENV);
    if tool_id == "media.file_metadata"
        && let Ok(executable) = std::env::current_exe().and_then(fs::canonicalize)
        && let Some(directory) = exiftool_dir_for_host(&executable)
    {
        command.env(EXIFTOOL_DIR_ENV, directory);
    }
}

#[derive(Serialize)]
struct Request<'a> {
    abi_digest: &'a str,
    tool_id: &'a str,
    args: &'a serde_json::Value,
}

pub(super) fn request_bytes(
    abi_digest: &str,
    tool_id: &str,
    args: &serde_json::Value,
) -> Result<Vec<u8>, NativeError> {
    let mut bytes = serde_json::to_vec(&Request {
        abi_digest,
        tool_id,
        args,
    })
    .map_err(|error| NativeError::Process(error.to_string()))?;
    bytes.push(b'\n');
    Ok(bytes)
}

pub(super) fn check_cancelled(cancellation: Option<&CancellationToken>) -> Result<(), NativeError> {
    if cancellation.is_some_and(CancellationToken::is_cancelled) {
        return Err(NativeError::Cancelled);
    }
    Ok(())
}

async fn cancelled(cancellation: Option<&CancellationToken>) {
    match cancellation {
        Some(token) => token.cancelled().await,
        None => pending().await,
    }
}

fn process_error(error: io::Error) -> NativeError {
    NativeError::Process(error.to_string())
}

fn timed_out() -> NativeError {
    NativeError::Process("sidecar output timed out".into())
}

pub(super) fn execute(
    path: &Path,
    abi: &str,
    tool_id: &str,
    args: &serde_json::Value,
) -> Result<ToolResult, NativeError> {
    execute_with_timeout(path, abi, tool_id, args, PROCESS_TIMEOUT)
}

pub(super) fn execute_with_timeout(
    path: &Path,
    abi: &str,
    tool_id: &str,
    args: &serde_json::Value,
    timeout: Duration,
) -> Result<ToolResult, NativeError> {
    let cancellation = active_cancellation();
    check_cancelled(cancellation.as_ref())?;
    let deadline = Instant::now() + timeout;
    let request = request_bytes(abi, tool_id, args)?;
    let mut command = Command::new(path);
    set_sidecar_resources(&mut command, tool_id);
    command
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null());
    let result = block_on_sidecar(run_sidecar(
        command,
        request,
        deadline,
        cancellation.as_ref(),
    ));
    check_cancelled(cancellation.as_ref())?;
    let output = result?;
    let result =
        serde_json::from_slice(&output).map_err(|error| NativeError::Result(error.to_string()));
    check_cancelled(cancellation.as_ref())?;
    result
}

fn block_on_sidecar<T: Send>(
    future: impl Future<Output = Result<T, NativeError>> + Send,
) -> Result<T, NativeError> {
    let run = || {
        Builder::new_current_thread()
            .enable_all()
            .build()
            .map_err(process_error)?
            .block_on(future)
    };
    match Handle::try_current().map(|handle| handle.runtime_flavor()) {
        Err(_) => run(),
        Ok(RuntimeFlavor::MultiThread) => tokio::task::block_in_place(run),
        // A current-thread executor cannot suspend itself for `block_in_place`.
        Ok(_) => std::thread::scope(|scope| {
            std::thread::Builder::new()
                .spawn_scoped(scope, run)
                .map_err(process_error)?
                .join()
                .map_err(|_| NativeError::Process("sidecar worker panicked".into()))?
        }),
    }
}

async fn run_sidecar(
    command: Command,
    request: Vec<u8>,
    deadline: Instant,
    cancellation: Option<&CancellationToken>,
) -> Result<Vec<u8>, NativeError> {
    check_cancelled(cancellation)?;
    if Instant::now() >= deadline {
        return Err(timed_out());
    }
    let mut command = tokio::process::Command::from(command);
    command.kill_on_drop(true);
    #[cfg(any(unix, windows))]
    let managed = {
        use command_group::AsyncCommandGroup as _;
        command
            .group()
            .kill_on_drop(true)
            .spawn()
            .map_err(process_error)?
    };
    #[cfg(not(any(unix, windows)))]
    let managed = command.spawn().map_err(process_error)?;
    let mut child = ChildGuard {
        child: managed,
        killed: false,
    };
    let result = tokio::select! {
        biased;
        () = cancelled(cancellation) => Err(NativeError::Cancelled),
        () = sleep_until(deadline) => Err(timed_out()),
        result = collect_response(child.direct_child(), request) => result,
    };
    // Kill the group even when the leader already exited. A descendant can
    // still hold a pipe open or can have closed both pipes and kept running.
    child.kill();
    let _ = child.child.wait().await;
    result
}

async fn collect_response(
    child: &mut tokio::process::Child,
    request: Vec<u8>,
) -> Result<Vec<u8>, NativeError> {
    let mut stdin = child
        .stdin
        .take()
        .ok_or_else(|| NativeError::Process("missing child stdin".into()))?;
    let stdout = child
        .stdout
        .take()
        .ok_or_else(|| NativeError::Process("missing child stdout".into()))?;
    let write = async move {
        stdin.write_all(&request).await.map_err(process_error)?;
        stdin.flush().await.map_err(process_error)?;
        drop(stdin);
        Ok(())
    };
    let read = async move {
        let mut output = Vec::new();
        stdout
            .take(MAX_RESPONSE_BYTES + 1)
            .read_to_end(&mut output)
            .await
            .map_err(process_error)?;
        if output.len() as u64 > MAX_RESPONSE_BYTES {
            return Err(NativeError::Result("result exceeds output budget".into()));
        }
        Ok(output)
    };
    let ((), output) = tokio::try_join!(write, read)?;
    let status = child.wait().await.map_err(process_error)?;
    if !status.success() {
        return Err(NativeError::Process(format!("sidecar exited {status}")));
    }
    Ok(output)
}
