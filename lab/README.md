# lab · 实验台里的实验

**这里放的是「量一件事」的程序，不是工具的功能。** 每个脚本量一格，跑完打印一行数。
它们用同一套参数（`test/params.json`）与同一套行（`test/fixture.luau` 造），
**每一格只动一个变量** —— 与 `test/` 那套测试是同一个纪律，区别是：
`test/` 断言结论，`lab/` 量并打印。

跑：

```sh
pqt script lab/01-metadata-cost.luau     # 元数据的账
pqt script lab/02-column-diff.luau       # 逐列对账（要本机有 dudb）
pqt script lab/03-level-curve.luau       # 压缩级别的曲线（要 dudb）
pqt script lab/04-shapes.luau            # 形状与编码（要 dudb）
pqt script lab/05-matrix.luau            # 版本 × 编码 × 页行数 × bloom filter
pqt script lab/06-page-bytes.luau        # 页的大小（要「读一页的字节」那个能力）
pqt script lab/07-thrift-sniff.luau      # 数据与页脚之间那一段是什么
pqt script lab/08-page-bloom-index.luau  # 逐列的页数 · filter · 页索引
pqt script lab/09-verify.luau            # 验数：两个 writer 的值一样吗
pqt script lab/10-bloom-rules.luau       # DuckDB 写 bloom filter 的规矩
```

## 一 · 十格实验，每格两种做法

这十格是 2026-12-07 为了回答「能不能比 DuckDB 写得小」而做的。
**每一格的文件里都有两段代码**：**原来的做法（Python / Rust）** 与
**用 pqt + Lua 怎么做**（下面那一段就是能跑的）。

| # | 那一格量什么 | 原来的做法 | 现在 |
|---|---|---|---|
| 01 | **元数据的账**：数据页 · 字典页 · 页索引 · bloom filter · 页脚 | Python 加 pyarrow：按文件的字节布局自己切 | **pqt 自带**（`pqt info` 的那几项） |
| 02 | **逐列对账**：同一批行，两个 writer 各写一份，一列一列比 | Python 加 pyarrow：读两边的列统计再相减 | `pqt.columns` 两边各读一遍 |
| 03 | **压缩级别的曲线**：同一个级别上，两个 writer 压得一样吗 | Python 调两个命令行 | `pqt.bench` 加 `os.execute` 叫 `dudb` |
| 04 | **形状与编码**：同样的字节，摆法不同差多少 | Python 造几种形状的 CSV | 造行是 Lua 的事（`pqt.write` 直接吃表） |
| 05 | **矩阵**：版本 × 编码 × 页行数 × bloom filter | Python 循环 | 同一格一格写，一格只动一两个旋钮 |
| 06 | **页的字节**：两边的数据页是不是一样的东西 | Python 读页字节 + 外部 `zstd` 解压 | **今天还做不了**（见下） |
| 07 | **那一段是什么**：数据与页脚之间的字节 | Python 猜 thrift（认出 BloomFilterHeader） | **不必猜**：`pqt info` 直接说 |
| 08 | **逐列的账**：页数 · filter · 页索引 · 字典页 | 一个临时 Rust 程序 | **pqt 自带**（`pqt columns` 的那几项） |
| 09 | **验数**：更小的那一份是不是同一批数据 | SQL：`sum(hash(列))` | 逐行逐列比（`pqt.rows` 两边对着走） |
| 10 | **DuckDB 写 bloom filter 的规矩** | 读它的源码 + 在外面量 | 量得出来：filter 的个数与字节随设定怎么变 |

**十格里八个已经落在 pqt 或 pqt+Lua 里**（01–05、07–10）；
**只有 06 还差一个能力**。

## 二 · 唯一还缺的能力：`pqt page`

**06「把数据页原样解出来看字节」** 要两样东西：
**读某一页的原始字节** 与 **解 zstd**。Luau 两样都没有（标准库没有 zstd，
pqt 也没有「读一页的字节」这件事）⇒ 要 pqt 补：

```
pqt page <文件> [--列 X]      每一页的偏移、压缩前后的大小、头几个字节的十六进制
```

**为什么值得做**：那一轮最要紧的一条发现就是靠它 ——
解出两边的页字节才发现**同一个压缩级别上两个 writer 压得不一样**
（级别 1 时我们压得更狠，级别 19 时才拉平）。没有它，这一格只能在工具外面做。

## 三 · 这一轮 pqt 自己长出来的能力

为了让上面的实验不必去外面做：

- **`pqt info` / `pqt.columns` 报出元数据那几项**：`data_bytes` · `dictionary_bytes` ·
  `page_index_bytes` · `bloom_filter_bytes` · `bloom_filter_count` · `page_count`。
- **读页索引用 `PageIndexPolicy::Optional`**（arrow-rs 默认 `Skip`，不读 ⇒ 页数与
  页索引的大小都是零）。
- **编码配错了列要说清楚，不许崩**：arrow-rs 遇到「byte-stream-split 用在字符串列」
  会 panic（写到一半才炸）⇒ 现在是 `encoding byte-stream-split does not fit the
  column note (Bytes)`。

## 四 · 纪律

- **比 writer 必须对齐行组大小**（不对齐 ⇒ 字典页重复的次数不同 ⇒ 假的「差 35%」）。
- **比大小还要对齐功能集**：bloom filter · 页索引 · 压缩级别 · 字典。
  DuckDB 默认写 bloom filter（源码里 `enable_bloom_filters = true`），我们默认不写
  ⇒ 拿两边的默认比是「我们小 2.4%」，按同样的功能集比是**我们大 0.8%**。
- **每一格只动一个变量**；数字之间要能比。
