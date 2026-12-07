//! What a reader has to touch to answer a predicate.
//!
//! `pqt prune` says what the file *says*: how many row groups its statistics
//! let a reader skip. This is the other number — **how many bytes a reader
//! has to fetch**: the metadata it must read before it can decide anything,
//! plus the data of the row groups (or pages) that could hold a match.
//!
//! The two numbers are different questions, and the gap between them is
//! where the interesting things are: a file can skip a lot and still be
//! expensive to read, or be cheap to read and unable to skip anything.

use std::path::Path;

use anyhow::Result;
use serde_json::{json, Value};

use crate::prune::Condition;

/// The bill for one lookup.
#[derive(Clone, Debug)]
pub struct LookupFacts {
    /// The bytes a reader pays before it can decide anything: the footer and
    /// the page index.
    pub fixed_bytes: i64,
    /// The bytes of the bloom filters — a reader may fetch them to skip more.
    pub bloom_filter_bytes: i64,
    /// How many row groups the file has.
    pub row_groups_total: usize,
    /// How many of them could hold a matching row.
    pub row_groups_read: usize,
    /// The bytes of those row groups (the columns that are read).
    pub row_group_bytes: i64,
    /// How many pages there are (when the file has a column index).
    pub pages_total: Option<usize>,
    /// How many of them could hold a matching value.
    pub pages_read: Option<usize>,
    /// The bytes of those pages.
    pub page_bytes: i64,
    /// How many rows those pages hold.
    pub rows_read: i64,
    /// The whole bill: the fixed cost plus the data.
    pub bytes_read: i64,
}

impl LookupFacts {
    /// The facts, as JSON.
    pub fn to_json(&self) -> Value {
        json!({
            "fixed_bytes": self.fixed_bytes,
            "bloom_filter_bytes": self.bloom_filter_bytes,
            "row_groups_total": self.row_groups_total,
            "row_groups_read": self.row_groups_read,
            "row_group_bytes": self.row_group_bytes,
            "pages_total": self.pages_total,
            "pages_read": self.pages_read,
            "page_bytes": self.page_bytes,
            "rows_read": self.rows_read,
            "bytes_read": self.bytes_read,
        })
    }
}

/// The bill for one lookup.
///
/// `columns` are the columns the reader wants (besides the ones the
/// condition names). When it is empty, only the condition's columns count.
pub fn lookup(
    path: &Path,
    condition: &Condition,
    columns: Option<&[String]>,
) -> Result<LookupFacts> {
    lookup_of(&crate::meta::Source::Path(path), condition, columns)
}

/// The same, for a file that is not on disk.
pub fn lookup_of(
    source: &crate::meta::Source,
    condition: &Condition,
    columns: Option<&[String]>,
) -> Result<LookupFacts> {
    let metadata = source.open()?;
    let facts = crate::meta::file_facts_of(source)?;
    let column_facts = crate::meta::column_facts_of(source, false)?;

    // The columns a reader has to fetch: the ones the condition names, plus
    // the ones that were asked for.
    let mut wanted: Vec<String> = condition.columns();
    if let Some(columns) = columns {
        for column in columns {
            if !wanted.iter().any(|name| name == column) {
                wanted.push(column.clone());
            }
        }
    }
    let named = condition.columns();

    let mut row_groups_read = 0usize;
    let mut row_group_bytes = 0i64;
    let mut pages_read = 0usize;
    let mut pages_total = 0usize;
    let mut has_pages = false;
    let mut page_bytes = 0i64;
    let mut rows_read = 0i64;

    for (group_index, group) in metadata.row_groups().iter().enumerate() {
        // The row group's own bounds: could a match be in here?
        let mut may_hold = false;
        for name in &named {
            let Some(column) = column_facts.iter().find(|column| &column.name == name) else {
                continue;
            };
            let (min, max) = match column.row_groups.get(group_index) {
                Some(group) => (group.min.as_ref(), group.max.as_ref()),
                None => (None, None),
            };
            if condition.may_match_range(min, max) {
                may_hold = true;
            }
        }
        if !may_hold {
            continue;
        }

        // The bytes of the columns that are read, in this row group.
        for chunk in group.columns() {
            let name = chunk.column_path().string();
            if wanted.contains(&name) {
                row_group_bytes += chunk.compressed_size();
            }
        }
        row_groups_read += 1;

        // The finer layer: the pages of this row group that could hold a
        // match (the column index has the range of every page).
        let page_index = metadata.page_index_for_row_group(group_index);
        for (position, chunk) in group.columns().iter().enumerate() {
            let name = chunk.column_path().string();
            if !named.contains(&name) {
                continue;
            }
            let Some(locations) = page_index.offset_index(position) else {
                continue;
            };
            let (mins, maxs) = crate::pages::page_bounds(&metadata, group_index, position);
            let locations = locations.page_locations();
            has_pages = true;
            pages_total += locations.len();
            for (number, location) in locations.iter().enumerate() {
                let min = mins.get(number).cloned().flatten();
                let max = maxs.get(number).cloned().flatten();
                if !condition.may_match_range(min.as_ref(), max.as_ref()) {
                    continue;
                }
                pages_read += 1;
                page_bytes += location.compressed_page_size as i64;
                // The rows of a page: from where it starts to where the next
                // one starts. The last page of the row group runs to its end.
                let rows = locations
                    .get(number + 1)
                    .map(|next| next.first_row_index - location.first_row_index)
                    .unwrap_or_else(|| group.num_rows() - location.first_row_index);
                rows_read += rows;
            }
            let _ = chunk;
        }
    }

    // The bytes a reader pays before it can decide anything: the footer it
    // reads to get the statistics, and the page index it reads to get the
    // per-page bounds.
    let fixed_bytes = facts.metadata_bytes + facts.page_index_bytes;
    Ok(LookupFacts {
        fixed_bytes,
        bloom_filter_bytes: facts.bloom_filter_bytes,
        row_groups_total: metadata.row_groups().len(),
        row_groups_read,
        row_group_bytes,
        pages_total: if has_pages { Some(pages_total) } else { None },
        pages_read: if has_pages { Some(pages_read) } else { None },
        page_bytes,
        rows_read,
        bytes_read: fixed_bytes + row_group_bytes,
    })
}
