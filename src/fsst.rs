//! FSST: how much a string column would shrink if it were stored that way.
//!
//! FSST is **not** one of Parquet's encodings — Parquet has eight (PLAIN,
//! PLAIN_DICTIONARY, RLE, BIT_PACKED, DELTA_BINARY_PACKED,
//! DELTA_LENGTH_BYTE_ARRAY, DELTA_BYTE_ARRAY, BYTE_STREAM_SPLIT) and FSST is
//! not among them. DuckDB uses FSST in its own storage, not in its Parquet
//! writer.
//!
//! So this is not something a Parquet file can hold. It is the number for
//! "what if we wrote our own writer and stored the strings this way" — which
//! is the kind of question a lab exists to answer.

use std::collections::HashMap;

use fsst::{Compressor, CompressorBuilder, Symbol};

/// What the symbol table costs to store.
pub const SYMBOL_TABLE_BYTES: usize = 255 * 9;

/// Learn a symbol table from the values, and give back a compressor.
///
/// FSST picks its symbols by frequency: the suffix that shows up most often
/// (and saves the most bytes) becomes a symbol, and the suffixes it covers are
/// then covered by it.
pub fn train(values: &[String]) -> Compressor {
    // How often each suffix of up to eight bytes shows up.
    let mut counts: HashMap<Vec<u8>, usize> = HashMap::new();
    for value in values {
        let bytes = value.as_bytes();
        for start in 0..bytes.len() {
            let end = (start + 8).min(bytes.len());
            for length in 1..=(end - start) {
                let suffix = &bytes[start..start + length];
                // A zero byte is the escape in FSST, so it cannot be in a symbol.
                if suffix.contains(&0) {
                    continue;
                }
                *counts.entry(suffix.to_vec()).or_insert(0) += 1;
            }
        }
    }

    // What each candidate would save: how often it shows up, times the bytes
    // it saves (its length, minus the code that replaces it).
    let mut candidates: Vec<(Vec<u8>, usize, usize)> = counts
        .into_iter()
        .map(|(suffix, count)| {
            let gain = count * suffix.len().saturating_sub(1);
            (suffix, count, gain)
        })
        .collect();
    candidates.sort_by_key(|candidate| std::cmp::Reverse(candidate.2));

    let mut builder = CompressorBuilder::new();
    let mut chosen: Vec<Vec<u8>> = Vec::new();
    for (suffix, _, _) in candidates {
        if chosen.len() >= 255 {
            break;
        }
        // A symbol that starts with one we already have would never be used.
        if chosen.iter().any(|symbol| symbol.starts_with(&suffix)) {
            continue;
        }
        // Nor one that starts with a symbol we already have: the shorter one
        // wins.
        if chosen
            .iter()
            .any(|symbol| suffix.starts_with(symbol.as_slice()))
        {
            continue;
        }
        let mut padded = [0u8; 8];
        padded[..suffix.len()].copy_from_slice(&suffix);
        let symbol = Symbol::from_slice(&padded);
        builder.insert(symbol, symbol.len());
        chosen.push(suffix);
    }
    builder.build()
}
