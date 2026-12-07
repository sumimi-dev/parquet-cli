//! The pages of a file: where they are, how big they are, what is in them.
//!
//! A parquet file is a stack of pages: a dictionary page, then data pages, one
//! after another, each with a small thrift header in front of it. The footer
//! says where the chunks are, but not where the pages inside them are — that
//! is in the page headers, and the page index (when a file has one).
//!
//! arrow-rs keeps its thrift types to itself, so the header is read here: a
//! small reader for the thrift compact protocol, enough for a page header.

use std::path::Path;

use anyhow::{anyhow, Context, Result};
use parquet::data_type::Int96;
use parquet::file::metadata::ParquetMetaData;
use parquet::file::reader::{FileReader, SerializedFileReader};
use serde_json::{json, Value};

/// What a page holds.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    /// A data page (v1 or v2).
    Data,
    /// A dictionary page.
    Dictionary,
    /// An index page.
    Index,
}

impl Kind {
    /// The name of the kind.
    pub fn name(self) -> &'static str {
        match self {
            Kind::Data => "data",
            Kind::Dictionary => "dictionary",
            Kind::Index => "index",
        }
    }
}

/// One page, as far as the tool cares.
#[derive(Clone, Debug)]
pub struct PageFacts {
    /// Which row group it is in.
    pub row_group: usize,
    /// Which column it belongs to.
    pub column: String,
    /// Which page it is in that column chunk.
    pub index: usize,
    /// What it holds.
    pub kind: Kind,
    /// Where it starts in the file.
    pub offset: u64,
    /// How many bytes its header takes.
    pub header_bytes: u64,
    /// How many bytes its payload takes (compressed).
    pub compressed_bytes: u64,
    /// How many bytes its payload takes (before compression).
    pub uncompressed_bytes: u64,
    /// How many values it holds.
    pub values: Option<u64>,
    /// The encoding its values use.
    pub encoding: Option<String>,
    /// The smallest value in the page (when the file's column index says).
    pub min: Option<Value>,
    /// The largest value in the page (when the file's column index says).
    pub max: Option<Value>,
    /// The first bytes of the compressed payload.
    pub compressed_head: Vec<u8>,
    /// The first bytes of the payload, after decompression.
    pub plain_head: Vec<u8>,
}

impl PageFacts {
    /// What the page holds, as a word.
    pub fn kind_name(&self) -> &'static str {
        self.kind.name()
    }

    /// The facts, as JSON.
    pub fn to_json(&self) -> Value {
        json!({
            "row_group": self.row_group,
            "column": self.column,
            "page": self.index,
            "kind": self.kind.name(),
            "offset": self.offset,
            "header_bytes": self.header_bytes,
            "compressed_bytes": self.compressed_bytes,
            "uncompressed_bytes": self.uncompressed_bytes,
            "values": self.values,
            "encoding": self.encoding,
            "min": self.min.clone().unwrap_or(Value::Null),
            "max": self.max.clone().unwrap_or(Value::Null),
            "compressed_head": hex(&self.compressed_head),
            "plain_head": hex(&self.plain_head),
        })
    }
}

/// The bytes, as hexadecimal.
pub fn hex(bytes: &[u8]) -> String {
    bytes
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect::<Vec<_>>()
        .join(" ")
}

/// The pages of a file.
///
/// `column` picks one column (by its path); `bytes` is how many bytes of each
/// page's head to keep.
pub fn pages(path: &Path, column: Option<&str>, bytes: usize) -> Result<Vec<PageFacts>> {
    pages_of(&crate::meta::Source::Path(path), column, bytes)
}

/// The same, for a file that is not on disk.
pub fn pages_of(
    source: &crate::meta::Source,
    column: Option<&str>,
    bytes: usize,
) -> Result<Vec<PageFacts>> {
    let metadata = source.open()?;
    let mut file = source.reader()?;

    let mut facts = Vec::new();
    for (group_index, group) in metadata.row_groups().iter().enumerate() {
        for (position, chunk) in group.columns().iter().enumerate() {
            let name = chunk.column_path().string();
            if let Some(wanted) = column {
                if name != wanted {
                    continue;
                }
            }
            // The chunk starts at its dictionary page, when it has one.
            let mut offset = chunk.data_page_offset();
            if let Some(dictionary) = chunk.dictionary_page_offset() {
                if dictionary < offset {
                    offset = dictionary;
                }
            }
            // The chunk's bytes: the compressed size covers the dictionary
            // page too, so it counts from where the chunk starts.
            let chunk_end = offset + chunk.compressed_size();

            // The decompressed pages, in the same order (arrow-rs reads them
            // and knows how every codec is packed).
            //
            // **The wasm build has no codec for some formats** ⇒ then there
            // are no decompressed bytes, but the compressed ones are still
            // there ⇒ the command still answers.
            let plain = plain_pages(source, group_index, position).unwrap_or_default();

            // What the column index says about each page's values — that is
            // what a reader uses to skip a page.
            let bounds = page_bounds(&metadata, group_index, position);

            let mut index = 0usize;
            while offset < chunk_end {
                let header = read_page_header(&mut file, offset as u64)?;
                let payload_at = offset + header.length as i64;
                let mut head = vec![0u8; bytes];
                let read = file.read_at(payload_at as u64, &mut head)?;
                head.truncate(read);

                let plain_head = plain
                    .get(index)
                    .map(|page| page[..bytes.min(page.len())].to_vec())
                    .unwrap_or_default();

                facts.push(PageFacts {
                    row_group: group_index,
                    column: name.clone(),
                    index,
                    kind: header.kind,
                    offset: offset as u64,
                    header_bytes: header.length as u64,
                    compressed_bytes: header.compressed as u64,
                    uncompressed_bytes: header.uncompressed as u64,
                    values: header.values.map(|values| values as u64),
                    encoding: header.encoding.clone(),
                    min: bounds.0.get(index).cloned().flatten(),
                    max: bounds.1.get(index).cloned().flatten(),
                    compressed_head: head,
                    plain_head,
                });

                offset = payload_at + header.compressed as i64;
                index += 1;
                if header.compressed == 0 && header.uncompressed == 0 {
                    break;
                }
            }
        }
    }
    Ok(facts)
}

/// The smallest and the largest value of every page of one column chunk.
///
/// This is the column index: what a reader looks at to decide whether it has
/// to read a page at all.
pub fn page_bounds(
    metadata: &ParquetMetaData,
    group: usize,
    column: usize,
) -> (Vec<Option<Value>>, Vec<Option<Value>>) {
    let page_index = metadata.page_index_for_row_group(group);
    let Some(index) = page_index.column_index(column) else {
        return (Vec::new(), Vec::new());
    };
    use parquet::file::page_index::column_index::ColumnIndexMetaData;
    macro_rules! bounds {
        ($index:expr, $to_value:expr) => {{
            let to_value = $to_value;
            let mins: Vec<Option<Value>> = $index
                .min_values_iter()
                .map(|value| value.map(|value| to_value(value)))
                .collect();
            let maxs: Vec<Option<Value>> = $index
                .max_values_iter()
                .map(|value| value.map(|value| to_value(value)))
                .collect();
            (mins, maxs)
        }};
    }
    match index {
        ColumnIndexMetaData::BOOLEAN(index) => bounds!(index, |value: &bool| json!(value)),
        ColumnIndexMetaData::INT32(index) => bounds!(index, |value: &i32| json!(value)),
        ColumnIndexMetaData::INT64(index) => bounds!(index, |value: &i64| json!(value)),
        ColumnIndexMetaData::INT96(index) => {
            bounds!(index, |value: &Int96| { json!(format!("{:?}", value)) })
        }
        ColumnIndexMetaData::FLOAT(index) => bounds!(index, |value: &f32| json!(value)),
        ColumnIndexMetaData::DOUBLE(index) => bounds!(index, |value: &f64| json!(value)),
        ColumnIndexMetaData::BYTE_ARRAY(index) => {
            bounds!(index, |value: &[u8]| json!(hex(value)))
        }
        ColumnIndexMetaData::FIXED_LEN_BYTE_ARRAY(index) => {
            bounds!(index, |value: &[u8]| json!(hex(value)))
        }
    }
}

/// The decompressed payload of every page of one column chunk.
fn plain_pages(source: &crate::meta::Source, group: usize, column: usize) -> Result<Vec<Vec<u8>>> {
    let reader = SerializedFileReader::new(source.reader()?).context("read the file")?;
    let row_group = reader
        .get_row_group(group)
        .with_context(|| format!("row group {group}"))?;
    let mut pages = Vec::new();
    let mut page_reader = row_group
        .get_column_page_reader(column)
        .with_context(|| format!("column {column}"))?;
    while let Some(page) = page_reader.get_next_page()? {
        let buffer = match page {
            parquet::column::page::Page::DataPage { buf, .. } => buf,
            parquet::column::page::Page::DataPageV2 { buf, .. } => buf,
            parquet::column::page::Page::DictionaryPage { buf, .. } => buf,
        };
        pages.push(buffer.to_vec());
    }
    Ok(pages)
}

/// A page header, read from the file.
struct Header {
    kind: Kind,
    compressed: u32,
    uncompressed: u32,
    values: Option<u32>,
    encoding: Option<String>,
    length: usize,
}

/// Read the page header at that offset.
fn read_page_header(file: &mut crate::meta::Reader, offset: u64) -> Result<Header> {
    let mut buffer = vec![0u8; 4096];
    let read = file.read_at(offset, &mut buffer)?;
    buffer.truncate(read);
    let mut thrift = Thrift::new(&buffer);
    let header = thrift.page_header()?;
    Ok(header)
}

/// The thrift compact protocol, as much of it as a page header needs.
struct Thrift<'a> {
    bytes: &'a [u8],
    at: usize,
}

impl<'a> Thrift<'a> {
    fn new(bytes: &'a [u8]) -> Self {
        Thrift { bytes, at: 0 }
    }

    fn byte(&mut self) -> Result<u8> {
        let byte = *self
            .bytes
            .get(self.at)
            .ok_or_else(|| anyhow!("the page header ends in the middle"))?;
        self.at += 1;
        Ok(byte)
    }

    fn varint(&mut self) -> Result<u64> {
        let mut value = 0u64;
        let mut shift = 0;
        loop {
            let byte = self.byte()?;
            value |= u64::from(byte & 0x7f) << shift;
            if byte & 0x80 == 0 {
                return Ok(value);
            }
            shift += 7;
            if shift > 63 {
                return Err(anyhow!("the varint is too long"));
            }
        }
    }

    /// A zigzag varint: the sign is in the lowest bit.
    fn zigzag(&mut self) -> Result<i64> {
        let value = self.varint()?;
        Ok(((value >> 1) as i64) ^ -((value & 1) as i64))
    }

    fn binary(&mut self) -> Result<&'a [u8]> {
        let length = self.varint()? as usize;
        let end = self
            .at
            .checked_add(length)
            .ok_or_else(|| anyhow!("the binary is too long"))?;
        if end > self.bytes.len() {
            return Err(anyhow!("the binary runs past the end"));
        }
        let slice = &self.bytes[self.at..end];
        self.at = end;
        Ok(slice)
    }

    /// A list: how many items, and what they are.
    fn list(&mut self) -> Result<(usize, u8)> {
        let header = self.byte()?;
        let element = header & 0x0f;
        let mut size = (header >> 4) as usize;
        if size == 15 {
            size = self.varint()? as usize;
        }
        Ok((size, element))
    }

    /// A field header: its type, and how much the field id moves.
    fn field(&mut self) -> Result<(u8, i16)> {
        let header = self.byte()?;
        let kind = header & 0x0f;
        let delta = (header >> 4) as i16;
        if kind == 0 {
            return Ok((0, 0));
        }
        Ok((kind, delta))
    }

    /// Skip a value of that type.
    fn skip(&mut self, kind: u8) -> Result<()> {
        match kind {
            1 | 2 => {} // a boolean
            3 => {
                self.byte()?;
            } // a byte
            4..=6 => {
                self.varint()?;
            } // i16, i32, i64
            7 => {
                self.at += 8; // a double
                if self.at > self.bytes.len() {
                    return Err(anyhow!("the page header ends in the middle"));
                }
            }
            8 => {
                self.binary()?;
            } // a binary
            9 | 10 => {
                let (size, element) = self.list()?;
                for _ in 0..size {
                    self.skip(element)?;
                }
            }
            12 => {
                // a struct: fields until the stop byte
                loop {
                    let (kind, _) = self.field()?;
                    if kind == 0 {
                        return Ok(());
                    }
                    self.skip(kind)?;
                }
            }
            _ => return Err(anyhow!("unknown thrift type {kind}")),
        }
        Ok(())
    }

    /// Read a page header.
    fn page_header(&mut self) -> Result<Header> {
        let mut kind = Kind::Data;
        let mut compressed = 0u32;
        let mut uncompressed = 0u32;
        let mut values = None;
        let mut encoding = None;
        let mut field_id = 0i16;

        loop {
            let (field_kind, delta) = self.field()?;
            if field_kind == 0 {
                break;
            }
            field_id += delta;
            match field_id {
                1 => {
                    // The page type: 0 data, 1 index, 2 dictionary, 3 data v2.
                    let value = self.zigzag()?;
                    kind = match value {
                        0 | 3 => Kind::Data,
                        1 => Kind::Index,
                        2 => Kind::Dictionary,
                        other => return Err(anyhow!("unknown page type {other}")),
                    };
                }
                2 => uncompressed = self.zigzag()? as u32,
                3 => compressed = self.zigzag()? as u32,
                5 => {
                    // The data page header: values, encoding, the levels.
                    let page = self.data_page_header()?;
                    values = page.0;
                    encoding = page.1;
                }
                7 => {
                    // The dictionary page header: values, encoding.
                    let page = self.dictionary_page_header()?;
                    values = page.0;
                    encoding = page.1;
                }
                8 => {
                    // The data page header v2: values, encoding, the levels.
                    let page = self.data_page_header_v2()?;
                    values = page.0;
                    encoding = page.1;
                }
                _ => self.skip(field_kind)?,
            }
        }
        Ok(Header {
            kind,
            compressed,
            uncompressed,
            values,
            encoding,
            length: self.at,
        })
    }

    /// The data page header (v1): the values, the encoding, the two levels.
    fn data_page_header(&mut self) -> Result<(Option<u32>, Option<String>)> {
        let mut values = None;
        let mut encoding = None;
        let mut field_id = 0i16;
        loop {
            let (kind, delta) = self.field()?;
            if kind == 0 {
                break;
            }
            field_id += delta;
            match field_id {
                1 => values = Some(self.zigzag()? as u32),
                2 => encoding = Some(encoding_name(self.zigzag()?)),
                _ => self.skip(kind)?,
            }
        }
        Ok((values, encoding))
    }

    /// The data page header (v2): the same, plus the nulls and the rows.
    fn data_page_header_v2(&mut self) -> Result<(Option<u32>, Option<String>)> {
        let mut values = None;
        let mut encoding = None;
        let mut field_id = 0i16;
        loop {
            let (kind, delta) = self.field()?;
            if kind == 0 {
                break;
            }
            field_id += delta;
            match field_id {
                1 => values = Some(self.zigzag()? as u32),
                4 => encoding = Some(encoding_name(self.zigzag()?)),
                _ => self.skip(kind)?,
            }
        }
        Ok((values, encoding))
    }

    /// The dictionary page header: the values, the encoding.
    fn dictionary_page_header(&mut self) -> Result<(Option<u32>, Option<String>)> {
        let mut values = None;
        let mut encoding = None;
        let mut field_id = 0i16;
        loop {
            let (kind, delta) = self.field()?;
            if kind == 0 {
                break;
            }
            field_id += delta;
            match field_id {
                1 => values = Some(self.zigzag()? as u32),
                2 => encoding = Some(encoding_name(self.zigzag()?)),
                _ => self.skip(kind)?,
            }
        }
        Ok((values, encoding))
    }
}

/// The name of an encoding, the way the specification spells it.
fn encoding_name(value: i64) -> String {
    match value {
        0 => "PLAIN",
        2 => "PLAIN_DICTIONARY",
        3 => "RLE",
        4 => "BIT_PACKED",
        5 => "DELTA_BINARY_PACKED",
        6 => "DELTA_LENGTH_BYTE_ARRAY",
        7 => "DELTA_BYTE_ARRAY",
        8 => "RLE_DICTIONARY",
        9 => "BYTE_STREAM_SPLIT",
        other => return format!("ENCODING_{other}"),
    }
    .to_string()
}
