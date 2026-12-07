//! The WebAssembly module: the read-only half of `pqt`, for a browser.
//!
//! The commands are in the tool itself (`parquet_cli::wasm`); this crate is
//! only here so that the build produces a `.wasm` file rather than a `.rlib`.

pub use parquet_cli::wasm::*;
