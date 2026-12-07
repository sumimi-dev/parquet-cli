# 实验 08 · 逐列的账（页数 · bloom filter · 页索引 · 字典页）

量什么：**每一列**在文件里占了哪些东西 —— 数据页 · 字典页 · bloom filter · 页索引 · 页数。
（整份文件的账是实验 01；这一格是把它拆到列上。）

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

## 量出来的数

条件：真数据 · 2,892,125 行 · 30 列 · 行组 120,505 行。

| | 数量 | 字节 |
|---|---:|---:|
| bloom filter（我们） | 1,475 个 | 11,836,137 |
| bloom filter（DuckDB） | 598 个 | 1,812,057 |
| 页索引（我们） | —— | 122,499 |
| 页索引（DuckDB） | 0 个 | 0 |

⇒ **单个 filter 两边一样大（32,785 字节）** ⇒ 差的是**写多少个**。
⇒ DuckDB 的规矩（源码注释）：**一列的不同值超过行组大小的五分之一，就放弃 filter 与字典**。
