//! What is in the file: its facts, its schema, and its columns' statistics.

use std::collections::{BTreeMap, BTreeSet, HashSet};
use std::fs::File;
use std::io::Seek;
use std::path::Path;
use std::sync::Arc;

use anyhow::{Context, Result};
use bytes::Bytes;
use parquet::arrow::arrow_reader::{ArrowReaderOptions, ParquetRecordBatchReaderBuilder};
use parquet::data_type::AsBytes;
use parquet::file::metadata::{PageIndexPolicy, ParquetMetaData};
use parquet::file::reader::{ChunkReader, Length};
use parquet::file::statistics::Statistics;
use serde_json::{json, Map, Value};

use crate::value::{data_type_name, field_json};

/// Open a Parquet file and read its footer.
pub fn open(path: &Path) -> Result<Arc<ParquetMetaData>> {
    Source::Path(path).open()
}

/// A file to read: a path on disk, or bytes already in memory.
///
/// **The wasm build has no filesystem**, so everything that reads a file takes
/// one of these. The path is the usual case; the bytes are what a browser
/// hands over.
#[derive(Clone, Copy)]
pub enum Source<'a> {
    /// A path on disk.
    Path(&'a Path),
    /// The bytes of the file, already in memory.
    Bytes(&'a [u8]),
}

impl<'a> Source<'a> {
    /// A reader over the file's bytes.
    pub fn reader(&self) -> Result<Reader> {
        match self {
            Source::Path(path) => Reader::open(path),
            Source::Bytes(bytes) => Ok(Reader::from_bytes(bytes)),
        }
    }

    /// How many bytes the file takes.
    pub fn size(&self) -> Result<u64> {
        match self {
            Source::Path(path) => Ok(std::fs::metadata(path)
                .with_context(|| format!("the size of {}", path.display()))?
                .len()),
            Source::Bytes(bytes) => Ok(bytes.len() as u64),
        }
    }

    /// The footer: the metadata.
    pub fn open(&self) -> Result<Arc<ParquetMetaData>> {
        // The page index is what says how many pages a column has, and how big
        // it is; without it those numbers are zero.
        let options =
            ArrowReaderOptions::default().with_page_index_policy(PageIndexPolicy::Optional);
        let builder =
            ParquetRecordBatchReaderBuilder::try_new_with_options(self.reader()?, options)
                .context("read the footer")?;
        Ok(builder.metadata().clone())
    }
}

/// A reader over a Parquet file: on disk, or already in memory.
///
/// **One type for both**, so everything that reads a file works the same way
/// either way — the wasm build has no filesystem, and a browser hands over
/// bytes.
pub struct Reader {
    inner: ReaderInner,
}

enum ReaderInner {
    File(File),
    Bytes(Bytes),
}

impl Reader {
    /// Open a file on disk.
    pub fn open(path: &Path) -> Result<Self> {
        let file = File::open(path).with_context(|| format!("open {}", path.display()))?;
        Ok(Reader {
            inner: ReaderInner::File(file),
        })
    }

    /// Read a few bytes at an offset.
    pub fn read_at(&mut self, offset: u64, buffer: &mut [u8]) -> Result<usize> {
        match &mut self.inner {
            ReaderInner::File(file) => {
                file.seek(std::io::SeekFrom::Start(offset))?;
                Ok(std::io::Read::read(file, buffer)?)
            }
            ReaderInner::Bytes(bytes) => {
                let start = (offset as usize).min(bytes.len());
                let end = (start + buffer.len()).min(bytes.len());
                let slice = &bytes[start..end];
                buffer[..slice.len()].copy_from_slice(slice);
                Ok(slice.len())
            }
        }
    }

    /// Read from bytes that are already in memory.
    pub fn from_bytes(bytes: &[u8]) -> Self {
        Reader {
            inner: ReaderInner::Bytes(Bytes::copy_from_slice(bytes)),
        }
    }
}

impl Length for Reader {
    fn len(&self) -> u64 {
        match &self.inner {
            ReaderInner::File(file) => file.metadata().map(|meta| meta.len()).unwrap_or(0),
            ReaderInner::Bytes(bytes) => bytes.len() as u64,
        }
    }
}

impl ChunkReader for Reader {
    type T = Box<dyn std::io::Read + Send + Sync>;

    fn get_bytes(&self, start: u64, length: usize) -> parquet::errors::Result<Bytes> {
        match &self.inner {
            ReaderInner::File(file) => file.get_bytes(start, length),
            ReaderInner::Bytes(bytes) => {
                let start = start as usize;
                let end = (start + length).min(bytes.len());
                Ok(bytes.slice(start..end))
            }
        }
    }

    fn get_read(&self, start: u64) -> parquet::errors::Result<Self::T> {
        match &self.inner {
            ReaderInner::File(file) => {
                let mut file = file.try_clone()?;
                file.seek(std::io::SeekFrom::Start(start))?;
                Ok(Box::new(file))
            }
            ReaderInner::Bytes(bytes) => {
                let start = start as usize;
                Ok(Box::new(std::io::Cursor::new(bytes.slice(start..))))
            }
        }
    }
}

/// The name of a source, for the messages.
pub fn source_name(source: &Source) -> String {
    match source {
        Source::Path(path) => path.display().to_string(),
        Source::Bytes(_) => "<bytes>".to_string(),
    }
}

/// What the footer says about the file as a whole.
#[derive(Clone, Debug)]
pub struct FileFacts {
    /// The path, as it was given.
    pub path: String,
    /// How many bytes the file is.
    pub size_bytes: u64,
    /// How many rows it holds.
    pub rows: i64,
    /// How many row groups it has.
    pub row_groups: usize,
    /// How many leaf columns it has.
    pub columns: usize,
    /// How many rows each row group holds.
    pub row_group_rows: Vec<i64>,
    /// The bytes the column chunks take.
    pub column_bytes: i64,
    /// The bytes after the data: the metadata, the page index, and the
    /// magic. This is what a reader fetches before it can read anything.
    pub footer_bytes: i64,
    /// The bytes the metadata itself takes (the tail of the file).
    pub metadata_bytes: i64,
    /// The bytes each row group takes.
    pub row_group_bytes: Vec<i64>,
    /// The bytes the dictionary pages take.
    pub dictionary_bytes: i64,
    /// The bytes the data pages take (the chunks without the dictionaries).
    pub data_bytes: i64,
    /// The bytes the page index takes (the column index and the offset index).
    pub page_index_bytes: i64,
    /// The bytes the bloom filters take.
    pub bloom_filter_bytes: i64,
    /// How many bloom filters there are (one per column chunk that has one).
    pub bloom_filter_count: usize,
    /// How many data pages the file has (when the page index says).
    pub page_count: usize,
    /// What one lookup reads, typically: the footer plus one row group.
    pub lookup_reads_typical: i64,
    /// What one lookup reads at worst: the footer plus the largest row group.
    pub lookup_reads_worst: i64,
    /// Who wrote the file.
    pub created_by: Option<String>,
    /// The Parquet format version.
    pub format_version: i32,
    /// The compressions the columns use.
    pub compressions: Vec<String>,
    /// The encodings the pages use.
    pub encodings: Vec<String>,
    /// The key-value metadata the writer left behind.
    pub key_value_metadata: Vec<Value>,
}

/// What the footer says about one column.
#[derive(Clone, Debug)]
pub struct ColumnFacts {
    /// The name of the leaf column (its path, when it is nested).
    pub name: String,
    /// The type a person reads: the logical type when the file has one, the
    /// Arrow type when it does not but the Arrow schema is there, the physical
    /// type when there is nothing better.
    pub data_type: String,
    /// The physical type (`INT64`, `BYTE_ARRAY`, …).
    pub physical_type: String,
    /// The logical type, when the file carries one.
    pub logical_type: String,
    /// The compression the column was written with.
    pub compression: String,
    /// The encodings its pages use.
    pub encodings: Vec<String>,
    /// How many values there are (nulls included).
    pub num_values: i64,
    /// How many of them are null.
    pub null_count: u64,
    /// The smallest value, when the footer has it.
    pub min: Option<Value>,
    /// The largest value, when the footer has it.
    pub max: Option<Value>,
    /// How many bytes the column takes in the file.
    pub compressed_size: i64,
    /// The bytes its dictionary pages take.
    pub dictionary_bytes: i64,
    /// The bytes its data pages take (the chunk without the dictionary).
    pub data_bytes: i64,
    /// The bytes its bloom filter takes.
    pub bloom_filter_bytes: i64,
    /// How many data pages it has (when the page index says).
    pub page_count: usize,
    /// How many bytes the values take before compression.
    pub uncompressed_size: i64,
    /// The distinct values, when the file was read to count them.
    pub distinct_count: Option<u64>,
    /// The statistics of each row group: what a reader uses to skip one.
    pub row_groups: Vec<GroupStat>,
}

/// What one row group holds of one column.
#[derive(Clone, Debug)]
pub struct GroupStat {
    /// Which row group this is.
    pub index: usize,
    /// How many rows it holds.
    pub rows: i64,
    /// The smallest value in it.
    pub min: Option<Value>,
    /// The largest value in it.
    pub max: Option<Value>,
}

/// The bytes one column chunk is made of: its dictionary page, its data
/// pages, its bloom filter and its page index.
fn chunk_parts(chunk: &parquet::file::metadata::ColumnChunkMetaData) -> (i64, i64, i64, i64) {
    let dictionary = match (chunk.dictionary_page_offset(), chunk.data_page_offset()) {
        (Some(dictionary), data) if dictionary < data => data - dictionary,
        _ => 0,
    };
    let data = chunk.compressed_size() - dictionary;
    let bloom = chunk.bloom_filter_length().unwrap_or(0) as i64;
    let index = chunk.column_index_length().unwrap_or(0) as i64
        + chunk.offset_index_length().unwrap_or(0) as i64;
    (dictionary, data, bloom, index)
}

/// How many data pages a column chunk has, when the file's page index says.
fn chunk_pages(metadata: &ParquetMetaData, group: usize, position: usize) -> usize {
    metadata
        .page_index_for_row_group(group)
        .offset_index(position)
        .map(|index| index.page_locations().len())
        .unwrap_or(0)
}

/// File-level facts: size, rows, row groups, who wrote it.
pub fn facts(path: &Path) -> Result<Value> {
    facts_of(&Source::Path(path))
}

/// The same, for a file that is not on disk.
pub fn facts_of(source: &Source) -> Result<Value> {
    let file = file_facts_of(source)?;
    Ok(json!({
        "file": file.path,
        "size_bytes": file.size_bytes,
        "rows": file.rows,
        "row_groups": file.row_groups,
        "columns": file.columns,
        "format_version": file.format_version,
        "created_by": file.created_by,
        "bytes_per_row": if file.rows > 0 {
            file.size_bytes as f64 / file.rows as f64
        } else {
            0.0
        },
        "column_bytes": file.column_bytes,
        "footer_bytes": file.footer_bytes,
        "metadata_bytes": file.metadata_bytes,
        "data_bytes": file.data_bytes,
        "dictionary_bytes": file.dictionary_bytes,
        "page_index_bytes": file.page_index_bytes,
        "bloom_filter_bytes": file.bloom_filter_bytes,
        "bloom_filter_count": file.bloom_filter_count,
        "page_count": file.page_count,
        "row_group_bytes": file.row_group_bytes,
        "lookup_reads_typical": file.lookup_reads_typical,
        "lookup_reads_worst": file.lookup_reads_worst,
        "rows_per_group": {
            "min": file.row_group_rows.iter().copied().min().unwrap_or(0),
            "max": file.row_group_rows.iter().copied().max().unwrap_or(0),
            "average": if file.row_group_rows.is_empty() {
                0
            } else {
                file.rows / file.row_groups as i64
            },
            "even": file
                .row_group_rows
                .iter()
                .all(|rows| *rows == file.row_group_rows[0]),
        },
        "compressions": file.compressions,
        "encodings": file.encodings,
        "key_value_metadata": file.key_value_metadata,
        "row_group_rows": file.row_group_rows,
    }))
}

/// The footer, read as facts.
pub fn file_facts(path: &Path) -> Result<FileFacts> {
    file_facts_of(&Source::Path(path))
}

/// The same, for a file that is not on disk.
pub fn file_facts_of(source: &Source) -> Result<FileFacts> {
    let metadata = source.open()?;
    let file = metadata.file_metadata();
    let size_bytes = source.size()?;
    let rows = file.num_rows();

    let mut compressions = BTreeSet::new();
    let mut encodings = BTreeSet::new();
    let mut column_bytes = 0i64;
    let mut row_group_bytes = Vec::new();
    let mut dictionary_bytes = 0i64;
    let mut data_bytes = 0i64;
    let mut page_index_bytes = 0i64;
    let mut bloom_filter_bytes = 0i64;
    let mut bloom_filter_count = 0usize;
    let mut page_count = 0usize;
    for (group_index, group) in metadata.row_groups().iter().enumerate() {
        let mut group_bytes = 0i64;
        for (position, chunk) in group.columns().iter().enumerate() {
            compressions.insert(format!("{}", chunk.compression_codec()));
            encodings.extend(chunk.encodings().map(|encoding| format!("{encoding}")));
            group_bytes += chunk.compressed_size();
            let (dictionary, data, bloom, index) = chunk_parts(chunk);
            dictionary_bytes += dictionary;
            data_bytes += data;
            bloom_filter_bytes += bloom;
            if chunk.bloom_filter_offset().is_some() {
                bloom_filter_count += 1;
            }
            page_index_bytes += index;
            page_count += chunk_pages(&metadata, group_index, position);
        }
        column_bytes += group_bytes;
        row_group_bytes.push(group_bytes);
    }

    let key_value_metadata: Vec<Value> = file
        .key_value_metadata()
        .map(|entries| {
            entries
                .iter()
                .map(|entry| {
                    json!({
                        "key": entry.key,
                        "value": entry.value,
                    })
                })
                .collect()
        })
        .unwrap_or_default();

    let footer_bytes = size_bytes as i64 - column_bytes;
    let metadata_bytes = metadata_size(source).unwrap_or(footer_bytes);
    let typical_group = if row_group_bytes.is_empty() {
        0
    } else {
        row_group_bytes.iter().sum::<i64>() / row_group_bytes.len() as i64
    };
    let largest_group = row_group_bytes.iter().copied().max().unwrap_or(0);

    Ok(FileFacts {
        path: source_name(source),
        size_bytes,
        rows,
        row_groups: metadata.row_groups().len(),
        columns: metadata.file_metadata().schema_descr().num_columns(),
        row_group_rows: metadata
            .row_groups()
            .iter()
            .map(|group| group.num_rows())
            .collect(),
        column_bytes,
        footer_bytes,
        metadata_bytes,
        row_group_bytes,
        dictionary_bytes,
        data_bytes,
        page_index_bytes,
        bloom_filter_bytes,
        bloom_filter_count,
        page_count,
        lookup_reads_typical: footer_bytes + typical_group,
        lookup_reads_worst: footer_bytes + largest_group,
        created_by: file.created_by().map(|text| text.to_string()),
        format_version: file.version(),
        compressions: compressions.into_iter().collect(),
        encodings: encodings.into_iter().collect(),
        key_value_metadata,
    })
}

/// How many bytes the metadata at the end of the file takes.
///
/// A Parquet file ends with the metadata, its length as four little-endian
/// bytes, and the magic `PAR1`.
fn metadata_size(source: &Source) -> Option<i64> {
    use std::io::{Read, Seek, SeekFrom};
    let size = source.size().ok()?;
    if size < 8 {
        return None;
    }
    let mut tail = [0u8; 8];
    match source {
        Source::Path(path) => {
            let mut file = File::open(path).ok()?;
            file.seek(SeekFrom::Start(size - 8)).ok()?;
            file.read_exact(&mut tail).ok()?;
        }
        Source::Bytes(bytes) => {
            let start = (size - 8) as usize;
            tail.copy_from_slice(bytes.get(start..start + 8)?);
        }
    }
    if &tail[4..8] != b"PAR1" {
        return None;
    }
    let length = u32::from_le_bytes([tail[0], tail[1], tail[2], tail[3]]) as i64;
    Some(length + 8)
}

/// The schema, as Arrow sees it.
pub fn schema(path: &Path) -> Result<Value> {
    schema_of(&Source::Path(path))
}

/// The same, for a file that is not on disk.
pub fn schema_of(source: &Source) -> Result<Value> {
    let builder =
        ParquetRecordBatchReaderBuilder::try_new(source.reader()?).context("read the footer")?;
    let arrow_schema = builder.schema().clone();
    let fields: Vec<Value> = arrow_schema
        .fields()
        .iter()
        .map(|field| field_json(field.as_ref()))
        .collect();
    Ok(json!({
        "file": source_name(source),
        "fields": fields,
    }))
}

/// The schema as flat lines: `name  type  nullable`.
pub fn schema_lines(path: &Path) -> Result<Vec<(String, String, bool)>> {
    schema_lines_of(&Source::Path(path))
}

/// The same, for a file that is not on disk.
pub fn schema_lines_of(source: &Source) -> Result<Vec<(String, String, bool)>> {
    let builder =
        ParquetRecordBatchReaderBuilder::try_new(source.reader()?).context("read the footer")?;
    let arrow_schema = builder.schema().clone();
    let mut lines = Vec::new();
    for field in arrow_schema.fields().iter() {
        lines.push((
            field.name().clone(),
            data_type_name(field.data_type()),
            field.is_nullable(),
        ));
    }
    Ok(lines)
}

/// Per-column statistics, taken from the footer.
///
/// With `scan`, the file is also read so the distinct counts are exact.
pub fn column_facts(path: &Path, scan: bool) -> Result<Vec<ColumnFacts>> {
    column_facts_of(&Source::Path(path), scan)
}

/// The same, for a file that is not on disk.
pub fn column_facts_of(source: &Source, scan: bool) -> Result<Vec<ColumnFacts>> {
    let metadata = source.open()?;
    let arrow_types = arrow_leaf_types_of(source)?;

    let distinct_counts: Option<Vec<(HashSet<String>, u64)>> = if scan {
        Some(scan_distinct_of(source)?)
    } else {
        None
    };

    // The columns of the footer are leaves: a struct column shows up as one
    // leaf per field, named by its path.
    let leaf_names: Vec<String> = metadata
        .file_metadata()
        .schema_descr()
        .columns()
        .iter()
        .map(|column| column.path().string())
        .collect();

    let mut per_column: BTreeMap<usize, ColumnStats> = BTreeMap::new();
    for (group_index, group) in metadata.row_groups().iter().enumerate() {
        for (position, chunk) in group.columns().iter().enumerate() {
            let stats = per_column.entry(position).or_insert_with(|| ColumnStats {
                path: chunk.column_path().string(),
                physical_type: format!("{}", chunk.column_type()),
                logical_type: chunk
                    .column_descr()
                    .logical_type_ref()
                    .map(|logical| format!("{logical:?}"))
                    .unwrap_or_else(|| "-".into()),
                compression: format!("{}", chunk.compression_codec()),
                encodings: BTreeSet::new(),
                num_values: 0,
                null_count: 0,
                min: None,
                max: None,
                compressed_size: 0,
                uncompressed_size: 0,
                dictionary_bytes: 0,
                data_bytes: 0,
                bloom_filter_bytes: 0,
                page_count: 0,
                row_groups: Vec::new(),
            });
            stats
                .encodings
                .extend(chunk.encodings().map(|encoding| format!("{encoding}")));
            stats.num_values += chunk.num_values();
            stats.compressed_size += chunk.compressed_size();
            stats.uncompressed_size += chunk.uncompressed_size();
            let (dictionary, data, bloom, _) = chunk_parts(chunk);
            stats.dictionary_bytes += dictionary;
            stats.data_bytes += data;
            stats.bloom_filter_bytes += bloom;
            stats.page_count += chunk_pages(&metadata, group_index, position);
            let mut group_min = Value::Null;
            let mut group_max = Value::Null;
            if let Some(statistics) = chunk.statistics() {
                stats.null_count += statistics.null_count_opt().unwrap_or(0);
                let (min, max) = bounds(statistics);
                group_min = min.clone().unwrap_or(Value::Null);
                group_max = max.clone().unwrap_or(Value::Null);
                stats.min = merge_min(stats.min.take(), min);
                stats.max = merge_max(stats.max.take(), max);
            }
            stats.row_groups.push(GroupStat {
                index: group_index,
                rows: group.num_rows(),
                min: if group_min.is_null() {
                    None
                } else {
                    Some(group_min)
                },
                max: if group_max.is_null() {
                    None
                } else {
                    Some(group_max)
                },
            });
        }
    }

    let mut facts = Vec::new();
    for (position, stats) in per_column.iter() {
        let name = leaf_names
            .get(*position)
            .cloned()
            .unwrap_or_else(|| stats.path.clone());
        // The Arrow type reads best (`utf8`, `decimal128(21,1)`); the logical
        // type is the writer's own wording, and the physical type is the
        // fallback when there is no Arrow schema to go by.
        let data_type = arrow_types
            .get(&stats.path)
            .cloned()
            .or_else(|| {
                if stats.logical_type != "-" {
                    Some(stats.logical_type.clone())
                } else {
                    None
                }
            })
            .unwrap_or_else(|| stats.physical_type.clone());
        facts.push(ColumnFacts {
            name,
            data_type,
            physical_type: stats.physical_type.clone(),
            logical_type: stats.logical_type.clone(),
            compression: stats.compression.clone(),
            encodings: stats.encodings.iter().cloned().collect(),
            num_values: stats.num_values,
            null_count: stats.null_count,
            min: stats.min.clone(),
            max: stats.max.clone(),
            compressed_size: stats.compressed_size,
            uncompressed_size: stats.uncompressed_size,
            dictionary_bytes: stats.dictionary_bytes,
            data_bytes: stats.data_bytes,
            bloom_filter_bytes: stats.bloom_filter_bytes,
            page_count: stats.page_count,
            distinct_count: distinct_counts
                .as_ref()
                .and_then(|sets| sets.get(*position))
                .map(|(set, _)| set.len() as u64),
            row_groups: stats.row_groups.clone(),
        });
    }
    Ok(facts)
}

/// Per-column statistics as JSON.
pub fn columns(path: &Path, scan: bool) -> Result<Value> {
    columns_of(&Source::Path(path), scan)
}

/// The same, for a file that is not on disk.
pub fn columns_of(source: &Source, scan: bool) -> Result<Value> {
    let file = file_facts_of(source)?;
    let facts = column_facts_of(source, scan)?;

    let mut out = Vec::new();
    for column in facts {
        let mut object = Map::new();
        object.insert("name".into(), Value::String(column.name.clone()));
        object.insert("type".into(), Value::String(column.data_type.clone()));
        object.insert(
            "physical_type".into(),
            Value::String(column.physical_type.clone()),
        );
        object.insert(
            "logical_type".into(),
            Value::String(column.logical_type.clone()),
        );
        object.insert(
            "compression".into(),
            Value::String(column.compression.clone()),
        );
        object.insert(
            "encodings".into(),
            Value::Array(
                column
                    .encodings
                    .iter()
                    .map(|encoding| Value::String(encoding.clone()))
                    .collect(),
            ),
        );
        object.insert("num_values".into(), json!(column.num_values));
        object.insert("null_count".into(), json!(column.null_count));
        object.insert("min".into(), column.min.clone().unwrap_or(Value::Null));
        object.insert("max".into(), column.max.clone().unwrap_or(Value::Null));
        object.insert("compressed_size".into(), json!(column.compressed_size));
        // The same number, under the name a script would reach for.
        object.insert("bytes".into(), json!(column.compressed_size));
        object.insert("uncompressed_size".into(), json!(column.uncompressed_size));
        object.insert("dictionary_bytes".into(), json!(column.dictionary_bytes));
        object.insert("data_bytes".into(), json!(column.data_bytes));
        object.insert(
            "bloom_filter_bytes".into(),
            json!(column.bloom_filter_bytes),
        );
        object.insert("page_count".into(), json!(column.page_count));
        object.insert(
            "share".into(),
            json!(if file.size_bytes > 0 {
                column.compressed_size as f64 / file.size_bytes as f64
            } else {
                0.0
            }),
        );
        object.insert(
            "ratio".into(),
            json!(if column.uncompressed_size > 0 {
                column.compressed_size as f64 / column.uncompressed_size as f64
            } else {
                0.0
            }),
        );
        object.insert(
            "bytes_per_value".into(),
            json!(if column.num_values > 0 {
                column.compressed_size as f64 / column.num_values as f64
            } else {
                0.0
            }),
        );
        if let Some(distinct) = column.distinct_count {
            object.insert("distinct_count".into(), json!(distinct));
        }
        let row_groups: Vec<Value> = column
            .row_groups
            .iter()
            .map(|group| {
                json!({
                    "index": group.index,
                    "rows": group.rows,
                    "min": group.min.clone().unwrap_or(Value::Null),
                    "max": group.max.clone().unwrap_or(Value::Null),
                })
            })
            .collect();
        object.insert("row_groups".into(), Value::Array(row_groups));
        out.push(Value::Object(object));
    }

    Ok(json!({
        "file": source_name(source),
        "size_bytes": file.size_bytes,
        "column_bytes": file.column_bytes,
        "footer_bytes": file.footer_bytes,
        "metadata_bytes": file.metadata_bytes,
        "data_bytes": file.data_bytes,
        "dictionary_bytes": file.dictionary_bytes,
        "page_index_bytes": file.page_index_bytes,
        "bloom_filter_bytes": file.bloom_filter_bytes,
        "bloom_filter_count": file.bloom_filter_count,
        "page_count": file.page_count,
        "row_group_bytes": file.row_group_bytes,
        "lookup_reads_typical": file.lookup_reads_typical,
        "lookup_reads_worst": file.lookup_reads_worst,
        "rows_per_group": {
            "min": file.row_group_rows.iter().copied().min().unwrap_or(0),
            "max": file.row_group_rows.iter().copied().max().unwrap_or(0),
            "average": if file.row_group_rows.is_empty() {
                0
            } else {
                file.rows / file.row_groups as i64
            },
            "even": file
                .row_group_rows
                .iter()
                .all(|rows| *rows == file.row_group_rows[0]),
        },
        "columns": out,
    }))
}

/// The Arrow type of every leaf of a file, keyed by the leaf's path.
///
/// The Arrow schema of a file is a friendlier name for a column than the
/// physical type is: `BYTE_ARRAY` is what the bytes are, `utf8` is what they
/// mean.
fn arrow_leaf_types_of(source: &Source) -> Result<BTreeMap<String, String>> {
    let builder =
        ParquetRecordBatchReaderBuilder::try_new(source.reader()?).context("read the footer")?;
    let arrow_schema = builder.schema().clone();

    let mut types = BTreeMap::new();
    for field in arrow_schema.fields().iter() {
        collect_leaves(field, "", &mut types);
    }
    Ok(types)
}

/// Walk a field down to its leaves.
fn collect_leaves(field: &arrow_schema::Field, prefix: &str, types: &mut BTreeMap<String, String>) {
    let path = if prefix.is_empty() {
        field.name().clone()
    } else {
        format!("{prefix}.{}", field.name())
    };
    match field.data_type() {
        arrow_schema::DataType::Struct(fields) => {
            for inner in fields.iter() {
                collect_leaves(inner, &path, types);
            }
        }
        arrow_schema::DataType::List(inner)
        | arrow_schema::DataType::LargeList(inner)
        | arrow_schema::DataType::FixedSizeList(inner, _)
        | arrow_schema::DataType::Map(inner, _) => collect_leaves(inner, &path, types),
        other => {
            types.insert(path, data_type_name(other));
        }
    }
}

struct ColumnStats {
    path: String,
    physical_type: String,
    logical_type: String,
    compression: String,
    encodings: BTreeSet<String>,
    num_values: i64,
    null_count: u64,
    min: Option<Value>,
    max: Option<Value>,
    compressed_size: i64,
    uncompressed_size: i64,
    dictionary_bytes: i64,
    data_bytes: i64,
    bloom_filter_bytes: i64,
    page_count: usize,
    row_groups: Vec<GroupStat>,
}

/// Read the file and count the distinct values of every column, and how many
/// bytes the values take.
pub fn scan_distinct(path: &Path) -> Result<Vec<(HashSet<String>, u64)>> {
    scan_distinct_of(&Source::Path(path))
}

/// The same, for a file that is not on disk.
pub fn scan_distinct_of(source: &Source) -> Result<Vec<(HashSet<String>, u64)>> {
    let reader = ParquetRecordBatchReaderBuilder::try_new(source.reader()?)?
        .with_batch_size(8192)
        .build()?;
    let mut sets: Vec<(HashSet<String>, u64)> = Vec::new();
    for batch in reader {
        let batch = batch?;
        if sets.is_empty() {
            sets = (0..batch.num_columns())
                .map(|_| (HashSet::new(), 0u64))
                .collect();
        }
        for (index, column) in batch.columns().iter().enumerate() {
            let (set, bytes) = &mut sets[index];
            for row in 0..batch.num_rows() {
                let value = crate::value::cell(column, row);
                set.insert(value.to_string());
                *bytes += crate::value::size_of(column, row) as u64;
            }
        }
    }
    Ok(sets)
}

/// The smallest of two bounds, comparing as JSON numbers when possible.
fn merge_min(left: Option<Value>, right: Option<Value>) -> Option<Value> {
    match (left, right) {
        (None, other) | (other, None) => other,
        (Some(a), Some(b)) => {
            let take_a = match (&a, &b) {
                (Value::Number(x), Value::Number(y)) => {
                    x.as_f64().unwrap_or(f64::MAX) <= y.as_f64().unwrap_or(f64::MAX)
                }
                _ => {
                    let (a, b) = (a.to_string(), b.to_string());
                    a <= b
                }
            };
            Some(if take_a { a } else { b })
        }
    }
}

/// The largest of two bounds, comparing as JSON numbers when possible.
fn merge_max(left: Option<Value>, right: Option<Value>) -> Option<Value> {
    match (left, right) {
        (None, other) | (other, None) => other,
        (Some(a), Some(b)) => {
            let take_a = match (&a, &b) {
                (Value::Number(x), Value::Number(y)) => {
                    x.as_f64().unwrap_or(f64::MIN) >= y.as_f64().unwrap_or(f64::MIN)
                }
                _ => {
                    let (a, b) = (a.to_string(), b.to_string());
                    a >= b
                }
            };
            Some(if take_a { a } else { b })
        }
    }
}

/// The min and max of a column's statistics.
fn bounds(statistics: &Statistics) -> (Option<Value>, Option<Value>) {
    match statistics {
        Statistics::Boolean(values) => (
            values.min_opt().map(|v| Value::Bool(*v)),
            values.max_opt().map(|v| Value::Bool(*v)),
        ),
        Statistics::Int32(values) => (
            values.min_opt().map(|v| json!(v)),
            values.max_opt().map(|v| json!(v)),
        ),
        Statistics::Int64(values) => (
            values.min_opt().map(|v| json!(v)),
            values.max_opt().map(|v| json!(v)),
        ),
        Statistics::Int96(values) => (
            values.min_opt().map(|v| json!(v.to_string())),
            values.max_opt().map(|v| json!(v.to_string())),
        ),
        Statistics::Float(values) => (
            values.min_opt().map(|v| json!(v)),
            values.max_opt().map(|v| json!(v)),
        ),
        Statistics::Double(values) => (
            values.min_opt().map(|v| json!(v)),
            values.max_opt().map(|v| json!(v)),
        ),
        Statistics::ByteArray(values) => (
            values.min_opt().map(|v| bytes_value(v.as_bytes())),
            values.max_opt().map(|v| bytes_value(v.as_bytes())),
        ),
        Statistics::FixedLenByteArray(values) => (
            values.min_opt().map(|v| bytes_value(v.as_bytes())),
            values.max_opt().map(|v| bytes_value(v.as_bytes())),
        ),
    }
}

/// Bytes as text when they are text, as hex when they are not.
fn bytes_value(bytes: &[u8]) -> Value {
    match std::str::from_utf8(bytes) {
        Ok(text) => Value::String(text.to_string()),
        Err(_) => Value::String(bytes.iter().map(|b| format!("{b:02x}")).collect()),
    }
}
