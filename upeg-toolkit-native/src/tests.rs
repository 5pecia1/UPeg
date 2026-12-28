use super::*;

use std::io::Write as _;
use std::process::Command;
use upeg_toolkit_catalog::NativeArtifact;

use crate::artifact::{artifact_dir, verified_file};
use crate::process::{EXIFTOOL_DIR_ENV, request_bytes, set_sidecar_resources};
#[cfg(unix)]
use crate::process::{execute, execute_with_timeout};

#[test]
fn borrowed_request_preserves_native_wire_bytes() {
    let args = serde_json::json!({
        "z": "line 1\nline 2\t\"한글\"\\",
        "a": [null, true, false, -0.0, 1.932e-7_f64, u64::MAX],
        "nested": {"b": 1, "a": 2}
    });
    let previous = serde_json::json!({"abi_digest": "abi", "tool_id": "num.test", "args": args});
    let mut expected = serde_json::to_vec(&previous).expect("serialize original wrapper");
    expected.push(b'\n');
    let actual = request_bytes("abi", "num.test", &args).expect("serialize borrowed wrapper");
    assert_eq!(actual, expected);
}

#[test]
fn exiftool_resources_are_configured_only_for_file_metadata() {
    let mut command = Command::new("sidecar");
    set_sidecar_resources(&mut command, "media.file_metadata");
    let executable = fs::canonicalize(std::env::current_exe().unwrap()).unwrap();
    let bin_dir = executable.parent().unwrap();
    let expected = bin_dir.join("exiftool");
    assert_eq!(
        command
            .get_envs()
            .find(|(name, _)| *name == EXIFTOOL_DIR_ENV)
            .and_then(|(_, value)| value),
        Some(expected.as_os_str())
    );

    set_sidecar_resources(&mut command, "media.image_convert");
    assert_eq!(
        command
            .get_envs()
            .find(|(name, _)| *name == EXIFTOOL_DIR_ENV)
            .map(|(_, value)| value),
        Some(None)
    );
}

#[cfg(target_os = "macos")]
#[test]
fn exiftool_resources_for_macos_app_use_the_resources_directory() {
    assert_eq!(
        exiftool_dir_for_host(Path::new("/Applications/UPeg.app/Contents/MacOS/upeg")),
        Some(PathBuf::from(
            "/Applications/UPeg.app/Contents/Resources/exiftool"
        ))
    );
}
use flate2::{Compression, GzBuilder};
use std::net::TcpListener;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, Barrier};

fn serve_once(body: Vec<u8>) -> (String, std::thread::JoinHandle<()>) {
    let listener = TcpListener::bind("127.0.0.1:0").expect("bind loopback");
    let address = listener.local_addr().expect("listener address");
    let thread = std::thread::spawn(move || {
        let (mut stream, _) = listener.accept().expect("accept request");
        let mut request = [0_u8; 4096];
        let _ = stream.read(&mut request).expect("read request");
        write!(
            stream,
            "HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
            body.len()
        )
        .expect("write headers");
        stream.write_all(&body).expect("write body");
    });
    (format!("http://{address}/pack.gz"), thread)
}

fn artifact(url: String, expanded: &[u8]) -> (NativeArtifact, Vec<u8>) {
    let mut encoder = GzBuilder::new()
        .mtime(0)
        .write(Vec::new(), Compression::best());
    encoder.write_all(expanded).expect("compress fixture");
    let compressed = encoder.finish().expect("finish gzip");
    (
        NativeArtifact {
            url,
            sha256: sha256_hex(&compressed),
            size: compressed.len() as u64,
            encoding: "gzip".into(),
            expanded_sha256: sha256_hex(expanded),
            expanded_size: expanded.len() as u64,
        },
        compressed,
    )
}

/// Held by every test that writes a script and then executes it.
///
/// A child spawned on another test thread starts with a copy of every open
/// descriptor and keeps it until its own exec. When that copy is a script
/// another test still has open for writing, executing the script fails with
/// ETXTBSY ("Text file busy") instead of running it, so these tests must not
/// write and spawn at the same time.
#[cfg(unix)]
fn exec_fixture_guard() -> std::sync::MutexGuard<'static, ()> {
    static GUARD: Mutex<()> = Mutex::new(());
    GUARD
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
}

fn write_valid_local_catalog(source: &Path) -> (String, Vec<u8>) {
    use upeg_toolkit_catalog::{MetadataSnapshot, SCHEMA_VERSION, ToolkitPackage};

    let snapshot: MetadataSnapshot =
        serde_json::from_str(upeg_toolkit_catalog::EMBEDDED_METADATA).expect("snapshot");
    let abi = abi_digest(&snapshot).expect("digest");
    let mut catalog = Catalog {
        schema_version: SCHEMA_VERSION,
        app_version: snapshot.app_version.clone(),
        abi_digest: abi.clone(),
        catalog_digest: String::new(),
        toolkits: snapshot
            .toolkits
            .into_iter()
            .map(|metadata| ToolkitPackage {
                metadata,
                version: env!("CARGO_PKG_VERSION").to_owned(),
                web: None,
                native: std::collections::BTreeMap::new(),
                requires_host: false,
            })
            .collect(),
    };
    catalog.catalog_digest = catalog.digest_without_self().expect("catalog digest");
    let bytes = serde_json::to_vec(&catalog).expect("catalog JSON");
    fs::write(source.join("catalog.json"), &bytes).expect("stage catalog");
    (abi, bytes)
}

#[cfg(unix)]
#[test]
fn downloads_executes_and_uses_verified_offline_cache() {
    let _exec = exec_fixture_guard();
    let root = tempfile::tempdir().expect("temp cache");
    let result = upeg_core::ToolResult::Success(
        upeg_core::ToolSuccess::new(
            Some("result".into()),
            vec![upeg_core::OutputEntry {
                id: "result".into(),
                label: None,
                kind: upeg_core::OutputKind::String,
                value: upeg_core::OutputValue::String("works".into()),
            }],
        )
        .expect("result envelope"),
    );
    let json = serde_json::to_string(&result).expect("result JSON");
    let script = format!("#!/bin/sh\nIFS= read -r request\nprintf '%s\\n' '{json}'\n");
    let (_, bytes) = artifact(String::new(), script.as_bytes());
    let (url, server) = serve_once(bytes);
    let (expected, _) = artifact(url, script.as_bytes());

    let path = install_from_source(root.path(), "compatible-abi", "num", &expected, None)
        .expect("verified download");
    server.join().expect("server finishes");
    assert_eq!(
        execute(
            &path,
            "compatible-abi",
            "num.hex_to_decimal",
            &serde_json::json!({})
        )
        .expect("sidecar executes"),
        result
    );
    assert_eq!(
        last_compatible_from_source(root.path(), "compatible-abi", "num", None),
        Some(path.clone())
    );
    assert_eq!(
        last_compatible_from_source(root.path(), "different-abi", "num", None),
        None
    );

    fs::write(&path, b"corrupted").expect("corrupt cached executable");
    assert_eq!(
        last_compatible_from_source(root.path(), "compatible-abi", "num", None),
        None
    );
    let (url, retry_server) = serve_once(artifact(String::new(), script.as_bytes()).1);
    let (retry_artifact, _) = artifact(url, script.as_bytes());
    let repaired = install_from_source(root.path(), "compatible-abi", "num", &retry_artifact, None)
        .expect("redownload after corruption");
    retry_server.join().expect("retry server finishes");
    assert!(verified_file(&repaired, &retry_artifact));
}

#[test]
fn rejects_compressed_and_expanded_hash_mismatches() {
    let root = tempfile::tempdir().expect("temp cache");
    let (url, server) = serve_once(b"not a gzip file".to_vec());
    let (expected, _) = artifact(url, b"#!/bin/sh\nexit 0\n");
    assert!(matches!(
        install_from_source(root.path(), "abi", "num", &expected, None),
        Err(NativeError::Integrity)
    ));
    server.join().expect("server finishes");

    let bytes = artifact(String::new(), b"real executable").1;
    let (url, server) = serve_once(bytes);
    let (mut expected, _) = artifact(url, b"real executable");
    expected.expanded_sha256 = sha256_hex(b"different executable");
    assert!(matches!(
        install_from_source(root.path(), "abi", "num", &expected, None),
        Err(NativeError::Integrity)
    ));
    server.join().expect("server finishes");
}

#[test]
fn simultaneous_first_local_catalog_loads_preserve_the_verified_cache() {
    let cache = tempfile::tempdir().expect("cache");
    let source = tempfile::tempdir().expect("local release");
    let (abi, bytes) = write_valid_local_catalog(source.path());
    let cache_path = catalog_cache_path(cache.path(), &source_identity_for(Some(source.path())));
    assert!(!cache_path.exists(), "cache must be cold before the race");

    let workers = 9;
    let start = Arc::new(Barrier::new(workers));
    let handles: Vec<_> = (0..workers)
        .map(|_| {
            let root = cache.path().to_path_buf();
            let source = source.path().to_path_buf();
            let abi = abi.clone();
            let start = Arc::clone(&start);
            std::thread::spawn(move || {
                start.wait();
                load_catalog_from_local(&root, &abi, &source)
                    .map(|catalog| catalog.catalog_digest.clone())
            })
        })
        .collect();

    let expected = parse_catalog(&bytes, &abi)
        .expect("fixture catalog")
        .catalog_digest;
    for handle in handles {
        let actual = handle.join().expect("loader thread").expect("catalog load");
        assert_eq!(
            actual, expected,
            "every simultaneous first load must validate"
        );
    }
    assert_eq!(fs::read(cache_path).expect("cached catalog"), bytes);
}

#[test]
fn local_release_source_installs_and_bad_update_preserves_cached_catalog() {
    use upeg_toolkit_catalog::{MetadataSnapshot, SCHEMA_VERSION, ToolkitPackage};
    let cache = tempfile::tempdir().expect("cache");
    let source = tempfile::tempdir().expect("local release");
    let snapshot: MetadataSnapshot =
        serde_json::from_str(upeg_toolkit_catalog::EMBEDDED_METADATA).expect("snapshot");
    let abi = abi_digest(&snapshot).expect("digest");
    let expanded = b"#!/bin/sh\nexit 0\n";
    let (artifact, compressed) = artifact(
        "https://example.invalid/upeg-toolkit-num.gz".into(),
        expanded,
    );
    fs::write(source.path().join("upeg-toolkit-num.gz"), compressed).expect("stage pack");
    let mut catalog = Catalog {
        schema_version: SCHEMA_VERSION,
        app_version: snapshot.app_version.clone(),
        abi_digest: abi.clone(),
        catalog_digest: String::new(),
        toolkits: snapshot
            .toolkits
            .into_iter()
            .map(|metadata| {
                let mut native = std::collections::BTreeMap::new();
                if metadata.id == "num" {
                    native.insert(env!("UPEG_NATIVE_TARGET").to_owned(), artifact.clone());
                }
                ToolkitPackage {
                    metadata,
                    version: env!("CARGO_PKG_VERSION").to_owned(),
                    web: None,
                    native,
                    requires_host: false,
                }
            })
            .collect(),
    };
    catalog.catalog_digest = catalog.digest_without_self().expect("catalog digest");
    let catalog_bytes = serde_json::to_vec(&catalog).expect("catalog JSON");
    fs::write(source.path().join("catalog.json"), &catalog_bytes).expect("stage catalog");

    let loaded = load_catalog_from_local(cache.path(), &abi, source.path()).expect("local catalog");
    let staged_artifact = loaded
        .toolkits
        .iter()
        .find(|entry| entry.metadata.id == "num")
        .and_then(|entry| entry.native.get(env!("UPEG_NATIVE_TARGET")))
        .expect("num pack");
    let path = install_from_source(
        cache.path(),
        &abi,
        "num",
        staged_artifact,
        Some(source.path()),
    )
    .expect("install local pack with same verifier");
    let windows_runner_path = artifact_dir(
        Path::new(r"C:\Users\RUNNER~1\AppData\Local\Temp\tmp.gR8mDgVlg1"),
        &abi,
        &source_identity_for(Some(source.path())),
        "num",
        staged_artifact,
    )
    .join("upeg-toolkit-num.exe");
    assert!(
        windows_runner_path.to_string_lossy().len() < 260,
        "cached Windows executable must fit the process launch path limit"
    );
    assert_eq!(fs::read(&path).expect("cached executable"), expanded);
    let staged_catalog = source.path().join("catalog.json");
    fs::rename(&staged_catalog, source.path().join("catalog.held"))
        .expect("temporarily remove local source catalog");
    let started = Instant::now();
    let warm = load_catalog_from_local(cache.path(), &abi, source.path())
        .expect("verified local disk catalog without network");
    assert_eq!(warm.catalog_digest, loaded.catalog_digest);
    assert!(started.elapsed() < Duration::from_secs(1));
    fs::rename(source.path().join("catalog.held"), &staged_catalog).expect("restore local catalog");
    assert_ne!(
        catalog_cache_path(cache.path(), "https://release-A/catalog.json"),
        catalog_cache_path(cache.path(), "https://release-B/catalog.json")
    );
    assert_eq!(
        last_compatible_from_source(cache.path(), &abi, "num", None),
        None
    );

    let receipt_path = artifact_dir(
        cache.path(),
        &abi,
        &source_identity_for(Some(source.path())),
        "num",
        staged_artifact,
    )
    .join("receipt.json");
    fs::remove_file(&receipt_path).expect("simulate interrupted receipt write");
    assert!(last_compatible_from_source(cache.path(), &abi, "num", Some(source.path())).is_none());
    install_from_source(
        cache.path(),
        &abi,
        "num",
        staged_artifact,
        Some(source.path()),
    )
    .expect("verified executable repairs missing receipt");
    assert!(receipt_path.exists());

    catalog.toolkits[0].version.push_str("-bad-update");
    fs::write(
        source.path().join("catalog.json"),
        serde_json::to_vec(&catalog).expect("tampered JSON"),
    )
    .expect("stage bad catalog");
    assert!(load_catalog_from_local(cache.path(), &abi, source.path()).is_err());
    assert_eq!(
        fs::read(catalog_cache_path(
            cache.path(),
            &source_identity_for(Some(source.path()))
        ))
        .expect("last good catalog"),
        catalog_bytes
    );
    assert_eq!(
        last_compatible_from_source(cache.path(), &abi, "num", Some(source.path())),
        Some(path)
    );
}

#[cfg(unix)]
#[test]
fn hanging_sidecar_is_killed_at_timeout() {
    use std::os::unix::fs::PermissionsExt;
    let _exec = exec_fixture_guard();
    let root = tempfile::tempdir().expect("temp script");
    let path = root.path().join("hang.sh");
    fs::write(&path, b"#!/bin/sh\nsleep 5\n").expect("write script");
    fs::set_permissions(&path, fs::Permissions::from_mode(0o700)).expect("chmod script");
    let before = Instant::now();
    let result = execute_with_timeout(
        &path,
        "abi",
        "num.test",
        &serde_json::json!({}),
        Duration::from_millis(50),
    );
    assert!(matches!(result, Err(NativeError::Process(message)) if message.contains("timed out")));
    assert!(before.elapsed() < Duration::from_secs(2));
}

#[cfg(unix)]
#[test]
fn descendant_holding_stdout_cannot_outlive_deadline() {
    use std::os::unix::fs::PermissionsExt;
    let _exec = exec_fixture_guard();
    let root = tempfile::tempdir().expect("temp script");
    let path = root.path().join("orphan-pipe.sh");
    fs::write(
        &path,
        b"#!/bin/sh\nsleep 5 &\nIFS= read -r request\nexit 0\n",
    )
    .expect("write script");
    fs::set_permissions(&path, fs::Permissions::from_mode(0o700)).expect("chmod script");
    let before = Instant::now();
    let result = execute_with_timeout(
        &path,
        "abi",
        "num.test",
        &serde_json::json!({}),
        Duration::from_millis(100),
    );
    assert!(
        matches!(result, Err(NativeError::Process(message)) if message.contains("output timed out"))
    );
    assert!(before.elapsed() < Duration::from_secs(2));
}

fn recorded_failure(identity: &str, at: Instant) -> CatalogFailure {
    CatalogFailure {
        identity: identity.to_owned(),
        at,
        message: "http status: 404".to_owned(),
    }
}

#[test]
fn backoff_message_replays_the_failure_inside_the_window() {
    let at = Instant::now();
    let failure = recorded_failure("remote:a", at);
    let just_inside = CATALOG_FAILURE_BACKOFF
        .checked_sub(Duration::from_millis(1))
        .expect("the window is longer than a millisecond");
    let inside = at + just_inside;
    assert_eq!(
        backoff_message(Some(&failure), "remote:a", inside).as_deref(),
        Some("http status: 404")
    );
    assert_eq!(
        backoff_message(None, "remote:a", inside),
        None,
        "nothing recorded, nothing to replay"
    );
}

#[test]
fn backoff_message_ignores_a_failure_of_another_source() {
    let at = Instant::now();
    let failure = recorded_failure("remote:a", at);
    assert_eq!(backoff_message(Some(&failure), "remote:b", at), None);
}

#[test]
fn backoff_message_expires_when_the_window_has_passed() {
    let at = Instant::now();
    let failure = recorded_failure("remote:a", at);
    assert_eq!(
        backoff_message(Some(&failure), "remote:a", at + CATALOG_FAILURE_BACKOFF),
        None
    );
}

/// Loopback server that answers every request with `500` and counts them.
struct FailingServer {
    url: String,
    requests: Arc<AtomicUsize>,
    stop: Arc<AtomicBool>,
    thread: Option<std::thread::JoinHandle<()>>,
}

impl FailingServer {
    fn start() -> Self {
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind loopback");
        listener
            .set_nonblocking(true)
            .expect("non-blocking listener");
        let url = format!(
            "http://{}/catalog.json",
            listener.local_addr().expect("listener address")
        );
        let requests = Arc::new(AtomicUsize::new(0));
        let stop = Arc::new(AtomicBool::new(false));
        let thread = {
            let requests = Arc::clone(&requests);
            let stop = Arc::clone(&stop);
            std::thread::spawn(move || {
                while !stop.load(Ordering::SeqCst) {
                    let Ok((mut stream, _)) = listener.accept() else {
                        std::thread::sleep(Duration::from_millis(5));
                        continue;
                    };
                    requests.fetch_add(1, Ordering::SeqCst);
                    // Some platforms hand the accepted stream the listener's
                    // non-blocking mode.
                    stream.set_nonblocking(false).expect("blocking stream");
                    let mut request = [0_u8; 4096];
                    let _ = stream.read(&mut request);
                    let _ = stream.write_all(
                        b"HTTP/1.1 500 Internal Server Error\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
                    );
                }
            })
        };
        Self {
            url,
            requests,
            stop,
            thread: Some(thread),
        }
    }
}

impl Drop for FailingServer {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::SeqCst);
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

#[test]
fn remote_catalog_backoff_skips_the_second_request() {
    let cache = tempfile::tempdir().expect("cache");
    let server = FailingServer::start();
    // The failure slot is process-wide. A source nobody else uses keeps this
    // the only test that touches it, and no environment variable changes.
    let identity = format!("remote:{}", server.url);

    let first = load_remote_catalog(cache.path(), "abi", &server.url, &identity)
        .expect_err("the server answers 500");
    assert!(matches!(first, NativeError::Download(_)), "{first}");
    assert_eq!(server.requests.load(Ordering::SeqCst), 1);

    let second = load_remote_catalog(cache.path(), "abi", &server.url, &identity)
        .expect_err("the recorded failure is replayed");
    assert_eq!(
        server.requests.load(Ordering::SeqCst),
        1,
        "no request inside the back-off window"
    );
    assert_eq!(second.to_string(), first.to_string());
}

#[test]
fn verifies_exact_compressed_and_expanded_lengths_before_install() {
    let cache = tempfile::tempdir().expect("cache");
    let source = tempfile::tempdir().expect("local release");
    let (expected, bytes) = artifact("https://example.invalid/pack.gz".into(), b"abc");
    fs::write(source.path().join("pack.gz"), &bytes).expect("write artifact");
    for wrong in [
        NativeArtifact {
            size: expected.size - 1,
            ..expected.clone()
        },
        NativeArtifact {
            size: expected.size + 1,
            ..expected.clone()
        },
        NativeArtifact {
            expanded_size: 2,
            ..expected.clone()
        },
        NativeArtifact {
            expanded_size: 4,
            ..expected
        },
    ] {
        assert!(matches!(
            install_from_source(cache.path(), "abi", "num", &wrong, Some(source.path())),
            Err(NativeError::Integrity)
        ));
        assert!(
            last_compatible_from_source(cache.path(), "abi", "num", Some(source.path())).is_none()
        );
    }
}

#[test]
fn rejects_download_with_valid_prefix_and_extra_bytes() {
    let root = tempfile::tempdir().expect("cache");
    let (mut expected, mut bytes) = artifact(String::new(), b"verified payload");
    bytes.push(b'x');
    let (url, server) = serve_once(bytes);
    expected.url = url;
    assert!(matches!(
        install_from_source(root.path(), "abi", "num", &expected, None),
        Err(NativeError::Integrity)
    ));
    server.join().expect("server finishes");
    assert!(last_compatible_from_source(root.path(), "abi", "num", None).is_none());
}

#[test]
fn concurrent_installs_of_one_artifact_share_the_download() {
    let root = tempfile::tempdir().expect("cache");
    let (mut expected, bytes) = artifact(String::new(), b"verified payload");
    let (url, server) = serve_once(bytes);
    expected.url = url;
    let start = Barrier::new(2);
    let install = || {
        start.wait();
        install_from_source(root.path(), "abi", "num", &expected, None)
            .expect("both installs reuse the same verified artifact")
    };
    std::thread::scope(|scope| {
        let first = scope.spawn(install);
        let second = install();
        assert_eq!(first.join().expect("install finishes"), second);
        assert!(verified_file(&second, &expected));
    });
    server.join().expect("server finishes");
}

#[test]
fn remote_catalog_hits_share_verified_snapshot() {
    let cache = tempfile::tempdir().expect("cache");
    let source = tempfile::tempdir().expect("catalog fixture");
    let (abi, bytes) = write_valid_local_catalog(source.path());
    let identity = format!("remote:test:{}", source.path().display());
    let cached = catalog_cache_path(cache.path(), &identity);
    atomic_write(&cached, &bytes).expect("stage verified disk cache");
    let first = load_remote_catalog(cache.path(), &abi, "", &identity).expect("disk catalog");
    fs::remove_file(cached).expect("remove disk catalog");
    let second = load_remote_catalog(cache.path(), &abi, "", &identity).expect("memory catalog");
    assert!(Arc::ptr_eq(&first, &second));
}

#[test]
fn unchanged_local_catalog_keeps_the_cached_file_and_repairs_missing_cache() {
    let cache = tempfile::tempdir().expect("cache");
    let source = tempfile::tempdir().expect("catalog fixture");
    let (abi, bytes) = write_valid_local_catalog(source.path());
    let cached = catalog_cache_path(cache.path(), &source_identity_for(Some(source.path())));
    load_catalog_from_local(cache.path(), &abi, source.path()).expect("load local catalog");
    let stamp = std::time::UNIX_EPOCH + Duration::from_secs(1_500_000_000);
    fs::File::open(&cached)
        .expect("open cached catalog")
        .set_modified(stamp)
        .expect("stamp cache");
    load_catalog_from_local(cache.path(), &abi, source.path()).expect("reuse local catalog");
    assert_eq!(fs::metadata(&cached).unwrap().modified().unwrap(), stamp);
    fs::remove_file(&cached).expect("remove disk catalog");
    load_catalog_from_local(cache.path(), &abi, source.path()).expect("refresh local disk catalog");
    assert_eq!(fs::read(cached).expect("cached bytes"), bytes);
}

#[cfg(unix)]
fn cancel_fixture(command: &str, args: serde_json::Value) -> upeg_core::ToolFailure {
    use std::os::unix::fs::PermissionsExt as _;
    use upeg_runtime::{CancellationToken, with_cancellation};

    let _exec = exec_fixture_guard();
    let root = tempfile::tempdir().expect("temp script");
    let path = root.path().join("cancel.sh");
    fs::write(
        &path,
        format!("#!/bin/sh\nprintf '%s' \"$$\" > \"$0.pid\"\n{command}\n"),
    )
    .expect("write script");
    fs::set_permissions(&path, fs::Permissions::from_mode(0o700)).expect("chmod script");
    let token = CancellationToken::new();
    let thread = {
        let token = token.clone();
        let path = path.clone();
        std::thread::spawn(move || {
            with_cancellation(token, || {
                execute_with_timeout(&path, "abi", "num.test", &args, Duration::from_secs(4))
            })
        })
    };
    let pid_path = path.with_extension("sh.pid");
    let descendant_path = path.with_extension("sh.descendant");
    let expected_ready = if command.contains(".descendant") {
        &descendant_path
    } else {
        &pid_path
    };
    let marker_deadline = Instant::now() + Duration::from_secs(2);
    while fs::metadata(expected_ready).map_or(true, |metadata| metadata.len() == 0)
        && Instant::now() < marker_deadline
    {
        std::thread::sleep(Duration::from_millis(2));
    }
    let before = Instant::now();
    token.cancel();
    let error = thread
        .join()
        .expect("dispatch thread")
        .expect_err("cancelled sidecar");
    assert!(
        before.elapsed() < Duration::from_secs(1),
        "cancel must interrupt pending pipe I/O"
    );
    assert!(
        expected_ready.exists(),
        "sidecar must have started before cancellation"
    );
    #[cfg(target_os = "linux")]
    {
        let pid = fs::read_to_string(pid_path).expect("leader pid");
        assert!(
            !Path::new("/proc").join(pid).exists(),
            "sidecar must be reaped"
        );
        if let Ok(pid) = fs::read_to_string(descendant_path) {
            let status = Path::new("/proc").join(pid).join("stat");
            let deadline = Instant::now() + Duration::from_secs(1);
            while let Ok(contents) = fs::read_to_string(&status) {
                if contents
                    .rsplit_once(") ")
                    .is_some_and(|(_, state)| state.starts_with('Z'))
                {
                    break;
                }
                assert!(Instant::now() < deadline, "descendant is still running");
                std::thread::sleep(Duration::from_millis(2));
            }
        }
    }
    let ToolResult::Failure(result) = failure(error) else {
        panic!("expected a failure envelope");
    };
    result
}

#[cfg(unix)]
#[test]
fn cancellation_interrupts_write_to_a_sidecar_that_does_not_read() {
    let args = serde_json::json!({"input": "x".repeat(2 * 1024 * 1024)});
    let result = cancel_fixture("sleep 10", args);
    assert_eq!(result.error.code, "cancelled");
    assert_eq!(result.error.details.unwrap()["cancelled"], true);
}

#[cfg(unix)]
#[test]
fn cancellation_kills_descendant_holding_stdout_after_leader_exits() {
    let result = cancel_fixture(
        "IFS= read -r request\nsleep 10 &\nprintf '%s' \"$!\" > \"$0.descendant\"\nexit 0",
        serde_json::json!({}),
    );
    assert_eq!(result.error.code, "cancelled");
}

#[test]
fn pre_cancelled_dispatch_requires_no_storage_or_sidecar() {
    let token = upeg_runtime::CancellationToken::new();
    token.cancel();
    let result = upeg_runtime::with_cancellation(token, || {
        dispatch_native("nonexistent", "nonexistent.test", &serde_json::json!({}))
    });
    assert!(matches!(result, Err(NativeError::Cancelled)));
}

#[cfg(unix)]
#[tokio::test]
async fn synchronous_execution_on_a_current_thread_runtime() {
    let result = execute_with_timeout(
        Path::new("/bin/true"),
        "abi",
        "num.test",
        &serde_json::json!({}),
        Duration::from_secs(1),
    );
    assert!(matches!(
        result,
        Err(NativeError::Process(_) | NativeError::Result(_))
    ));
}

#[cfg(unix)]
#[tokio::test(flavor = "multi_thread", worker_threads = 1)]
async fn synchronous_execution_on_a_multi_thread_runtime_and_blocking_pool() {
    let run = || {
        execute_with_timeout(
            Path::new("/bin/true"),
            "abi",
            "num.test",
            &serde_json::json!({}),
            Duration::from_secs(1),
        )
    };
    assert!(matches!(
        run(),
        Err(NativeError::Process(_) | NativeError::Result(_))
    ));
    let result = tokio::task::spawn_blocking(run)
        .await
        .expect("blocking worker");
    assert!(matches!(
        result,
        Err(NativeError::Process(_) | NativeError::Result(_))
    ));
}
