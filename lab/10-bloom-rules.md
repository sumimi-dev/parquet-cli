# 实验 10 · DuckDB 写 bloom filter 的规矩

量什么：**DuckDB 的 writer 怎么决定写不写 bloom filter**，
以及照它的规矩做，我们能省多少。

答案是从它的源码里读到的（`extension/parquet/parquet_writer.hpp` 的注释）：

    //! After how many distinct values should we abandon dictionary
    //! compression and bloom filters?
    //! Defaults to 1/5th of the row group size if unset

⇒ **一列的不同值超过行组大小的五分之一，就放弃 bloom filter 与字典。**

```bash
# 源码里的那条规矩
tar -xzf libduckdb-sys-*/duckdb.tar.gz duckdb/extension/parquet/include/parquet_writer.hpp
grep -n "distinct values" duckdb/extension/parquet/include/parquet_writer.hpp
```

**用 pqt + Lua 怎么做**：**不必读源码也能量出这件事** ——
把两边各写几份（不同的 `bloom_filter_max_ndv`），看 filter 的个数与字节怎么变。
（`bloom_filter_max_ndv` 是「一列的不同值超过这个数就不写 filter」；
它只改 filter 的大小，**不跳过** —— 跳过的那一条是我们还欠的。）

	pqt script lab/10-bloom-rules.luau

## 量出来的数

条件：真数据 · 行组 120,505 行 · v2 级别 19。

| 写法 | filter 个数 | filter 字节 | 整份文件 |
|---|---:|---:|---:|
| 我们，不写 | 0 | 0 | 55,679,782 |
| 我们，写 | 1,475 | 11,836,137 | 67,526,816 |
| 我们，写 + NDV 上限 | 1,475 | 4,861,264 | 60,547,232 |
| DuckDB，默认 | 598 | 1,812,057 | 57,062,116 |
| DuckDB，`WRITE_BLOOM_FILTER false` | 0 | 0 | 55,245,506 |

⇒ **DuckDB 默认写 bloom filter**（源码里 `enable_bloom_filters = true`）⇒ 拿两边的默认比是
「我们小 2.4%」，**按同样的功能集比是我们大 0.8%** ⇒ 这就是「比大小要对齐功能集」那条。
⇒ `bloom_filter_max_ndv` 能把我们的 filter 缩到 4.86 MB，**但还是一个不落地写** ⇒
还欠照 DuckDB 的规矩**跳过**那些不该写的列（值 6.98 MB 那一格）。
