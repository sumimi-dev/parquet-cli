//! parquet-cli — a Parquet CLI for AI agents.
//!
//! The tool answers three questions about a Parquet file: what is in it
//! (schema), how big is it (info), and what does the data look like (stats,
//! head). Everything is non-interactive and every command has a JSON form,
//! because the caller is usually a program, not a person.

pub mod advise;
pub mod bench;
pub mod compare;
pub mod fsst;
pub mod lookup;
#[cfg(feature = "lua")]
pub mod lua;
pub mod meta;
pub mod output;
pub mod pages;
pub mod plan;
pub mod prune;
pub mod rows;
pub mod sort;
#[cfg(feature = "lua")]
pub mod stdlib;
pub mod validate;
pub mod value;
pub mod wasm;
