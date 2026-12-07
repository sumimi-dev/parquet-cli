--[[
实验 08 · 逐列的账（页数 · bloom filter · 页索引 · 字典页）
===========================================================

量什么：**每一列**在文件里占了哪些东西 —— 数据页 · 字典页 · bloom filter · 页索引 · 页数。
（整份文件的账是实验 01；这一格是把它拆到列上。）

**原来的做法（一个临时 Rust 程序）**：用 arrow-rs 读每个列块的
`bloom_filter_offset` / `bloom_filter_length` / `column_index_length`，
再从页索引里数每一列有多少页。

```rust
// examples/pages.rs —— 逐列的页数与 filter
let metadata = reader.metadata();
for group in 0..metadata.num_row_groups() {
    for column in 0..metadata.row_group(group).num_columns() {
        let chunk = &metadata.row_group(group).columns()[column];
        if let (Some(offset), Some(length)) =
            (chunk.bloom_filter_offset(), chunk.bloom_filter_length())
        {
            blooms += 1;
            bloom_bytes += length as i64;
        }
        if let Some(length) = chunk.column_index_length() {
            indexed += 1;
            index_bytes += length as i64;
        }
    }
}
```

**用 pqt + Lua 怎么做**：同样的那几项，**pqt 已经报得出**了
（`pqt.columns` 每列的 `dictionary_bytes` · `data_bytes` · `bloom_filter_bytes` ·
`page_count`；`pqt.info` 是整份的）⇒ 那个临时 Rust 程序不必再写。

	pqt script lab/08-page-bloom-index.luau
]]

local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local directory = (os.getenv("TMPDIR") or "/tmp") .. "/pqt-lab"
os.mkdir(directory)

local f = loadstring(io.read(here .. "/../test/fixture.luau"), here .. "/../test/fixture.luau")()
local rows = f.rows("sorted")

local path = directory .. "/per-column.parquet"
pqt.write(path, rows, {
	compression = "zstd",
	row_group_size = f.params.row_group_size,
	write_bloom_filter = "on",
})

local facts = pqt.info(path)
print(string.format("%s（%d 字节 · %d 行组 · %d 列）", path, facts.size_bytes,
	facts.row_groups, facts.columns))
print("")
print(string.format("%-14s %10s %10s %10s %8s %8s", "column", "整列", "数据页", "字典页",
	"filter", "页数"))
for _, column in pqt.columns(path).columns do
	print(string.format("%-14s %10d %10d %10d %8d %8d", column.name, column.bytes,
		column.data_bytes, column.dictionary_bytes, column.bloom_filter_bytes,
		column.page_count))
end
print("")
print(string.format("整份：bloom filter %d 个共 %d 字节 · 页索引 %d 字节 · 页脚 %d 字节",
	facts.bloom_filter_count, facts.bloom_filter_bytes, facts.page_index_bytes,
	facts.metadata_bytes))
print("（页数要文件写了页索引才数得出来 —— 读页索引用 PageIndexPolicy::Optional，")
print("  arrow-rs 的默认是 Skip，不读。）")
