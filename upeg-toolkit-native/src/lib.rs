//! Native toolkit sidecars: verified install, compatible offline fallback,
//! and dispatch through the existing runtime toolbox.
#![cfg_attr(
    test,
    allow(
        clippy::unwrap_used,
        clippy::expect_used,
        clippy::panic,
        clippy::get_unwrap,
        reason = "tests use fixture assertions"
    )
)]

use std::fs;
use std::io::{self, Read};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

use upeg_core::{Invoker, Surface, ToolResult};
use upeg_runtime::RegistryDispatch;
use upeg_toolkit_catalog::{
    Catalog, MetadataSnapshot, NATIVE_PACK_TOOLKITS, abi_digest, sha256_hex,
};

use artifact::{atomic_write, install_from_source, last_compatible_from_source, path_lock};

mod artifact;
mod process;

const MAX_CATALOG_BYTES: usize = 2 * 1024 * 1024;

#[derive(Debug, thiserror::Error)]
pub enum NativeError {
    #[error(transparent)]
    Storage(#[from] upeg_core::paths::StoragePathError),
    #[error("toolkit cache root is unavailable")]
    CacheRoot,
    #[error("native toolkit catalog: {0}")]
    Catalog(String),
    #[error("toolkit {0} has no artifact for {1}")]
    Unsupported(String, String),
    #[error("toolkit download: {0}")]
    Download(String),
    #[error("toolkit checksum or size mismatch")]
    Integrity,
    #[error("toolkit process: {0}")]
    Process(String),
    #[error("sidecar run was cancelled")]
    Cancelled,
    #[error("toolkit result: {0}")]
    Result(String),
}

static REGISTERED: OnceLock<Result<(), String>> = OnceLock::new();
static EXPECTED_ABI: OnceLock<Result<String, String>> = OnceLock::new();

struct CachedCatalog {
    path: PathBuf,
    catalog: Arc<Catalog>,
}

struct CachedLocalCatalog {
    cached: CachedCatalog,
    bytes: Vec<u8>,
}

static CATALOG_CACHE: Mutex<Option<CachedCatalog>> = Mutex::new(None);
static LOCAL_CATALOG_CACHE: Mutex<Option<CachedLocalCatalog>> = Mutex::new(None);

/// How long a failed remote catalog fetch suppresses further fetches of the
/// same source. A Live Pin resolves its Toolkit on every tick, so without this
/// an offline machine (or a build whose default catalog URL 404s) would
/// download again on each tick.
const CATALOG_FAILURE_BACKOFF: Duration = Duration::from_secs(30);

/// The most recent failed remote catalog fetch.
struct CatalogFailure {
    identity: String,
    at: Instant,
    message: String,
}

impl CatalogFailure {
    fn new(identity: &str, error: &NativeError) -> Self {
        // A replay is reported as a download error, so keep a download
        // error's own text bare instead of repeating its "toolkit download:"
        // prefix.
        let message = match error {
            NativeError::Download(message) => message.clone(),
            other => other.to_string(),
        };
        Self {
            identity: identity.to_owned(),
            at: Instant::now(),
            message,
        }
    }
}

// Only the last failure is kept: a process reads one catalog source. It lives
// in memory only, so a restart retries immediately.
static CATALOG_FAILURE: Mutex<Option<CatalogFailure>> = Mutex::new(None);

#[derive(Debug)]
pub enum RegisteredDispatch {
    NotFound,
    Unimplemented,
    Ran(ToolResult),
}

pub fn dispatch_registered(tool_id: &str, args: &serde_json::Value) -> RegisteredDispatch {
    dispatch_registered_with_visibility(tool_id, args, None).unwrap_or(RegisteredDispatch::NotFound)
}

/// Return no outcome when the tool is hidden from this surface.
pub fn dispatch_registered_on_surface(
    tool_id: &str,
    args: &serde_json::Value,
    surface: Surface,
) -> Option<RegisteredDispatch> {
    dispatch_registered_with_visibility(tool_id, args, Some(surface))
}

fn dispatch_registered_with_visibility(
    tool_id: &str,
    args: &serde_json::Value,
    surface: Option<Surface>,
) -> Option<RegisteredDispatch> {
    if let Err(message) = register_native_toolkits() {
        return Some(RegisteredDispatch::Ran(upeg_runtime::tool_failure(
            "toolkit_catalog",
            message,
        )));
    }
    Some(
        match upeg_runtime::dispatch_registered_tool(tool_id, args, surface) {
            RegistryDispatch::NotFound => RegisteredDispatch::NotFound,
            RegistryDispatch::Hidden => return None,
            RegistryDispatch::Unimplemented => RegisteredDispatch::Unimplemented,
            RegistryDispatch::Ran(result) => RegisteredDispatch::Ran(result),
        },
    )
}

fn failure(error: NativeError) -> ToolResult {
    if matches!(error, NativeError::Cancelled) {
        return upeg_runtime::tool_failure_with_details(
            "cancelled",
            error.to_string(),
            serde_json::json!({"cancelled": true}),
        );
    }
    upeg_runtime::tool_failure("toolkit_unavailable", error.to_string())
}

/// Install one dispatcher per generated built-in Function tool. No network or
/// executable is touched until the first invocation of that tool.
pub fn register_native_toolkits() -> Result<(), String> {
    upeg_toolkit_catalog::register_embedded_metadata()?;
    REGISTERED
        .get_or_init(|| {
            let snapshot: MetadataSnapshot =
                serde_json::from_str(upeg_toolkit_catalog::EMBEDDED_METADATA)
                    .map_err(|error| error.to_string())?;
            for toolkit in snapshot.toolkits {
                for tool in toolkit.tools {
                    if tool.invoker != Invoker::Function
                        || !NATIVE_PACK_TOOLKITS.contains(&toolkit.id.as_str())
                    {
                        continue;
                    }
                    let meta = upeg_runtime::toolbox_tool(&tool.id).ok_or_else(|| {
                        format!("generated builtin {} is not registered", tool.id)
                    })?;
                    let id = meta.id.clone();
                    let toolkit_id = meta.toolkit.clone();
                    upeg_runtime::register_runtime_dispatcher(&meta.id, move |args| {
                        dispatch_native(&toolkit_id, &id, args.as_value()).unwrap_or_else(failure)
                    });
                }
            }
            Ok(())
        })
        .clone()
}

fn cache_root() -> Result<PathBuf, NativeError> {
    upeg_core::paths::toolkit_packs_dir().ok_or(NativeError::CacheRoot)
}

fn catalog_url() -> String {
    std::env::var("UPEG_TOOLKIT_CATALOG_URL")
        .ok()
        .or_else(|| option_env!("UPEG_TOOLKIT_CATALOG_URL").map(str::to_owned))
        .unwrap_or_else(|| {
            format!(
                "https://github.com/5pecia1/UPeg/releases/download/v{}/toolkits-{}-catalog.json",
                env!("CARGO_PKG_VERSION"),
                env!("UPEG_NATIVE_TARGET")
            )
        })
}

fn local_source_dir() -> Option<PathBuf> {
    std::env::var_os("UPEG_TOOLKIT_LOCAL_DIR").map(PathBuf::from)
}

fn source_identity_for(source: Option<&Path>) -> String {
    match source {
        Some(path) => {
            let absolute = if path.is_absolute() {
                path.to_path_buf()
            } else {
                std::env::current_dir().map_or_else(|_| path.to_path_buf(), |cwd| cwd.join(path))
            };
            format!("local:{}", absolute.display())
        }
        None => format!("remote:{}", catalog_url()),
    }
}

fn local_catalog_path(source: &Path) -> PathBuf {
    let nested = source.join("catalog.json");
    if nested.exists() {
        nested
    } else {
        source.join(format!(
            "toolkits-{}-catalog.json",
            env!("UPEG_NATIVE_TARGET")
        ))
    }
}

fn catalog_cache_path(root: &Path, source_identity: &str) -> PathBuf {
    root.join("catalogs")
        .join(format!("{}.json", sha256_hex(source_identity.as_bytes())))
}

fn expected_abi() -> Result<&'static str, NativeError> {
    EXPECTED_ABI
        .get_or_init(|| {
            serde_json::from_str(upeg_toolkit_catalog::EMBEDDED_METADATA)
                .and_then(|snapshot| abi_digest(&snapshot))
                .map_err(|error| error.to_string())
        })
        .as_deref()
        .map_err(|message| NativeError::Catalog(message.clone()))
}

fn open_url(url: &str) -> Result<ureq::http::Response<ureq::Body>, NativeError> {
    #[cfg(test)]
    let test_loopback = url.starts_with("http://127.0.0.1:");
    #[cfg(not(test))]
    let test_loopback = false;
    if !url.starts_with("https://") && !test_loopback {
        return Err(NativeError::Download("artifact URL must use https".into()));
    }
    let agent = ureq::Agent::new_with_config(
        ureq::Agent::config_builder()
            .timeout_global(Some(Duration::from_secs(30)))
            .build(),
    );
    agent
        .get(url)
        .call()
        .map_err(|error| NativeError::Download(error.to_string()))
}

fn read_catalog(reader: impl Read) -> io::Result<Vec<u8>> {
    let mut bytes = Vec::new();
    reader
        .take(MAX_CATALOG_BYTES as u64 + 1)
        .read_to_end(&mut bytes)?;
    if bytes.len() > MAX_CATALOG_BYTES {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "catalog exceeds size limit",
        ));
    }
    Ok(bytes)
}

fn parse_catalog(bytes: &[u8], expected_abi: &str) -> Result<Catalog, NativeError> {
    let catalog: Catalog =
        serde_json::from_slice(bytes).map_err(|error| NativeError::Catalog(error.to_string()))?;
    catalog
        .validate(expected_abi)
        .map_err(|error| NativeError::Catalog(error.to_string()))?;
    Ok(catalog)
}

fn load_catalog(
    root: &Path,
    expected_abi: &str,
    source: Option<&Path>,
) -> Result<Arc<Catalog>, NativeError> {
    if let Some(source) = source {
        return load_catalog_from_local(root, expected_abi, source);
    }
    load_remote_catalog(
        root,
        expected_abi,
        &catalog_url(),
        &source_identity_for(None),
    )
}

/// The recorded failure's message while its back-off window is still open for
/// `identity`; `None` for another source or once the window has passed.
fn backoff_message(
    failure: Option<&CatalogFailure>,
    identity: &str,
    now: Instant,
) -> Option<String> {
    failure
        .filter(|failure| {
            failure.identity == identity
                && now.saturating_duration_since(failure.at) < CATALOG_FAILURE_BACKOFF
        })
        .map(|failure| failure.message.clone())
}

fn set_catalog_failure(failure: Option<CatalogFailure>) {
    if let Ok(mut slot) = CATALOG_FAILURE.lock() {
        *slot = failure;
    }
}

fn cached_remote_catalog(path: &Path, expected_abi: &str) -> Option<Arc<Catalog>> {
    let cache = CATALOG_CACHE.lock().ok()?;
    let cached = cache.as_ref()?;
    (cached.path == path && cached.catalog.abi_digest == expected_abi)
        .then(|| Arc::clone(&cached.catalog))
}

fn cache_remote_catalog(path: PathBuf, catalog: Catalog) -> Arc<Catalog> {
    let catalog = Arc::new(catalog);
    if let Ok(mut cache) = CATALOG_CACHE.lock() {
        *cache = Some(CachedCatalog {
            path,
            catalog: Arc::clone(&catalog),
        });
    }
    catalog
}

/// Resolve the catalog of the remote source `url` (named `identity`): memory
/// cache, then the verified disk cache, then one download. A failed download
/// is remembered and, until [`CATALOG_FAILURE_BACKOFF`] has passed, returned
/// again without touching the network. Cache hits never consult the failure.
fn load_remote_catalog(
    root: &Path,
    expected_abi: &str,
    url: &str,
    identity: &str,
) -> Result<Arc<Catalog>, NativeError> {
    let cached = catalog_cache_path(root, identity);
    if let Some(catalog) = cached_remote_catalog(&cached, expected_abi) {
        return Ok(catalog);
    }
    let lock = path_lock(&cached)?;
    let _guard = lock
        .lock()
        .map_err(|_| NativeError::Catalog("catalog load lock poisoned".into()))?;
    if let Some(catalog) = cached_remote_catalog(&cached, expected_abi) {
        return Ok(catalog);
    }
    if let Ok(bytes) = fs::File::open(&cached).and_then(read_catalog)
        && let Ok(catalog) = parse_catalog(&bytes, expected_abi)
    {
        return Ok(cache_remote_catalog(cached, catalog));
    }
    if let Ok(failure) = CATALOG_FAILURE.lock()
        && let Some(message) = backoff_message(failure.as_ref(), identity, Instant::now())
    {
        return Err(NativeError::Download(message));
    }
    let catalog = open_url(url)
        .and_then(|response| {
            read_catalog(response.into_body().into_reader())
                .map_err(|error| NativeError::Download(error.to_string()))
        })
        .and_then(|bytes| parse_catalog(&bytes, expected_abi).map(|catalog| (catalog, bytes)))
        .and_then(|(catalog, bytes)| {
            atomic_write(&cached, &bytes)
                .map_err(|error| NativeError::Catalog(error.to_string()))?;
            Ok(catalog)
        })
        .inspect_err(|error| set_catalog_failure(Some(CatalogFailure::new(identity, error))))?;
    set_catalog_failure(None);
    Ok(cache_remote_catalog(cached, catalog))
}

fn load_catalog_from_local(
    root: &Path,
    expected_abi: &str,
    source: &Path,
) -> Result<Arc<Catalog>, NativeError> {
    let cached = catalog_cache_path(root, &source_identity_for(Some(source)));
    // Serialize source reads and disk publication for this catalog path only.
    let lock = path_lock(&cached)?;
    let _guard = lock
        .lock()
        .map_err(|_| NativeError::Catalog("catalog load lock poisoned".into()))?;
    let (bytes, source_available) = match fs::read(local_catalog_path(source)) {
        Ok(bytes) => (bytes, true),
        Err(error) if error.kind() == io::ErrorKind::NotFound => (
            fs::read(&cached).map_err(|_| NativeError::Catalog(error.to_string()))?,
            false,
        ),
        Err(error) => return Err(NativeError::Catalog(error.to_string())),
    };
    let known = LOCAL_CATALOG_CACHE.lock().ok().and_then(|slot| {
        let local = slot.as_ref()?;
        (local.cached.path == cached
            && local.cached.catalog.abi_digest == expected_abi
            && local.bytes == bytes)
            .then(|| Arc::clone(&local.cached.catalog))
    });
    let catalog = match known {
        Some(catalog) => catalog,
        None => Arc::new(parse_catalog(&bytes, expected_abi)?),
    };
    if source_available && fs::read(&cached).as_deref().ok() != Some(&bytes) {
        atomic_write(&cached, &bytes).map_err(|error| NativeError::Catalog(error.to_string()))?;
    }
    if let Ok(mut slot) = LOCAL_CATALOG_CACHE.lock() {
        *slot = Some(CachedLocalCatalog {
            cached: CachedCatalog {
                path: cached,
                catalog: Arc::clone(&catalog),
            },
            bytes,
        });
    }
    Ok(catalog)
}

fn select_artifact(root: &Path, abi: &str, id: &str) -> Result<PathBuf, NativeError> {
    let source = local_source_dir();
    let source = source.as_deref();
    let desired = load_catalog(root, abi, source).and_then(|catalog| {
        let toolkit = catalog
            .toolkits
            .iter()
            .find(|toolkit| toolkit.metadata.id == id)
            .ok_or_else(|| NativeError::Catalog(format!("toolkit {id} absent")))?;
        let artifact = toolkit
            .native
            .get(env!("UPEG_NATIVE_TARGET"))
            .ok_or_else(|| {
                NativeError::Unsupported(id.to_owned(), env!("UPEG_NATIVE_TARGET").to_owned())
            })?;
        install_from_source(root, abi, id, artifact, source)
    });
    desired.or_else(|error| last_compatible_from_source(root, abi, id, source).ok_or(error))
}

pub fn dispatch_native(
    toolkit_id: &str,
    tool_id: &str,
    args: &serde_json::Value,
) -> Result<ToolResult, NativeError> {
    let cancellation = upeg_runtime::active_cancellation();
    process::check_cancelled(cancellation.as_ref())?;
    let _storage = if std::env::var_os(upeg_core::paths::env::TOOLKIT_CACHE_DIR).is_none() {
        Some(upeg_core::paths::StorageLease::acquire()?)
    } else {
        None
    };
    let abi = expected_abi()?;
    let root = cache_root()?;
    let path = select_artifact(&root, abi, toolkit_id);
    process::check_cancelled(cancellation.as_ref())?;
    process::execute(&path?, abi, tool_id, args)
}

#[cfg(test)]
mod tests;
