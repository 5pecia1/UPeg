#![cfg(unix)]
#![allow(
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::panic,
    clippy::tests_outside_test_module,
    reason = "integration tests report fixture failures with assertions"
)]

use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::path::Path;
use std::process::{Child, Command, ExitStatus, Stdio};
use std::sync::mpsc::{Receiver, channel};
use std::time::{Duration, Instant};

use rustix::process::{Pid, Signal, kill_process, test_kill_process};
use serde_json::{Value, json};

const START_TIMEOUT: Duration = Duration::from_secs(5);
const STOP_TIMEOUT: Duration = Duration::from_secs(3);
const TOKEN: &str = "test-http-import-host-token";

fn eventually<T>(timeout: Duration, mut check: impl FnMut() -> Option<T>) -> Option<T> {
    let deadline = Instant::now() + timeout;
    loop {
        if let Some(value) = check() {
            return Some(value);
        }
        if Instant::now() >= deadline {
            return None;
        }
        std::thread::sleep(Duration::from_millis(10));
    }
}

struct Host {
    home: tempfile::TempDir,
    process: Child,
}

fn upeg(root: &Path) -> Command {
    let mut command = Command::new(env!("CARGO_BIN_EXE_upeg"));
    command
        .current_dir(root)
        .env("HOME", root.join("profile"))
        .env("UPEG_HOME", root)
        .env("UPEG_TOOLKITS_DIR", root.join("host-only-toolkit"))
        .env("UPEG_MCP_IMPORTS_DIR", root.join("mcp-imports"))
        .env("UPEG_PROJECT_MANIFEST_PATH", "off")
        .env("UPEG_WASM_DIR", root.join("unused-wasm"))
        .env("UPEG_HTTP_TOKEN", TOKEN)
        .env("TOKIO_WORKER_THREADS", "1")
        .env_remove("UPEG_MCP_IMPORT_CHILD");
    command
}

impl Host {
    fn start(addr: &str) -> Self {
        let home = tempfile::tempdir().unwrap();
        let root = home.path();
        let imports = root.join("mcp-imports");
        let toolkits = root.join("host-only-toolkit");
        std::fs::create_dir(&imports).unwrap();
        std::fs::create_dir(&toolkits).unwrap();
        // The import child does not inherit UPEG_TOOLKITS_DIR. It can only
        // see this tool if it incorrectly proxies back to the parent host.
        std::fs::write(
            toolkits.join("parent_fixture.toml"),
            r#"
id = "parent_fixture"
[[tools]]
id = "only"
description = "Tool available only in the parent host"
pegboard_units = "U1"
invoker = "External"
command = "true"
surfaces = ["http", "mcp"]
"#,
        )
        .unwrap();
        let arguments = [
            "-c",
            r#"echo $$ > "$1"; while [ ! -f "$2" ]; do sleep 0.05; done; exec "$3" mcp"#,
            "mcp-startup-fixture",
            root.join("upstream.pid").to_str().unwrap(),
            root.join("ready").to_str().unwrap(),
            env!("CARGO_BIN_EXE_upeg"),
        ]
        .map(str::to_string);
        std::fs::write(
            imports.join("local_fixture.toml"),
            format!("command = \"sh\"\nargs = {arguments:?}\nreexport = true\n",),
        )
        .unwrap();
        let process = upeg(root)
            .args(["host", "start", "--addr", addr])
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .spawn()
            .unwrap();
        Self { home, process }
    }

    fn discovery(&self) -> std::path::PathBuf {
        self.home.path().join("server.json")
    }

    fn wait_for_listener(&self) -> String {
        eventually(START_TIMEOUT, || {
            let discovery: Value =
                serde_json::from_slice(&std::fs::read(self.discovery()).ok()?).ok()?;
            let address = discovery["endpoint"].as_str()?.strip_prefix("http://")?;
            get_json(address, "/healthz")?;
            Some(address.to_string())
        })
        .expect("host must answer /healthz while the fixture is still starting")
    }

    fn upstream_pid(&self) -> Pid {
        eventually(START_TIMEOUT, || {
            let pid = std::fs::read_to_string(self.home.path().join("upstream.pid")).ok()?;
            Pid::from_raw(pid.trim().parse().ok()?)
        })
        .expect("upstream fixture must start")
    }

    fn allow_import(&self) {
        std::fs::write(self.home.path().join("ready"), []).unwrap();
    }

    fn wait_for_exit(&mut self) -> Option<ExitStatus> {
        eventually(STOP_TIMEOUT, || self.process.try_wait().unwrap())
    }

    fn stop(&mut self) {
        let pid = Pid::from_raw(i32::try_from(self.process.id()).unwrap()).unwrap();
        kill_process(pid, Signal::TERM).unwrap();
        assert!(
            self.wait_for_exit()
                .expect("graceful host shutdown")
                .success()
        );
        assert!(!self.discovery().exists());
    }
}

struct StdioMcp {
    process: Child,
    frames: Receiver<Value>,
}

impl StdioMcp {
    fn start(host: &Host) -> Self {
        let mut process = upeg(host.home.path())
            .arg("mcp")
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
            .unwrap();
        let stdout = process.stdout.take().unwrap();
        let (output, frames) = channel();
        std::thread::spawn(move || {
            for line in BufReader::new(stdout).lines() {
                let Ok(line) = line else { break };
                let frame = serde_json::from_str(&line).unwrap();
                if output.send(frame).is_err() {
                    break;
                }
            }
        });
        Self { process, frames }
    }

    fn request(&mut self, id: u32, method: &str) -> Value {
        let input = self.process.stdin.as_mut().unwrap();
        let frame = json!({ "jsonrpc": "2.0", "id": id, "method": method });
        writeln!(input, "{frame}").unwrap();
        self.next_frame()
    }

    fn next_frame(&self) -> Value {
        self.frames.recv_timeout(START_TIMEOUT).unwrap()
    }

    fn close(&mut self) {
        drop(self.process.stdin.take());
        assert!(
            eventually(STOP_TIMEOUT, || self.process.try_wait().unwrap())
                .expect("stdio MCP exits on EOF")
                .success()
        );
    }
}

impl Drop for StdioMcp {
    fn drop(&mut self) {
        let _ = self.process.kill();
        let _ = self.process.wait();
    }
}

impl Drop for Host {
    fn drop(&mut self) {
        if self.process.try_wait().ok().flatten().is_none() {
            if let Ok(pid) = i32::try_from(self.process.id())
                && let Some(pid) = Pid::from_raw(pid)
            {
                let _ = kill_process(pid, Signal::TERM);
            }
            if self.wait_for_exit().is_none() {
                let _ = self.process.kill();
                let _ = self.process.wait();
            }
        }
    }
}

fn start_request(address: &str, path: &str, accept: &str) -> std::io::Result<TcpStream> {
    let mut socket = TcpStream::connect(address)?;
    socket.set_read_timeout(Some(START_TIMEOUT))?;
    write!(
        socket,
        "GET {path} HTTP/1.1\r\nHost: {address}\r\nAuthorization: Bearer {TOKEN}\r\nAccept: {accept}\r\nConnection: close\r\n\r\n"
    )?;
    Ok(socket)
}

fn get_json(address: &str, path: &str) -> Option<Value> {
    let mut socket = start_request(address, path, "application/json").ok()?;
    let mut response = String::new();
    socket.read_to_string(&mut response).ok()?;
    let (headers, body) = response.split_once("\r\n\r\n")?;
    if !headers.starts_with("HTTP/1.1 200") {
        return None;
    }
    serde_json::from_str(body).ok()
}

fn open_events(address: &str) -> BufReader<TcpStream> {
    let mut stream = BufReader::new(start_request(address, "/mcp", "text/event-stream").unwrap());
    let mut status = String::new();
    stream.read_line(&mut status).unwrap();
    assert!(status.starts_with("HTTP/1.1 200"), "{status}");
    stream
}

fn assert_has_event(stream: &mut BufReader<TcpStream>, method: &str) {
    let deadline = Instant::now() + START_TIMEOUT;
    let mut line = String::new();
    while Instant::now() < deadline {
        line.clear();
        if stream.read_line(&mut line).unwrap() == 0 {
            break;
        }
        if line.contains(method) {
            return;
        }
    }
    panic!("SSE stream did not send {method}");
}

fn assert_not_running(pid: Pid) {
    assert_eq!(test_kill_process(pid), Err(rustix::io::Errno::SRCH));
}

#[test]
fn explicit_host_serves_before_imports_and_announces_the_completed_list() {
    let mut host = Host::start("127.0.0.1:0");
    let address = host.wait_for_listener();
    let pid = host.upstream_pid();
    assert_eq!(
        get_json(&address, "/healthz").unwrap()["importsPending"],
        true
    );
    let mut events = open_events(&address);
    let mut mcp = StdioMcp::start(&host);
    let initialize = mcp.request(1, "initialize");
    assert_eq!(initialize["id"], 1);
    assert_eq!(
        initialize["result"]["capabilities"]["tools"]["listChanged"],
        true
    );
    assert_eq!(initialize["result"]["_meta"]["upeg/importsPending"], true);
    let contains_import = |frame: &Value| {
        frame["result"]["tools"]
            .as_array()
            .unwrap()
            .iter()
            .any(|entry| entry["name"] == "local_fixture.num.hex_to_decimal")
    };
    let before = mcp.request(2, "tools/list");
    assert_eq!(before["id"], 2);
    assert!(!contains_import(&before));
    host.allow_import();
    assert_has_event(&mut events, "notifications/tools/list_changed");
    assert_eq!(
        mcp.next_frame()["method"],
        "notifications/tools/list_changed"
    );
    let after = mcp.request(3, "tools/list");
    assert_eq!(after["id"], 3);
    assert!(contains_import(&after));
    assert!(mcp.frames.recv_timeout(Duration::from_millis(800)).is_err());
    mcp.close();

    let mut settled = StdioMcp::start(&host);
    let initialize = settled.request(11, "initialize");
    assert_eq!(initialize["result"]["_meta"]["upeg/importsPending"], false);
    assert!(contains_import(&settled.request(12, "tools/list")));
    assert!(
        settled
            .frames
            .recv_timeout(Duration::from_millis(800))
            .is_err()
    );
    settled.close();
    let health = get_json(&address, "/healthz").unwrap();
    assert_eq!(health["importsPending"], false);
    assert_eq!(health["mcpImports"]["state"], "done");
    assert_eq!(health["mcpImports"]["serversLoaded"], 1);
    assert_eq!(health["mcpImports"]["serversFailed"], 0);
    assert!(
        health["mcpImports"]["tools"]
            .as_u64()
            .is_some_and(|count| count > 0)
    );

    let list = get_json(&address, "/v1/tools").unwrap();
    let names = list["tools"].as_array().unwrap();
    let contains = |wanted| names.iter().any(|tool| tool["name"] == json!(wanted));
    assert!(contains("local_fixture.num.hex_to_decimal"));
    assert!(contains("parent_fixture.only"));
    assert!(!contains("local_fixture.parent_fixture.only"));

    // The long-lived GET /mcp body stays open during shutdown. A graceful
    // stop must close it and reap the connected upstream.
    host.stop();
    assert_not_running(pid);
    std::io::copy(&mut events, &mut std::io::sink()).unwrap();
}

#[test]
fn stopping_while_the_upstream_is_silent_reaps_it_without_waiting_for_timeout() {
    let mut host = Host::start("127.0.0.1:0");
    let address = host.wait_for_listener();
    let pid = host.upstream_pid();
    assert_eq!(
        get_json(&address, "/healthz").unwrap()["importsPending"],
        true
    );
    let mut mcp = StdioMcp::start(&host);
    assert_eq!(
        mcp.request(1, "initialize")["result"]["_meta"]["upeg/importsPending"],
        true
    );
    mcp.close();
    host.stop();
    assert_not_running(pid);
}

#[test]
fn failed_bind_does_not_spawn_an_import_subprocess() {
    let listener = TcpListener::bind(("127.0.0.1", 0)).unwrap();
    let mut host = Host::start(&listener.local_addr().unwrap().to_string());
    assert!(
        !host
            .wait_for_exit()
            .expect("host refuses the occupied bind")
            .success()
    );
    assert!(!host.discovery().exists());
    assert!(!host.home.path().join("upstream.pid").exists());
}
