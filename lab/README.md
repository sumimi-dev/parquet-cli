# lab · 实验台里的实验

**这里放的是「量一件事」的程序，不是工具的功能。** 每个脚本量一格，跑完打印一行数。
它们用同一套参数（`test/params.json`）与同一套行（`test/fixture.luau` 造），
**每一格只动一个变量** —— 与 `test/` 那套测试是同一个纪律，区别是：
`test/` 断言结论，`lab/` 量并打印。

## 一 · 一格三个文件

```
lab/
  01-metadata-cost.luau     代码：一行注释都没有
  01-metadata-cost.md       说明：那一格问什么 · 原来的做法 · 现在的做法 · 量出来的数
  python/acct.py            原来的那份 Python（作对照参考，也没有注释）
```

⇒ **代码里不写注释，说明写在同名的 .md 里** ⇒ 代码文件的大小就是代码的大小，
两边的语言也就好比较了（见第 13 格）。
⇒ **两套都在**：每格都有「原来的做法」（Python 或 SQL）在 `lab/python/`，
能跑的都在那儿 ⇒ **对照着跑一遍**就知道差在哪。

## 二 · 跑

```sh
pqt script lab/01-metadata-cost.luau     # 元数据的账
pqt script lab/02-column-diff.luau       # 逐列对账（要本机有 dudb）
pqt script lab/03-level-curve.luau       # 压缩级别的曲线（要 dudb）
pqt script lab/04-shapes.luau            # 形状与编码（要 dudb）
pqt script lab/05-matrix.luau            # 版本 × 编码 × 页行数 × bloom filter
pqt script lab/06-page-bytes.luau        # 两边的页字节
pqt script lab/07-thrift-sniff.luau      # 数据与页脚之间那一段是什么
pqt script lab/08-page-bloom-index.luau  # 逐列的页数 · filter · 页索引
pqt script lab/09-verify.luau            # 验数：两个 writer 的值一样吗
pqt script lab/10-bloom-rules.luau       # DuckDB 写 bloom filter 的规矩
pqt script lab/11-lookup-bytes.luau      # 点查要读多少字节（读者那一侧）
pqt script lab/12-page-stats.luau        # 每页的值范围（读者跳页用的）
pqt script lab/13-two-languages.luau     # Lua 与 Python 到底差在哪
```

## 三 · 原来的做法（对照参考）

| 那一格 | 原来的那份 |
|---|---|
| 01 元数据的账 | [python/acct.py](python/acct.py) |
| 02 逐列对账 | [python/coldiff.py](python/coldiff.py) |
| 03 压缩级别的曲线 | [python/levels.py](python/levels.py) |
| 04 形状与编码 | [python/shapes.py](python/shapes.py) |
| 05 矩阵 | [python/final.py](python/final.py) |
| 06 页的字节 | [python/bytes.py](python/bytes.py) |
| 07 那一段是什么 | [python/rawpage.py](python/rawpage.py) |
| 08 逐列的账 | 一个临时的 Rust 程序（没留） |
| 09 验数 | [python/verify.sql](python/verify.sql) |
| 10 DuckDB 的规矩 | 读它的源码 + 在外面量 |
| 11 点查要读多少字节 | 在引擎里数 IO |
| 12 每页的值范围 | Python 手工解 thrift 的列索引（没留） |
| 13 两种语言 | —— |

## 四 · 每一格量什么

| # | 那一格 | 说明 |
|---|---|---|
| 01 | **元数据的账**：数据页 · 字典页 · 页索引 · bloom filter · 页脚 | [01-metadata-cost.md](01-metadata-cost.md) |
| 02 | **逐列对账**：同一批行，两个 writer 各写一份，一列一列比 | [02-column-diff.md](02-column-diff.md) |
| 03 | **压缩级别的曲线**：同一个级别上，两个 writer 压得一样吗 | [03-level-curve.md](03-level-curve.md) |
| 04 | **形状与编码**：同样的字节，摆法不同差多少 | [04-shapes.md](04-shapes.md) |
| 05 | **矩阵**：版本 × 编码 × 页行数 × bloom filter | [05-matrix.md](05-matrix.md) |
| 06 | **页的字节**：两边的数据页是不是一样的东西 | [06-page-bytes.md](06-page-bytes.md) |
| 07 | **那一段是什么**：数据与页脚之间的字节 | [07-thrift-sniff.md](07-thrift-sniff.md) |
| 08 | **逐列的账**：页数 · filter · 页索引 · 字典页 | [08-page-bloom-index.md](08-page-bloom-index.md) |
| 09 | **验数**：更小的那一份是不是同一批数据 | [09-verify.md](09-verify.md) |
| 10 | **DuckDB 写 bloom filter 的规矩** | [10-bloom-rules.md](10-bloom-rules.md) |
| 11 | **点查要读多少字节**：读者那一侧的账 | [11-lookup-bytes.md](11-lookup-bytes.md) |
| 12 | **每页的值范围**：读者跳页用的 | [12-page-stats.md](12-page-stats.md) |
| 13 | **Lua 与 Python 到底差在哪** | [13-two-languages.md](13-two-languages.md) |

**十三格全部落在 pqt 或 pqt+Lua 里** —— 06 要的那一个能力（读一页的字节）与
11 要的那一个能力（读者真要读的字节）都做进了工具里。

## 五 · 这一轮 pqt 自己长出来的能力

为了让上面的实验不必去外面做：

- **`pqt info` / `pqt.columns` 报出元数据那几项**：`data_bytes` · `dictionary_bytes` ·
  `page_index_bytes` · `bloom_filter_bytes` · `bloom_filter_count` · `page_count`。
- **读页索引用 `PageIndexPolicy::Optional`**（arrow-rs 默认 `Skip`，不读 ⇒ 页数与
  页索引的大小都是零）。
- **`pqt page`**：每一页的偏移、压缩前后的大小、值的个数、编码、压缩字节与解开字节的头几个、
  以及**每页的 min/max**（列索引里那份）⇒ **没有页索引的文件也读得出每一页**。
- **`pqt lookup`**：读者为了回答一个谓词要读多少字节。
- **编码配错了列要说清楚，不许崩**：arrow-rs 遇到「byte-stream-split 用在字符串列」
  会 panic（写到一半才炸）⇒ 现在是 `encoding byte-stream-split does not fit the
  column note (Bytes)`。

## 六 · 纪律

- **比 writer 必须对齐行组大小**（不对齐 ⇒ 字典页重复的次数不同 ⇒ 假的「差 35%」）。
- **比大小还要对齐功能集**：bloom filter · 页索引 · 压缩级别 · 字典。
  DuckDB 默认写 bloom filter（源码里 `enable_bloom_filters = true`），我们默认不写
  ⇒ 拿两边的默认比是「我们小 2.4%」，按同样的功能集比是**我们大 0.8%**。
- **每一格只动一个变量**；数字之间要能比。
