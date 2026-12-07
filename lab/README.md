# lab · 实验台里的实验

**这里放的是「量一件事」的程序，不是工具的功能。** 每个脚本量一格，跑完打印一行数。
它们用同一套参数（`test/params.json`）与同一套行（`test/fixture.luau` 造），
**每���只动一个变量** —— 与 `test/` 那套测试是同一个纪律，区别是：
`test/` 断言结论，`lab/` 量并打印。

跑：

```sh
pqt script lab/01-metadata-cost.luau     # 元数据的账
pqt script lab/02-column-diff.luau       # 逐列对账（要本机有 dudb）
pqt script lab/03-level-curve.luau       # 压缩级别的曲线（要 dudb）
pqt script lab/04-shapes.luau            # 形状与编码（要 dudb）
```

## 一 · 2026-12-07 那一轮的实验，都在这儿了

那一轮为了回答「能不能比 DuckDB 写得小」，在外面（Python + pyarrow + 一个临时 Rust 程序）
做了十个实验。**抽出来之后，八个能落在 pqt 或 pqt+Lua 里**：

| # | 实验 | 原来是怎么办的 | 现在 |
|---|---|---|---|
| 1 | **一个文件的钱花在哪**（数据页 · 字典页 · 页索引 · bloom filter · 页脚） | Python 加 pyarrow：按文件的字节布局自己切一遍 | **pqt 自带** —— `pqt info` 现在报 `data_bytes` · `dictionary_bytes` · `page_index_bytes` · `bloom_filter_bytes` · `page_count` ⇒ `lab/01-metadata-cost.luau` |
| 2 | **两个文件逐列比字节** | Python 加 pyarrow：读两边的列统计，按列名对齐再相减 | **`lab/02-column-diff.luau`**（`pqt.columns` 两边各读一遍） |
| 3 | **压缩级别的曲线**（两个 writer，同一个级别） | Python 调两个命令行 | **`lab/03-level-curve.luau`**（`pqt.bench` 写我们的，`os.execute` 叫 `dudb` 写 DuckDB 的） |
| 4 | **形状 × 编码**（v1 · v2 · v2+delta · DuckDB v2） | Python 造几种形状的 CSV，再让两边各写一遍 | **`lab/04-shapes.luau`**（造行是 Lua 的事） |
| 5 | **版本 × 编码 × bloom filter 的矩阵** | Python 循环 | **能** —— 与 3、4 同一个骨架，把格子列出来即可（还没落成脚本） |
| 6 | **把数据页原样解出来看字节** | Python：读页字节 + 外部 `zstd` 解压 | **不能**（见下） |
| 7 | **从字节猜 thrift**（认出那个 BloomFilterHeader） | Python 手工解 thrift | **不必** —— arrow-rs 直接说得清 bloom filter 有多大 ⇒ 已被 #1 取代 |
| 8 | **页数 / bloom filter / 页索引的逐列账** | 临时写的 Rust 程序 | **pqt 自带** —— 同 #1 的那几项 ⇒ 那个程序删掉了 |
| 9 | **验数**（两边的 `sum(hash(列))` 一致） | SQL | **不是 pqt 的活** —— 那是 SQL 的活，归 dudb |
| 10 | **读 DuckDB 的源码找它的规矩** | 读源码 | 不是实验（那条规矩已经写进 `skill/SKILL.md`） |

**两个不能的**：

- **#6「把数据页原样解出来」** —— 要两样东西：读某一页的**原始字节**，与**解 zstd**。
  Luau 两样都没有（标准库没有 zstd，pqt 也没有「读一页的字节」这件事）。
  ⇒ 要 pqt 补一个能力：**`pqt page <文件> [--列 X]`** —— 每一页的偏移、压缩前后的大小、
  头几个字节的十六进制。没有它，「两个 writer 的字节到底差在哪」只能在工具外面做
  （那一轮就是这么做的：解出两边的页字节，发现**同一个压缩级别上两个 writer 压得不一样**）。
- **#7** 已经不需要了（#1 取代了它）。

## 二 · 这一轮 pqt 自己长出来的能力

为了让上面的实验不必去外面做，`pqt info` 与 `pqt columns` 现在多报几项：

```
$ pqt info file.parquet
size_bytes          57062116
footer_bytes        1948064      ← 数据之后、读者先付的那一截
metadata_bytes        136003      ← 页脚自己的 thrift
data_bytes          46861088      ← 数据页
dictionary_bytes     8252964      ← 字典页
page_index_bytes          0      ← 页索引（DuckDB 不写）
bloom_filter_bytes  1812057      ← bloom filter（DuckDB 默认写）
page_count                0      ← 页数（只有文件写了页索引才数得出来）
```

（上面这几行就是 DuckDB 写的那份文件：**那 1.81 MB 是 bloom filter** ——
以前要靠 Python 猜 thrift 才看得出来，现在 pqt 直接说。）

读页索引要 `PageIndexPolicy::Optional`（arrow-rs 默认是 `Skip`，不读）——
改了之后 `page_count` 才有数。

## 三 · 纪律

- **比 writer 必须对齐行组大小**（不对齐 ⇒ 字典页重复的次数不同 ⇒ 假的「差 35%」）。
- **比大小还要对齐功能集**：bloom filter · 页索引 · 压缩级别 · 字典。
  DuckDB 默认写 bloom filter（源码里 `enable_bloom_filters = true`），我们默认不写
  ⇒ 拿两边的默认比是「我们小 2.4%」，按同样的功能集比是**我们大 0.8%**。
- **每一格只动一个变量**；数字之间要能比。
