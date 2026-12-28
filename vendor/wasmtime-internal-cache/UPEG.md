# UPeg Wasmtime cache license provenance

Source: https://crates.io/crates/wasmtime-internal-cache/36.0.25
Archive SHA-256: `c0d3f33a9b116e8163736bccd8f62d8da5944d2633044d47deabaf05a1aad90d`.
License: Apache-2.0 WITH LLVM-exception; see `LICENSE`.

The crate is resolved from crates.io and pinned by the root `Cargo.lock`.
This directory retains only its unmodified license for release packaging.

The former 36.0.20 source override raised zstd to 0.14.3. It is retired:
the registry cache now resolves zstd 0.13.5 and zstd-safe 7.4.1, whose release
lines include the required RustSec fixes. No upstream source or manifest is
patched locally. The distributed license filename remains
`wasmtime-internal-cache-LICENSE`.
