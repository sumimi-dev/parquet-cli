//! pqt — inspect, measure and convert Parquet files.

use std::io::Write;
use std::path::PathBuf;

use anyhow::Result;
use clap::{Parser, Subcommand};
use serde_json::Value;

use parquet_cli::advise;
use parquet_cli::bench;
use parquet_cli::compare;
use parquet_cli::lookup;
use parquet_cli::meta;
use parquet_cli::output::{write_aligned, write_table, Format, Table};
use parquet_cli::pages;
use parquet_cli::prune;
use parquet_cli::rows::{self, ConvertFormat};

#[derive(Parser, Debug)]
#[command(
    name = "pqt",
    version,
    about = "A Parquet CLI for AI agents",
    long_about = "Inspect, measure and convert Parquet files.\n\n\
Every command is non-interactive, and every command has a JSON form: pass \
--json and the result is one object on stdout, ready to be read by a program."
)]
struct Cli {
    /// Print JSON instead of a human table.
    #[arg(long, global = true)]
    json: bool,

    #[command(subcommand)]
    command: Command,
}

#[derive(Subcommand, Debug)]
enum Command {
    /// Facts about the file: size, rows, row groups, who wrote it.
    Info {
        /// The Parquet file.
        file: PathBuf,
        /// Also say what one lookup reads: the footer plus one row group.
        #[arg(long)]
        lookup_cost: bool,
        /// Also list the row groups, with their sizes.
        #[arg(long)]
        row_groups: bool,
    },

    /// The schema of the file.
    Schema {
        /// The Parquet file.
        file: PathBuf,
    },

    /// Per-column statistics: values, nulls, bounds, bytes.
    Columns {
        /// The Parquet file.
        file: PathBuf,
        /// Read the data too, so the distinct counts are exact.
        #[arg(long)]
        scan: bool,
    },

    /// The first rows of the file.
    Head {
        /// The Parquet file.
        file: PathBuf,
        /// How many rows to print.
        #[arg(short = 'n', long, default_value_t = 10)]
        rows: usize,
        /// How to print them.
        #[arg(long, value_enum, default_value_t = Format::Table)]
        format: Format,
    },

    /// All the rows of one or more files.
    Cat {
        /// The Parquet files.
        files: Vec<PathBuf>,
        /// How to print them.
        #[arg(long, value_enum, default_value_t = Format::Table)]
        format: Format,
    },

    /// Look at the data and say what could be better.
    Advise {
        /// The Parquet file.
        file: PathBuf,
        /// Read the data too, so the advice can use the distinct values.
        #[arg(long)]
        scan: bool,
        /// Rewrite the largest columns with a constant, to see what their
        /// values cost. The number is how many columns.
        #[arg(long, value_name = "N")]
        contrast: Option<usize>,
    },

    /// Write the file again with other settings, and say what it cost.
    Bench {
        /// The Parquet file.
        file: PathBuf,
        /// A setting to change, in DuckDB's spelling: `compression=zstd`,
        /// `compression_level=19`, `row_group_size=1000`, `dictionary=off`,
        /// `write_bloom_filter=on`, `write_page_index=off`. The short form
        /// works too: `zstd:19`, `row-group:1000`.
        #[arg(long = "with", value_name = "SETTING")]
        settings: Vec<String>,
        /// Try one setting at a time, from the file's own settings.
        #[arg(long)]
        sweep: bool,
        /// Keep the rewritten file at this path.
        #[arg(long = "out")]
        keep: Option<PathBuf>,
    },

    /// Write the file again, sorted by a key.
    Sort {
        /// The Parquet file.
        file: PathBuf,
        /// The keys to sort by, in order (`a,b,c`); a leading `-` means
        /// downwards (`a,-b`).
        #[arg(long, value_delimiter = ',')]
        by: Vec<String>,
        /// Where to write it.
        #[arg(long)]
        out: PathBuf,
        /// The settings for the new file, in DuckDB's names.
        #[arg(long = "with", value_name = "SETTING")]
        settings: Vec<String>,
    },

    /// Run the scripts in a directory as tests.
    Test {
        /// The directory of scripts.
        #[arg(default_value = "test")]
        directory: PathBuf,
    },

    /// Run a Luau script, with the tool's API in it.
    Script {
        /// The script to run.
        script: PathBuf,
        /// Arguments for the script (`arg[1]` and onwards).
        #[arg(
            value_name = "ARGS",
            trailing_var_arg = true,
            allow_hyphen_values = true
        )]
        args: Vec<String>,
    },

    /// The pages of a file: where they are, how big they are, what is in them.
    Page {
        /// The Parquet file.
        file: PathBuf,
        /// Only this column.
        #[arg(long)]
        column: Option<String>,
        /// How many bytes of each page's head to show.
        #[arg(long, default_value_t = 16)]
        bytes: usize,
    },

    /// What a reader has to touch to answer a predicate.
    Lookup {
        /// The Parquet file.
        file: PathBuf,
        /// The column the predicate is about.
        #[arg(long)]
        column: String,
        /// The comparison: `==`, `!=`, `<`, `<=`, `>`, `>=`.
        #[arg(long, default_value = ">")]
        op: String,
        /// The value to compare with (a number, or text).
        #[arg(long)]
        value: String,
        /// The columns the reader also wants.
        #[arg(long, value_delimiter = ',')]
        columns: Option<Vec<String>>,
    },

    /// Compare several files with each other.
    Compare {
        /// The Parquet files, or the directories holding them.
        files: Vec<PathBuf>,
    },

    /// Check the file's structure.
    Validate {
        /// The Parquet file.
        file: PathBuf,
    },

    /// Write the file out in another form.
    To {
        /// The Parquet file.
        file: PathBuf,
        /// Where to write it.
        #[arg(long)]
        out: PathBuf,
        /// What to write.
        #[arg(long, value_enum, default_value_t = ConvertFormat::Csv)]
        format: ConvertFormat,
        /// Only these columns, comma separated.
        #[arg(long, value_name = "COLUMNS")]
        columns: Option<String>,
    },
}

fn main() -> Result<()> {
    let cli = Cli::parse();
    let mut out = std::io::stdout().lock();

    match cli.command {
        Command::Info {
            file,
            lookup_cost,
            row_groups,
        } => {
            let facts = meta::facts(&file)?;
            if cli.json {
                writeln!(out, "{}", serde_json::to_string_pretty(&facts)?)?;
            } else {
                print_facts(&mut out, &facts)?;
                if lookup_cost {
                    print_lookup_cost(&mut out, &facts)?;
                }
                if row_groups {
                    print_row_groups(&mut out, &facts)?;
                }
            }
        }
        Command::Schema { file } => {
            let schema = meta::schema(&file)?;
            if cli.json {
                writeln!(out, "{}", serde_json::to_string_pretty(&schema)?)?;
            } else {
                let lines = meta::schema_lines(&file)?;
                let mut table = Table::new(vec!["column".into(), "type".into(), "nullable".into()]);
                for (name, data_type, nullable) in lines {
                    table.push(vec![
                        Value::String(name),
                        Value::String(data_type),
                        Value::Bool(nullable),
                    ]);
                }
                write_aligned(&mut out, &table)?;
            }
        }
        Command::Columns { file, scan } => {
            let columns = meta::columns(&file, scan)?;
            if cli.json {
                writeln!(out, "{}", serde_json::to_string_pretty(&columns)?)?;
            } else {
                let mut table = Table::new(vec![
                    "column".into(),
                    "type".into(),
                    "compression".into(),
                    "values".into(),
                    "nulls".into(),
                    "min".into(),
                    "max".into(),
                    "bytes".into(),
                    "bytes/value".into(),
                ]);
                for column in columns["columns"].as_array().into_iter().flatten() {
                    table.push(vec![
                        column["name"].clone(),
                        column["type"].clone(),
                        column["compression"].clone(),
                        column["num_values"].clone(),
                        column["null_count"].clone(),
                        column["min"].clone(),
                        column["max"].clone(),
                        column["compressed_size"].clone(),
                        column["bytes_per_value"].clone(),
                    ]);
                }
                write_aligned(&mut out, &table)?;
            }
        }
        Command::Head { file, rows, format } => {
            let table = rows::head(&file, rows)?;
            write_table(&mut out, &table, format_for(cli.json, format))?;
        }
        Command::Cat { files, format } => {
            let table = rows::cat(&files)?;
            write_table(&mut out, &table, format_for(cli.json, format))?;
        }
        Command::Advise {
            file,
            scan,
            contrast,
        } => {
            let advice = advise::advise(&file, scan, contrast)?;
            if cli.json {
                writeln!(out, "{}", serde_json::to_string_pretty(&advice.to_json())?)?;
            } else {
                print_advice(&mut out, &advice)?;
            }
        }
        Command::Bench {
            file,
            settings,
            sweep,
            keep,
        } => {
            let mut plan = parquet_cli::plan::Plan::new();
            for option in &settings {
                for (name, value) in parquet_cli::plan::parse_option(option)? {
                    plan.set(&name, &value)?;
                }
            }
            let result = bench::bench(&file, &plan, sweep, keep.as_deref())?;
            if cli.json {
                writeln!(out, "{}", serde_json::to_string_pretty(&result.to_json())?)?;
            } else {
                print_bench(&mut out, &result)?;
            }
        }
        Command::Sort {
            file,
            by,
            out: target,
            settings,
        } => {
            let mut plan = parquet_cli::plan::Plan::new();
            for option in &settings {
                for (name, value) in parquet_cli::plan::parse_option(option)? {
                    plan.set(&name, &value)?;
                }
            }
            let keys = parse_keys(&by);
            let bytes = parquet_cli::sort::sort_file(&file, &keys, &target, &plan)?;
            writeln!(
                out,
                "{} -> {} ({} bytes)",
                file.display(),
                target.display(),
                bytes
            )?;
        }
        Command::Test { directory } => {
            let (passed, failed, failures) = parquet_cli::lua::run_tests(&directory)?;
            for (name, message) in &failures {
                writeln!(out, "FAIL  {name}: {message}")?;
            }
            writeln!(out, "{passed} passed, {failed} failed")?;
            if failed > 0 {
                std::process::exit(1);
            }
        }
        Command::Script { script, args } => {
            parquet_cli::lua::run_file(&script, &args)?;
        }
        Command::Page {
            file,
            column,
            bytes,
        } => {
            let pages = pages::pages(&file, column.as_deref(), bytes)?;
            if cli.json {
                let value = serde_json::json!({
                    "file": file,
                    "pages": pages.iter().map(|page| page.to_json()).collect::<Vec<_>>(),
                });
                writeln!(out, "{}", serde_json::to_string_pretty(&value)?)?;
            } else {
                let mut table = Table::new(vec![
                    "row group".into(),
                    "column".into(),
                    "page".into(),
                    "kind".into(),
                    "offset".into(),
                    "compressed".into(),
                    "uncompressed".into(),
                    "values".into(),
                    "encoding".into(),
                    "compressed head".into(),
                    "plain head".into(),
                ]);
                for page in &pages {
                    table.push(vec![
                        Value::from(page.row_group),
                        Value::String(page.column.clone()),
                        Value::from(page.index),
                        Value::String(page.kind_name().to_string()),
                        Value::from(page.offset),
                        Value::from(page.compressed_bytes),
                        Value::from(page.uncompressed_bytes),
                        match page.values {
                            Some(values) => Value::from(values),
                            None => Value::Null,
                        },
                        match &page.encoding {
                            Some(encoding) => Value::String(encoding.clone()),
                            None => Value::Null,
                        },
                        Value::String(pages::hex(&page.compressed_head)),
                        Value::String(pages::hex(&page.plain_head)),
                    ]);
                }
                write_aligned(&mut out, &table)?;
            }
        }

        Command::Lookup {
            file,
            column,
            op,
            value,
            columns,
        } => {
            let value = parse_value(&value);
            let condition = prune::Condition::Compare {
                column: column.clone(),
                op: op.clone(),
                value,
            };
            let facts = lookup::lookup(&file, &condition, columns.as_deref())?;
            if cli.json {
                writeln!(out, "{}", serde_json::to_string_pretty(&facts.to_json())?)?;
            } else {
                writeln!(
                    out,
                    "读数据之前先付：{} 字节（页脚与页索引）",
                    facts.fixed_bytes
                )?;
                writeln!(
                    out,
                    "行组：{} 个里有 {} 个可能命中 ⇒ 读 {} 字节",
                    facts.row_groups_total, facts.row_groups_read, facts.row_group_bytes
                )?;
                match facts.pages_read {
                    Some(pages) => writeln!(
                        out,
                        "页：{} 个里有 {} 个可能命中 ⇒ 读 {} 字节，{} 行",
                        facts.pages_total.unwrap_or(0),
                        pages,
                        facts.page_bytes,
                        facts.rows_read
                    )?,
                    None => writeln!(out, "页：这个文件没有页索引 ⇒ 只能按行组跳")?,
                }
                writeln!(out, "合计：{} 字节", facts.bytes_read)?;
            }
        }

        Command::Compare { files } => {
            let comparison = compare::compare(&files)?;
            if cli.json {
                writeln!(
                    out,
                    "{}",
                    serde_json::to_string_pretty(&comparison.to_json())?
                )?;
            } else {
                print_comparison(&mut out, &comparison)?;
            }
        }
        Command::Validate { file } => {
            let report = parquet_cli::validate::validate(&file)?;
            if cli.json {
                writeln!(out, "{}", serde_json::to_string_pretty(&report)?)?;
            } else {
                for check in report["checks"].as_array().into_iter().flatten() {
                    let mark = if check["ok"].as_bool().unwrap_or(false) {
                        "ok"
                    } else {
                        "FAIL"
                    };
                    writeln!(
                        out,
                        "{mark:>4}  {:<14} {}",
                        check["name"].as_str().unwrap_or_default(),
                        check["detail"].as_str().unwrap_or_default()
                    )?;
                }
            }
            if !report["ok"].as_bool().unwrap_or(false) {
                std::process::exit(1);
            }
        }
        Command::To {
            file,
            out: target,
            format,
            columns,
        } => {
            let columns: Option<Vec<String>> = columns.map(|names| {
                names
                    .split(',')
                    .map(|name| name.trim().to_string())
                    .filter(|name| !name.is_empty())
                    .collect()
            });
            rows::convert(&file, &target, format, columns.as_deref())?;
            if cli.json {
                writeln!(
                    out,
                    "{}",
                    serde_json::to_string_pretty(&serde_json::json!({
                        "file": file.display().to_string(),
                        "out": target.display().to_string(),
                        "format": format.to_string(),
                    }))?
                )?;
            } else {
                writeln!(out, "{} -> {}", file.display(), target.display())?;
            }
        }
    }
    Ok(())
}

/// Print the bench: what the file weighs, and what it weighs again.
fn print_bench(out: &mut impl Write, result: &bench::Bench) -> Result<()> {
    let mut facts = Table::new(vec!["file".into(), "original_bytes".into()]);
    facts.push(vec![
        Value::String(result.file.clone()),
        Value::from(result.original_bytes),
    ]);
    write_aligned(out, &facts)?;

    for run in &result.runs {
        let difference = run.bytes as i64 - result.original_bytes as i64;
        let share = difference as f64 / result.original_bytes as f64;
        writeln!(out)?;
        writeln!(out, "{}  ({})", run.label, run.settings)?;
        writeln!(out, "  rewritten     {} bytes", run.bytes)?;
        writeln!(
            out,
            "  difference    {difference} bytes ({:+.1}%)",
            share * 100.0
        )?;
    }
    Ok(())
}

/// The keys to sort by: a leading `-` means downwards.
fn parse_keys(keys: &[String]) -> Vec<(String, bool)> {
    keys.iter()
        .map(|key| {
            let key = key.trim();
            match key.strip_prefix('-') {
                Some(name) => (name.to_string(), true),
                None => (key.to_string(), false),
            }
        })
        .collect()
}

/// Print the comparison: the files, then where they disagree.
fn print_comparison(out: &mut impl Write, comparison: &compare::Comparison) -> Result<()> {
    let mut files = Table::new(vec![
        "file".into(),
        "rows".into(),
        "size_bytes".into(),
        "row_groups".into(),
        "columns".into(),
    ]);
    for file in &comparison.files {
        files.push(vec![
            Value::String(file.label.clone()),
            Value::from(file.rows),
            Value::from(file.size_bytes),
            Value::from(file.row_groups),
            Value::from(file.columns.len()),
        ]);
    }
    write_aligned(out, &files)?;

    let bytes = compare::column_bytes(&comparison.files);
    if bytes.len() > 1 || comparison.files.len() > 1 {
        let mut headers = vec!["column".to_string()];
        headers.extend(comparison.files.iter().map(|file| file.label.clone()));
        let mut table = Table::new(headers);
        for (name, sizes) in &bytes {
            let mut row = vec![Value::String(name.clone())];
            row.extend(sizes.iter().map(|size| Value::from(*size)));
            table.push(row);
        }
        write_aligned(out, &table)?;
    }

    if comparison.findings.is_empty() {
        writeln!(out, "\nthe files agree")?;
        return Ok(());
    }
    writeln!(out)?;
    for finding in &comparison.findings {
        let file = match &finding.file {
            Some(file) => format!("{file}: "),
            None => String::new(),
        };
        writeln!(
            out,
            "{:>7}  {:<20} {}{}",
            finding.severity, finding.rule, file, finding.message
        )?;
    }
    Ok(())
}

/// Print the advice: what the file holds, then what could be better.
fn print_advice(out: &mut impl Write, advice: &advise::Advice) -> Result<()> {
    let mut facts = Table::new(vec!["file".into(), "size_bytes".into(), "rows".into()]);
    facts.push(vec![
        Value::String(advice.file.clone()),
        Value::from(advice.size_bytes),
        Value::from(advice.rows),
    ]);
    write_aligned(out, &facts)?;

    let mut columns = Table::new(vec![
        "column".into(),
        "type".into(),
        "bytes".into(),
        "share".into(),
        "distinct".into(),
        "values".into(),
        "shape".into(),
    ]);
    for column in &advice.columns {
        columns.push(vec![
            Value::String(column.name.clone()),
            Value::String(column.data_type.clone()),
            Value::from(column.bytes),
            Value::String(format!("{:.1}%", column.share * 100.0)),
            match column.distinct {
                Some(distinct) => Value::from(distinct),
                None => Value::Null,
            },
            match column.value_bytes {
                Some(bytes) => Value::from(bytes),
                None => Value::Null,
            },
            match column.structure_bytes {
                Some(bytes) => Value::from(bytes),
                None => Value::Null,
            },
        ]);
    }
    write_aligned(out, &columns)?;

    if advice.findings.is_empty() {
        writeln!(out, "\nnothing to complain about")?;
        return Ok(());
    }
    writeln!(out)?;
    for finding in &advice.findings {
        let column = match &finding.column {
            Some(column) => format!("{column}: "),
            None => String::new(),
        };
        writeln!(
            out,
            "{:>7}  {:<20} {}{}",
            finding.severity, finding.rule, column, finding.message
        )?;
    }
    Ok(())
}

/// `--json` wins over the format, so that every command has one JSON form.
fn format_for(json: bool, format: Format) -> Format {
    if json && format == Format::Table {
        Format::Json
    } else {
        format
    }
}

/// Print what one lookup reads: the footer, plus one row group.
fn print_lookup_cost(out: &mut impl Write, facts: &Value) -> Result<()> {
    let groups: Vec<i64> = facts["row_group_bytes"]
        .as_array()
        .map(|values| values.iter().filter_map(|value| value.as_i64()).collect())
        .unwrap_or_default();
    let typical = groups.iter().copied().sum::<i64>() / groups.len().max(1) as i64;
    let largest = groups.iter().copied().max().unwrap_or(0);

    writeln!(out)?;
    writeln!(out, "what one lookup reads:")?;
    writeln!(
        out,
        "  the footer      {} bytes (every reader pays this first)",
        facts["footer_bytes"]
    )?;
    writeln!(
        out,
        "  one row group   {typical} bytes (average), {largest} bytes (largest)"
    )?;
    writeln!(
        out,
        "  ⇒ typical       {} bytes, worst {} bytes",
        facts["lookup_reads_typical"], facts["lookup_reads_worst"]
    )?;
    let rows = &facts["rows_per_group"];
    writeln!(
        out,
        "  rows per group  {} (average), {} to {} ({})",
        rows["average"],
        rows["min"],
        rows["max"],
        if rows["even"] == true {
            "even"
        } else {
            "not even"
        }
    )?;
    Ok(())
}

/// Print the row groups, with their sizes.
fn print_row_groups(out: &mut impl Write, facts: &Value) -> Result<()> {
    let rows: Vec<i64> = facts["row_group_rows"]
        .as_array()
        .map(|values| values.iter().filter_map(|value| value.as_i64()).collect())
        .unwrap_or_default();
    let bytes: Vec<i64> = facts["row_group_bytes"]
        .as_array()
        .map(|values| values.iter().filter_map(|value| value.as_i64()).collect())
        .unwrap_or_default();
    if rows.is_empty() {
        return Ok(());
    }
    let mut table = Table::new(vec!["row_group".into(), "rows".into(), "bytes".into()]);
    for (index, rows) in rows.iter().enumerate() {
        table.push(vec![
            Value::from(index),
            Value::from(*rows),
            Value::from(bytes.get(index).copied().unwrap_or(0)),
        ]);
    }
    writeln!(out)?;
    write_aligned(out, &table)?;
    if rows.len() > 50 {
        writeln!(out, "… {} more row groups", rows.len() - 50)?;
    }
    Ok(())
}

/// Read a value from the command line: a number when it looks like one.
fn parse_value(text: &str) -> serde_json::Value {
    match text.parse::<f64>() {
        Ok(number) => serde_json::json!(number),
        Err(_) => serde_json::Value::String(text.to_string()),
    }
}

/// Print the file's facts as `key: value` lines.
fn print_facts(out: &mut impl Write, facts: &Value) -> Result<()> {
    let mut pairs: Vec<(String, Value)> = Vec::new();
    for key in [
        "file",
        "size_bytes",
        "rows",
        "row_groups",
        "columns",
        "footer_bytes",
        "metadata_bytes",
        "data_bytes",
        "dictionary_bytes",
        "page_index_bytes",
        "bloom_filter_bytes",
        "bloom_filter_count",
        "page_count",
        "format_version",
        "created_by",
        "bytes_per_row",
    ] {
        if let Some(value) = facts.get(key) {
            pairs.push((key.to_string(), value.clone()));
        }
    }
    for key in ["compressions", "encodings"] {
        if let Some(value) = facts.get(key) {
            let list: Vec<String> = value
                .as_array()
                .map(|items| {
                    items
                        .iter()
                        .map(|item| item.as_str().unwrap_or_default().to_string())
                        .collect()
                })
                .unwrap_or_default();
            pairs.push((key.to_string(), Value::String(list.join(", "))));
        }
    }
    let width = pairs.iter().map(|(key, _)| key.len()).max().unwrap_or(0);
    for (key, value) in pairs {
        let text = match value {
            Value::String(s) => s,
            other => other.to_string(),
        };
        writeln!(out, "{key:<width$}  {text}")?;
    }
    Ok(())
}
