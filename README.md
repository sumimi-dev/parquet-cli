# parquet-cli

A Parquet CLI for AI agents.

It answers the three questions a program has about a Parquet file: **what is in
it**, **how big is it**, and **what does the data look like**. Every command is
non-interactive, and every command has a JSON form, so the caller is usually a
script rather than a person.

## Install

```sh
cargo install parquet-cli
```

The binary is called `parquet`.

## Use

```sh
parquet info events.parquet          # size, rows, row groups, who wrote it
parquet schema events.parquet        # the columns and their types
parquet columns events.parquet       # per-column statistics
parquet columns events.parquet --scan  # ... and the exact distinct counts
parquet head events.parquet -n 5     # the first rows
parquet cat a.parquet b.parquet      # the rows of several files
parquet validate events.parquet      # is the file sound?
parquet to events.parquet --out events.csv --format csv
```

### The JSON form

Every command takes `--json`, and then prints one object on stdout:

```sh
parquet --json info events.parquet
```

```json
{
  "file": "events.parquet",
  "size_bytes": 48852480,
  "rows": 2439233,
  "row_groups": 18,
  "columns": 51,
  "bytes_per_row": 20.03,
  "compressions": ["ZSTD"],
  "encodings": ["DELTA_BINARY_PACKED", "PLAIN", "RLE"]
}
```

`parquet head --format jsonl` keeps the types of the values (numbers stay
numbers), which is what a program wants; `--format csv` and `--format table`
are there for a person.

### Checking a file

`parquet validate` compares the footer with the file's own bytes: the row
counts have to add up, the column chunks have to fit inside the file, and they
must not overlap. It exits with 1 when something is wrong, so it can be used in
a pipeline.

## Where it comes from

The questions it answers are the ones that came up while building Sumimi's cold
layer (Parquet archives of a web analytics database): how much smaller is a
Parquet copy than the DuckDB file, which columns cost the most bytes, and
whether the row groups are the size they should be.

## Release

The version lives in `Cargo.toml`. To cut a release:

```sh
# bump the version, then:
git tag v0.1.0
git push origin v0.1.0
```

GitHub Actions then publishes the crate to crates.io, builds the binaries for
macOS, Linux and Windows, and puts them in a GitHub release.

## License

Apache-2.0. See [LICENSE](LICENSE).
