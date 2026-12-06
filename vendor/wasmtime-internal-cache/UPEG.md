# UPeg Wasmtime cache license provenance

Source: https://crates.io/crates/wasmtime-internal-cache/36.0.24
Archive SHA-256: `42b07ff99a0f031b093f3c5932f23054d3b530d84afbcca8fa51d227a9035580`.
License: Apache-2.0 WITH LLVM-exception; see `LICENSE`.

The crate is resolved from crates.io and pinned by the root `Cargo.lock`.
This directory retains only its unmodified license for release packaging.

The former 36.0.20 source override raised zstd to 0.14.3. It is retired:
the registry cache now resolves zstd 0.13.5 and zstd-safe 7.4.1, whose release
lines include the required RustSec fixes. No upstream source or manifest is
patched locally. The distributed license filename remains
`wasmtime-internal-cache-LICENSE`.
