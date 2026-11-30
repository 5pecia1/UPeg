# Toolkit pack runtime

The shell embeds generated Tool and Toolkit metadata while executable built-in code ships in separate packs. `upeg-toolkit-pack prepare-web` collects `#[tool]` and `#[toolkit]` inventory entries, including the five hand-written GUI entries in `upeg-tools/src/gui_meta.rs`, and writes `upeg-toolkit-catalog/src/metadata.snapshot.json`. `verify-metadata` detects drift from those declarations. The snapshot has 18 Toolkit groups and 81 Tools. `memo` and `embed` provide GUI metadata only and have no executable pack.

Metadata preserves each Tool's declared surfaces. Discovery and forms are available before code downloads, and dispatch can reject Tools unsupported on the current surface. `upeg-tools` has no default toolkit feature. The pack builder enables one Toolkit feature per guest, keeping unrelated engines and optional dependencies out of that pack. Browser guests export wasm-bindgen `dispatch(tool_id, args_json) -> String` and `abi_digest() -> String`. Dispatch returns the existing `ToolResult::to_canonical_json()` wire. A dedicated Worker verifies the JavaScript glue and WASM bytes, instantiates the guest, and runs it. The `devcontainer`, `eth`, `net`, and `weather` Toolkits have no browser pack and run through the attached native host.

Native guests are separate executables. The shell registers generated built-ins with `upeg-runtime` and starts a sidecar only when a Tool is invoked. The sidecar reads JSON lines with `abi_digest`, `tool_id`, and `args`, then returns a serde `ToolResult` on one line. The shell bounds execution time and response size. The CLI and Desktop list `media.file_metadata` from the catalog. Pack verification covers the guest executable. At invocation, the guest requires ExifTool in the resource directory supplied by the host.

Native catalog entries describe gzip artifacts with compressed and expanded sizes and SHA-256 hashes. The installer verifies both forms, then atomically installs the executable under the shared UPeg config root. If catalog loading or installation fails, an offline executable is eligible only when its receipt matches the running app version, ABI digest, target, Toolkit ID, and source, and its expanded hash still matches.

`abi_digest` is SHA-256 of the RFC 8785 JCS bytes for `(guest ABI token, generated metadata snapshot)`. The token is in `upeg-toolkit-catalog/src/guest_abi.txt`. The resulting digest is compiled into every guest and the Flutter shell as `UPEG_TOOLKIT_ABI_DIGEST`. `catalog_digest` hashes the RFC 8785 JCS bytes of the catalog with its `catalog_digest` field removed. Each browser pack URL includes a bundle digest, the SHA-256 of ASCII `<js_sha256>:<wasm_sha256>`, so changed pack bytes get a different immutable URL within an app version. The Worker and native loader validate catalog compatibility before loading code.

Native catalog source comes from `UPEG_TOOLKIT_CATALOG_URL`, set at compile time or overridden at runtime for development. Without a value, OSS builds use the versioned GitHub Release catalog `toolkits-<target>-catalog.json`. Pages release builds inject their versioned native catalog URL. `UPEG_TOOLKIT_LOCAL_DIR` points to `build-native` output and replaces network reads with local catalog and pack files while applying the same integrity checks. `UPEG_TOOLKIT_CACHE_DIR` overrides the cache root for isolated runs. Verified catalogs are cached by the SHA-256 of their source URL and checked before network access on later runs. Different release URLs have separate catalog caches.

Build and verify browser packs in this order.

1. `cargo run -p upeg-toolkit-pack -- prepare-web --out target/toolkits/abi_digest.txt`
2. Build Flutter web with `--dart-define=UPEG_TOOLKIT_ABI_DIGEST=<file contents>`.
3. `cargo run -p upeg-toolkit-pack -- build-web --out flutter_app/build/web/toolkits`
4. `cargo run -p upeg-toolkit-pack -- verify-web --root flutter_app/build/web --app-version <version>`

For native releases, run `build-native --target <triple> --out <staging> --base-url <https-origin>`, then `verify-native --root <staging> --target <triple> --app-version <version>`. OSS release assets use `--flat-release-assets`. Pages staging uses the nested default layout. Every selected pack is required, and each uploaded gzip file must be no larger than 25 MiB.
