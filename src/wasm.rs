//! The wasm build: the read-only half of the tool, for a browser.
//!
//! **No wasm-bindgen** — the glue is a small C ABI and a little JavaScript, so
//! the tool needs no extra dependency and no extra tool to build.
//!
//! The request is JSON (`{"command": "info", ...}`) and the answer is JSON.
//! The file's bytes travel separately, so a browser can hand over a file it
//! just picked from disk without turning it into text first.

use std::cell::RefCell;

use serde_json::{json, Value};

use crate::meta::Source;
use crate::prune::Condition;

thread_local! {
    /// The length of the last answer, for the JavaScript side to read.
    static ANSWER_LENGTH: RefCell<usize> = const { RefCell::new(0) };
}

/// Run one command on the bytes of a Parquet file.
///
/// Returns a pointer to the answer (JSON, UTF-8); its length is in
/// `pqt_answer_length`.
///
/// # Safety
///
/// The two pointers must point at `request_len` and `data_len` readable bytes
/// (the JavaScript side allocates them with `pqt_alloc`).
#[no_mangle]
pub unsafe extern "C" fn pqt_run(
    request_ptr: *const u8,
    request_len: usize,
    data_ptr: *const u8,
    data_len: usize,
) -> *const u8 {
    let request = unsafe { std::slice::from_raw_parts(request_ptr, request_len) };
    let data = unsafe { std::slice::from_raw_parts(data_ptr, data_len) };

    let answer = match run(request, data) {
        Ok(value) => value.to_string(),
        Err(message) => json!({ "error": message }).to_string(),
    };
    let bytes = answer.into_bytes();
    ANSWER_LENGTH.with(|length| *length.borrow_mut() = bytes.len());
    let pointer = bytes.as_ptr();
    std::mem::forget(bytes);
    pointer
}

/// How many bytes the last answer takes.
#[no_mangle]
pub extern "C" fn pqt_answer_length() -> usize {
    ANSWER_LENGTH.with(|length| *length.borrow())
}

/// A place to put the file's bytes.
///
/// # Safety
///
/// The caller must write `length` bytes into the returned pointer before the
/// next call.
#[no_mangle]
pub extern "C" fn pqt_alloc(length: usize) -> *mut u8 {
    let mut buffer = Vec::<u8>::with_capacity(length);
    let pointer = buffer.as_mut_ptr();
    std::mem::forget(buffer);
    pointer
}

/// What the answer is for.
fn run(request: &[u8], data: &[u8]) -> Result<Value, String> {
    let request: Value = serde_json::from_slice(request).map_err(|error| error.to_string())?;
    let command = request
        .get("command")
        .and_then(Value::as_str)
        .ok_or("the request needs a command")?;
    let source = Source::Bytes(data);

    match command {
        "info" => Ok(crate::meta::facts_of(&source).map_err(|error| error.to_string())?),
        "schema" => Ok(crate::meta::schema_of(&source).map_err(|error| error.to_string())?),
        "columns" => {
            let scan = request
                .get("scan")
                .and_then(Value::as_bool)
                .unwrap_or(false);
            Ok(crate::meta::columns_of(&source, scan).map_err(|error| error.to_string())?)
        }
        "page" => {
            let column = request.get("column").and_then(Value::as_str);
            let bytes = request.get("bytes").and_then(Value::as_u64).unwrap_or(16) as usize;
            let pages = crate::pages::pages_of(&source, column, bytes)
                .map_err(|error| error.to_string())?;
            Ok(json!({
                "pages": pages.iter().map(|page| page.to_json()).collect::<Vec<_>>(),
            }))
        }
        "lookup" => {
            let condition: Value = request
                .get("condition")
                .cloned()
                .ok_or("the request needs a condition")?;
            let condition: Condition =
                crate::prune::parse(&condition).map_err(|error| error.to_string())?;
            let columns: Option<Vec<String>> = request
                .get("columns")
                .and_then(Value::as_array)
                .map(|names| {
                    names
                        .iter()
                        .filter_map(|name| name.as_str().map(|name| name.to_string()))
                        .collect()
                });
            let facts = crate::lookup::lookup_of(&source, &condition, columns.as_deref())
                .map_err(|error| error.to_string())?;
            Ok(facts.to_json())
        }
        "advise" => {
            let scan = request
                .get("scan")
                .and_then(Value::as_bool)
                .unwrap_or(false);
            let advice =
                crate::advise::advise_of(&source, scan, None).map_err(|error| error.to_string())?;
            Ok(advice.to_json())
        }
        "validate" => Ok(crate::validate::validate_of(&source).map_err(|error| error.to_string())?),
        other => Err(format!("unknown command: {other}")),
    }
}
