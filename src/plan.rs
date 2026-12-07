//! A plan for writing a Parquet file.
//!
//! The vocabulary is DuckDB's — the names of its `COPY ... TO` options — so
//! that somebody who knows DuckDB already knows this. A plan is a set of
//! options; turning it into a writer is a translation, and the translation
//! lives here (in Rust), not in the script that writes the plan.

use std::collections::BTreeMap;

use anyhow::{anyhow, Context, Result};
use parquet::basic::{Compression, Encoding};
use parquet::file::metadata::KeyValue;
use parquet::file::properties::{
    BloomFilterPosition, EnabledStatistics, WriterProperties, WriterVersion,
};
use parquet::schema::types::ColumnPath;

/// The options we know about, and whether we can do them yet.
///
/// The names are DuckDB's `COPY ... TO` options for Parquet (taken from
/// `parquet_extension.cpp` in the DuckDB source).
const KNOWN: &[(&str, bool)] = &[
    ("compression", true),
    ("codec", true),
    ("compression_level", true),
    ("row_group_size", true),
    ("row_group_size_bytes", true),
    ("row_groups_per_file", false),
    ("data_page_size_limit", true),
    ("dictionary_size_limit", true),
    ("string_dictionary_page_size_limit", true),
    ("write_bloom_filter", true),
    ("bloom_filter_false_positive_ratio", true),
    ("write_page_index", true),
    ("parquet_version", true),
    ("kv_metadata", true),
    ("write_timestamp_as_int96", false),
    ("timestamp_is_adjusted_to_utc", false),
    ("encryption_config", false),
    ("shredding", false),
    ("field_ids", false),
    // Ours: DuckDB decides on its own whether a dictionary pays, and deprecated
    // the option that used to say so. We keep the name and make it work.
    ("dictionary_compression_ratio_threshold", true),
    // Ours: the dictionary, on or off, for every column or for one.
    ("dictionary", true),
    // Ours: the encoding, for every column or for one.
    ("encoding", true),
    // Ours (Arrow has them, DuckDB does not): the knobs that make the
    // metadata smaller.
    ("statistics_truncate_length", true),
    ("column_index_truncate_length", true),
    ("write_row_group_number_distinct_values", true),
    ("data_page_row_count_limit", true),
    ("write_page_header_statistics", true),
    ("bloom_filter_max_ndv", true),
    ("bloom_filter_position", true),
    ("bloom_filter_for_dictionary_encoded_chunks", true),
    ("created_by", true),
];

/// The columns of a file, with how many different values they have when the
/// plan needs to know.
pub fn columns_of(path: &std::path::Path, plan: &Plan, rows: i64) -> Result<Vec<Column>> {
    let facts = crate::meta::column_facts(path, false)?;
    let mut columns: Vec<Column> = facts
        .iter()
        .map(|column| Column {
            name: column.name.clone(),
            kind: Some(Kind::of_physical(&column.physical_type)),
            distinct: None,
            bytes: None,
            rows,
        })
        .collect();

    if plan.needs_distinct() {
        let scan = crate::meta::scan_distinct(path)?;
        for (index, column) in columns.iter_mut().enumerate() {
            column.distinct = scan.get(index).map(|(values, _)| values.len() as u64);
            column.bytes = scan.get(index).map(|(_, bytes)| *bytes);
        }
    }
    Ok(columns)
}

/// The share of a column's plain bytes that a dictionary may cost before it
/// stops paying for itself.
///
/// This is our approximation of what DuckDB's writer decides on its own (it
/// keeps a dictionary per page and falls back to plain when the dictionary
/// grows past the data). A column whose values are all different gains
/// nothing from a dictionary and pays for it twice: once in the dictionary
/// itself, once in the indices.
pub const DEFAULT_DICTIONARY_THRESHOLD: f64 = 0.5;

/// The options we know, and whether we can do them yet.
pub fn known_options() -> Vec<(&'static str, bool)> {
    KNOWN.to_vec()
}

/// What kind of values a column holds — enough to know which encodings fit.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    /// Integers.
    Integer,
    /// Floating point.
    Float,
    /// Bytes and strings.
    Bytes,
    /// Anything else.
    Other,
}

impl Kind {
    /// The kind of an Arrow type.
    pub fn of(data_type: &arrow_schema::DataType) -> Kind {
        use arrow_schema::DataType::*;
        match data_type {
            Int8 | Int16 | Int32 | Int64 | UInt8 | UInt16 | UInt32 | UInt64 => Kind::Integer,
            Float16 | Float32 | Float64 => Kind::Float,
            Utf8 | LargeUtf8 | Utf8View | Binary | LargeBinary | BinaryView
            | FixedSizeBinary(_) => Kind::Bytes,
            _ => Kind::Other,
        }
    }

    /// The kind a Parquet physical type means.
    pub fn of_physical(physical_type: &str) -> Kind {
        match physical_type {
            "INT32" | "INT64" => Kind::Integer,
            "FLOAT" | "DOUBLE" => Kind::Float,
            "BYTE_ARRAY" | "FIXED_LEN_BYTE_ARRAY" => Kind::Bytes,
            _ => Kind::Other,
        }
    }
}

/// The name an encoding is written with in the settings.
pub fn encoding_name(encoding: &Encoding) -> &'static str {
    match encoding {
        Encoding::PLAIN => "plain",
        Encoding::PLAIN_DICTIONARY => "plain-dictionary",
        Encoding::RLE_DICTIONARY => "rle-dictionary",
        Encoding::DELTA_BINARY_PACKED => "delta",
        Encoding::DELTA_LENGTH_BYTE_ARRAY => "delta-length-bytes",
        Encoding::DELTA_BYTE_ARRAY => "delta-bytes",
        Encoding::BYTE_STREAM_SPLIT => "byte-stream-split",
        _ => "that encoding",
    }
}

/// Whether an encoding can be used on a column of that kind.
///
/// The encodings are not interchangeable: delta is for integers, the
/// byte-array ones are for strings, and byte-stream-split is for floats.
/// arrow-rs does not check — it panics halfway through the write.
pub fn encoding_fits(encoding: &Encoding, kind: Kind) -> bool {
    match encoding {
        Encoding::PLAIN | Encoding::PLAIN_DICTIONARY | Encoding::RLE_DICTIONARY => true,
        Encoding::DELTA_BINARY_PACKED => kind == Kind::Integer,
        Encoding::DELTA_LENGTH_BYTE_ARRAY | Encoding::DELTA_BYTE_ARRAY => kind == Kind::Bytes,
        Encoding::BYTE_STREAM_SPLIT => kind == Kind::Float,
        _ => true,
    }
}

/// One column, as far as a plan is concerned.
#[derive(Clone, Debug)]
pub struct Column {
    /// The column's name.
    pub name: String,
    /// What kind of values it holds, when we know.
    pub kind: Option<Kind>,
    /// How many different values it has, when we know.
    pub distinct: Option<u64>,
    /// How many bytes the values take, uncompressed, when we know.
    pub bytes: Option<u64>,
    /// How many rows the file has.
    pub rows: i64,
}

/// A plan: the options for writing a file.
#[derive(Clone, Debug, Default)]
pub struct Plan {
    options: BTreeMap<String, String>,
}

impl Plan {
    /// A plan with nothing in it.
    pub fn new() -> Self {
        Self::default()
    }

    /// Set an option. The name is checked, so a typo is an error and not a
    /// setting that quietly does nothing.
    pub fn set(&mut self, name: &str, value: &str) -> Result<()> {
        let name = name.trim().to_lowercase();
        let (name, column) = match name.split_once('.') {
            Some((name, column)) => (name.to_string(), Some(column.to_string())),
            None => (name, None),
        };
        let known = KNOWN.iter().find(|(option, _)| *option == name);
        match known {
            Some((_, true)) => {}
            Some((_, false)) => return Err(anyhow!("{name} is a DuckDB option we do not do yet")),
            None => {
                return Err(anyhow!(
                    "unknown option: {name} (the ones we know: {})",
                    KNOWN
                        .iter()
                        .filter(|(_, supported)| *supported)
                        .map(|(option, _)| *option)
                        .collect::<Vec<_>>()
                        .join(", ")
                ))
            }
        }
        let key = match column {
            Some(column) => format!("{name}.{column}"),
            None => name,
        };
        self.options.insert(key, value.to_string());
        Ok(())
    }

    /// Take the options of another plan on top of this one.
    pub fn merge(&mut self, other: &Plan) {
        for (name, value) in &other.options {
            self.options.insert(name.clone(), value.clone());
        }
    }

    /// The value of an option.
    pub fn get(&self, name: &str) -> Option<&str> {
        self.options.get(name).map(|value| value.as_str())
    }

    /// The value of an option for one column.
    pub fn get_for(&self, name: &str, column: &str) -> Option<&str> {
        self.get(&format!("{name}.{column}"))
    }

    /// The options, for printing.
    pub fn entries(&self) -> impl Iterator<Item = (&String, &String)> {
        self.options.iter()
    }

    /// Whether the plan needs to know how many distinct values each column
    /// has.
    ///
    /// It does whenever the dictionary is not turned off for every column:
    /// the whole point is to decide per column.
    pub fn needs_distinct(&self) -> bool {
        self.get("dictionary") != Some("off")
    }

    /// Turn the plan into the settings a writer takes.
    ///
    /// `columns` is what the plan needs to know about the data: the columns
    /// and, where we counted them, how many different values they have.
    pub fn writer_properties(&self, columns: &[Column]) -> Result<WriterProperties> {
        let mut properties = WriterProperties::builder();
        let mut writer_version = WriterVersion::PARQUET_1_0;
        let mut encodings: Vec<Encoding> = Vec::new();

        if let Some(codec) = self.get("compression").or_else(|| self.get("codec")) {
            properties = properties.set_compression(compression_of(codec, self.level())?);
        }
        if let Some(rows) = self.get("row_group_size") {
            properties =
                properties.set_max_row_group_row_count(Some(number(rows, "row_group_size")?));
        }
        if let Some(bytes) = self.get("row_group_size_bytes") {
            properties =
                properties.set_max_row_group_bytes(Some(number(bytes, "row_group_size_bytes")?));
        }
        if let Some(size) = self.get("data_page_size_limit") {
            properties = properties.set_data_page_size_limit(number(size, "data_page_size_limit")?);
        }
        if let Some(size) = self.get("dictionary_size_limit") {
            properties =
                properties.set_dictionary_page_size_limit(number(size, "dictionary_size_limit")?);
        }
        if let Some(on) = self.get("write_bloom_filter") {
            properties = properties.set_bloom_filter_enabled(on_off(on, "write_bloom_filter")?);
        }
        if let Some(ratio) = self.get("bloom_filter_false_positive_ratio") {
            properties = properties
                .set_bloom_filter_fpp(decimal(ratio, "bloom_filter_false_positive_ratio")?);
        }
        if let Some(on) = self.get("write_page_index") {
            let on = on_off(on, "write_page_index")?;
            // The page index is the offset index plus the per-page statistics.
            properties = properties.set_offset_index_disabled(!on);
            properties = properties.set_statistics_enabled(if on {
                EnabledStatistics::Page
            } else {
                EnabledStatistics::Chunk
            });
        }
        if let Some(version) = self.get("parquet_version") {
            writer_version = match version.to_lowercase().as_str() {
                "v1" | "1" | "1.0" => WriterVersion::PARQUET_1_0,
                "v2" | "2" | "2.0" => WriterVersion::PARQUET_2_0,
                other => return Err(anyhow!("parquet_version takes v1 or v2, not {other}")),
            };
            properties = properties.set_writer_version(writer_version);
        }
        if let Some(metadata) = self.get("kv_metadata") {
            let entries: Vec<KeyValue> = metadata
                .split(',')
                .filter(|pair| !pair.is_empty())
                .filter_map(|pair| {
                    pair.split_once('=').map(|(key, value)| KeyValue {
                        key: key.to_string(),
                        value: Some(value.to_string()),
                    })
                })
                .collect();
            properties = properties.set_key_value_metadata(Some(entries));
        }
        if let Some(encoding) = self.get("encoding") {
            let encoding = encoding_of(encoding)?;
            // The encoding applies to every column, so every column has to
            // be able to take it. arrow-rs would panic halfway through the
            // write; say which column cannot.
            for column in columns {
                if let Some(kind) = column.kind {
                    if !encoding_fits(&encoding, kind) {
                        return Err(anyhow!(
                            "encoding {} does not fit the column {} ({kind:?}) — \
                             name the columns instead: encoding.<column>={}",
                            encoding_name(&encoding),
                            column.name,
                            encoding_name(&encoding)
                        ));
                    }
                }
            }
            encodings.push(encoding);
            properties = properties.set_encoding(encoding);
        }
        if let Some(length) = self.get("statistics_truncate_length") {
            properties = properties.set_statistics_truncate_length(Some(number(
                length,
                "statistics_truncate_length",
            )?));
        }
        if let Some(length) = self.get("column_index_truncate_length") {
            properties = properties.set_column_index_truncate_length(Some(number(
                length,
                "column_index_truncate_length",
            )?));
        }
        if let Some(on) = self.get("write_row_group_number_distinct_values") {
            properties = properties.set_write_row_group_number_distinct_values(on_off(
                on,
                "write_row_group_number_distinct_values",
            )?);
        }
        if let Some(rows) = self.get("data_page_row_count_limit") {
            properties = properties
                .set_data_page_row_count_limit(number(rows, "data_page_row_count_limit")?);
        }
        if let Some(on) = self.get("write_page_header_statistics") {
            properties = properties
                .set_write_page_header_statistics(on_off(on, "write_page_header_statistics")?);
        }
        if let Some(count) = self.get("bloom_filter_max_ndv") {
            properties =
                properties.set_bloom_filter_max_ndv(number(count, "bloom_filter_max_ndv")? as u64);
        }
        if let Some(position) = self.get("bloom_filter_position") {
            properties =
                properties.set_bloom_filter_position(match position.to_lowercase().as_str() {
                    "after-row-group" => BloomFilterPosition::AfterRowGroup,
                    "end" => BloomFilterPosition::End,
                    other => {
                        return Err(anyhow!(
                            "bloom_filter_position takes after-row-group or end, not {other}"
                        ))
                    }
                });
        }
        if let Some(on) = self.get("bloom_filter_for_dictionary_encoded_chunks") {
            properties = properties.set_bloom_filter_for_dictionary_encoded_chunks(on_off(
                on,
                "bloom_filter_for_dictionary_encoded_chunks",
            )?);
        }
        if let Some(name) = self.get("created_by") {
            properties = properties.set_created_by(name.to_string());
        }
        if let Some(on) = self.get("dictionary") {
            properties = properties.set_dictionary_enabled(on_off(on, "dictionary")?);
        }

        // The per-column knobs: a column's own setting wins over the global one.
        for column in columns {
            let path = ColumnPath::from(column.name.clone());
            if let Some(codec) = self.get_for("compression", &column.name) {
                properties = properties
                    .set_column_compression(path.clone(), compression_of(codec, self.level())?);
            }
            if let Some(encoding) = self.get_for("encoding", &column.name) {
                let encoding = encoding_of(encoding)?;
                if let Some(kind) = column.kind {
                    if !encoding_fits(&encoding, kind) {
                        return Err(anyhow!(
                            "encoding {} does not fit the column {} ({kind:?})",
                            encoding_name(&encoding),
                            column.name
                        ));
                    }
                }
                encodings.push(encoding);
                properties = properties.set_column_encoding(path.clone(), encoding);
            }
            if let Some(on) = self.get_for("dictionary", &column.name) {
                properties = properties
                    .set_column_dictionary_enabled(path.clone(), on_off(on, "dictionary")?);
            }
        }

        // Our own: the dictionary only pays when it is worth its bytes. The
        // threshold is the share of the plain bytes the dictionary may cost;
        // a column above it is written without a dictionary.
        //
        // This is on by default: a writer that always uses a dictionary makes
        // a column of distinct values bigger, not smaller.
        //
        // What the user said wins over our judgement: `dictionary=on` keeps it
        // on everywhere, and `dictionary.<column>` keeps that column as it was
        // asked for.
        let threshold = match self.get("dictionary_compression_ratio_threshold") {
            Some(value) => decimal(value, "dictionary_compression_ratio_threshold")?,
            None => DEFAULT_DICTIONARY_THRESHOLD,
        };
        let asked_for = self
            .get("dictionary")
            .map(|value| matches!(value.to_lowercase().as_str(), "on" | "true" | "yes" | "1"));
        if asked_for != Some(true) {
            for column in columns {
                if column.distinct.is_none() {
                    // We do not know how many different values it has, so we
                    // do not touch it.
                    continue;
                }
                if self.get_for("dictionary", &column.name).is_some() {
                    // The user said what they wanted for this column.
                    continue;
                }
                properties = properties.set_column_dictionary_enabled(
                    ColumnPath::from(column.name.clone()),
                    dictionary_pays(column, threshold),
                );
            }
        }

        // The specification keeps the delta and byte-stream-split encodings
        // for version 2.0 files. A version 1.0 file that carries one is
        // invalid, so say which knob is missing instead of writing a file
        // other readers will reject.
        for encoding in &encodings {
            if needs_version_2(encoding) && writer_version != WriterVersion::PARQUET_2_0 {
                return Err(anyhow!(
                    "encoding {encoding:?} is only allowed in a version 2.0 file — add parquet_version=v2"
                ));
            }
        }

        Ok(properties.build())
    }

    /// The compression level, if the plan has one.
    fn level(&self) -> Option<i32> {
        self.get("compression_level")
            .and_then(|level| level.parse().ok())
    }
}

/// What we know about the values of a column: how many different ones there
/// are, and how many bytes they take.
#[derive(Clone, Copy, Debug)]
pub struct Values {
    /// How many different values there are.
    pub distinct: usize,
    /// How many bytes the values take, uncompressed.
    pub bytes: u64,
}

/// What we know about the values of each column of a batch.
pub fn values_of_batch(batch: &arrow_array::RecordBatch) -> Vec<Values> {
    let mut out: Vec<Values> = Vec::new();
    for column in batch.columns() {
        let mut set = std::collections::HashSet::new();
        let mut bytes = 0u64;
        for row in 0..batch.num_rows() {
            set.insert(crate::value::cell(column, row).to_string());
            bytes += crate::value::size_of(column, row) as u64;
        }
        out.push(Values {
            distinct: set.len(),
            bytes,
        });
    }
    out
}

/// Whether a column's dictionary pays for itself.
///
/// Two things have to hold:
///
/// · **There is enough repetition.** Every row needs an index into the
///   dictionary, so a column whose values barely repeat gains nothing.
/// · **The dictionary is cheaper than the values themselves.** It has to hold
///   every different value, so wide values (a UUID, say) can cost more than
///   the data they replace, even when fewer than half the rows differ.
///
/// The threshold is the share both are measured against.
fn dictionary_pays(column: &Column, threshold: f64) -> bool {
    let (distinct, bytes) = match (column.distinct, column.bytes) {
        (Some(distinct), Some(bytes)) => (distinct, bytes),
        // We do not know enough to decide, so we do not touch it.
        _ => return true,
    };
    let rows = column.rows.max(0) as f64;
    if rows == 0.0 || bytes == 0 {
        return true;
    }
    // Is there enough repetition for the index to be worth it?
    if (distinct as f64) / rows > threshold {
        return false;
    }
    // What PLAIN would take: the values themselves.
    let plain = bytes as f64;
    let average = plain / rows;
    // An index into the dictionary: it takes as many bits as it takes to
    // name a value, and the repeats are cheap (they run). So the index costs
    // about that many bits per row — and nothing at all for a column that
    // never changes.
    let index = if distinct <= 1 {
        0.0
    } else {
        rows * (distinct as f64).log2() / 8.0
    };
    let dictionary = distinct as f64 * average + index;
    dictionary <= threshold * plain
}

/// Read a number.
fn number(value: &str, name: &str) -> Result<usize> {
    value
        .parse()
        .with_context(|| format!("{name} takes a number, not {value}"))
}

/// Read a decimal number.
fn decimal(value: &str, name: &str) -> Result<f64> {
    value
        .parse()
        .with_context(|| format!("{name} takes a number, not {value}"))
}

/// Read an on or off.
fn on_off(value: &str, name: &str) -> Result<bool> {
    match value.to_lowercase().as_str() {
        "on" | "true" | "yes" | "1" => Ok(true),
        "off" | "false" | "no" | "0" => Ok(false),
        other => Err(anyhow!("{name} takes on or off, not {other}")),
    }
}

/// Read a compression, with the level the plan gives.
fn compression_of(name: &str, level: Option<i32>) -> Result<Compression> {
    let level = level.unwrap_or(1);
    match name.to_lowercase().as_str() {
        "snappy" => Ok(Compression::SNAPPY),
        "none" | "uncompressed" => Ok(Compression::UNCOMPRESSED),
        "lz4" | "lz4_raw" => Ok(Compression::LZ4_RAW),
        "gzip" => Ok(Compression::GZIP(parquet::basic::GzipLevel::try_new(
            level.max(1) as u32,
        )?)),
        "brotli" => Ok(Compression::BROTLI(parquet::basic::BrotliLevel::try_new(
            level.max(1) as u32,
        )?)),
        "zstd" => Ok(Compression::ZSTD(parquet::basic::ZstdLevel::try_new(
            level,
        )?)),
        other => Err(anyhow!("unknown compression: {other}")),
    }
}

/// Read an encoding.
fn encoding_of(name: &str) -> Result<Encoding> {
    match name.to_lowercase().as_str() {
        "plain" => Ok(Encoding::PLAIN),
        "delta" | "delta_binary_packed" => Ok(Encoding::DELTA_BINARY_PACKED),
        "delta-length-bytes" => Ok(Encoding::DELTA_LENGTH_BYTE_ARRAY),
        "delta-bytes" | "delta_byte_array" => Ok(Encoding::DELTA_BYTE_ARRAY),
        "byte-stream-split" | "byte_stream_split" => Ok(Encoding::BYTE_STREAM_SPLIT),
        other => Err(anyhow!("unknown encoding: {other}")),
    }
}

/// Whether an encoding is only allowed in a version 2.0 file.
///
/// The Parquet specification keeps these four out of version 1.0: they were
/// introduced with version 2.0, so a v1 file that carries them is invalid.
fn needs_version_2(encoding: &Encoding) -> bool {
    matches!(
        encoding,
        Encoding::DELTA_BINARY_PACKED
            | Encoding::DELTA_LENGTH_BYTE_ARRAY
            | Encoding::DELTA_BYTE_ARRAY
            | Encoding::BYTE_STREAM_SPLIT
    )
}

/// Read one option the user gave, in either DuckDB's spelling or the short
/// one.
///
/// DuckDB's spelling is `name=value` (`compression=zstd`). The short one is
/// `name:value` (`zstd:19`), which is what the command line is nicer with.
pub fn parse_option(option: &str) -> Result<Vec<(String, String)>> {
    let option = option.trim();
    if let Some((name, value)) = option.split_once('=') {
        return Ok(vec![(name.trim().to_string(), value.trim().to_string())]);
    }
    if let Some((name, value)) = option.split_once(':') {
        return Ok(match name.to_lowercase().as_str() {
            "row-group" | "row_group" | "rowgroup" => {
                vec![("row_group_size".to_string(), value.trim().to_string())]
            }
            "page-size" | "page_size" => {
                vec![("data_page_size_limit".to_string(), value.trim().to_string())]
            }
            "dictionary" => vec![("dictionary".to_string(), value.trim().to_string())],
            "encoding" => vec![("encoding".to_string(), value.trim().to_string())],
            "data-page" | "data_page" => {
                vec![("parquet_version".to_string(), value.trim().to_string())]
            }
            _ => {
                // A compression with its level: `zstd:19`.
                vec![
                    ("compression".to_string(), name.trim().to_string()),
                    ("compression_level".to_string(), value.trim().to_string()),
                ]
            }
        });
    }
    // A bare compression: `snappy`.
    Ok(vec![("compression".to_string(), option.to_string())])
}
