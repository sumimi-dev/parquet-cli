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
pqt script lab/06-page-bytes.luau        # 两边的页字节
pqt script lab/07-thrift-sniff.luau      # 数据与页脚之间那一段是什么
pqt script lab/08-page-bloom-index.luau  # 逐列的页数 · filter · 页索引
pqt script lab/09-verify.luau            # 验数：两个 writer 的值一样吗
pqt script lab/10-bloom-rules.luau       # DuckDB 写 bloom filter 的规矩
pqt script lab/11-lookup-bytes.luau      # 点查要读多少字节（读者那一侧）
pqt script lab/12-page-stats.luau        # 每页的值范围（读者跳页用的）
pqt script lab/13-two-languages.luau      # Lua 与 Python 到底差在哪（量出来的）
```

## 一 · 每一格两种做法

这些格是 2026-12-07 为了回答「能不能比 DuckDB 写得小」「读者要读多少字节」而做的。
**每一格的文件里都有两段代码**：**原来的做法（Python / Rust）** 与
**用 pqt + Lua 怎么做**（下面那一段就是能跑的）。

| # | 那一格量什么 | 原来的做法 | 现在 |
|---|---|---|---|
| 01 | **元数据的账**：数据页 · 字典页 · 页索引 · bloom filter · 页脚 | Python 加 pyarrow：按文件的字节布局自己切 | **pqt 自带**（`pqt info` 的那几项） |
| 02 | **逐列对账**：同一批行，两个 writer 各写一份，一列一列比 | Python 加 pyarrow：读两边的列统计再相减 | `pqt.columns` 两边各读一遍 |
| 03 | **压缩级别的曲线**：同一个级别上，两个 writer 压得一样吗 | Python 调两个命令行 | `pqt.bench` 加 `os.execute` 叫 `dudb` |
| 04 | **形状与编码**：同样的字节，摆法不同差多少 | Python 造几种形状的 CSV | 造行是 Lua 的事（`pqt.write` 直接吃表） |
| 05 | **矩阵**：版本 × 编码 × 页行数 × bloom filter | Python 循环 | 同一格一格写，一格只动一两个旋钮 |
| 06 | **页的字节**：两边的数据页是不是一样的东西 | Python 读页字节 + 外部 `zstd` 解压 | `pqt page`（见下） |
| 07 | **那一段是什么**：数据与页脚之间的字节 | Python 猜 thrift（认出 BloomFilterHeader） | **不必猜**：`pqt info` 直接说 |
| 08 | **逐列的账**：页数 · filter · 页索引 · 字典页 | 一个临时 Rust 程序 | **pqt 自带**（`pqt columns` 的那几项） |
| 09 | **验数**：更小的那一份是不是同一批数据 | SQL：`sum(hash(列))` | 逐行逐列比（`pqt.rows` 两边对着走） |
| 10 | **DuckDB 写 bloom filter 的规矩** | 读它的源码 + 在外面量 | 量得出来：filter 的个数与字节随设定怎么变 |
| 11 | **点查要读多少字节**：读者那一侧的账 | 在引擎里数 IO，或按元数据自己算 | `pqt.lookup`（排过序对打乱：读 8,737 对 42,516 字节） |
| 12 | **每页的值范围**：读者跳页用的 | Python 手工解 thrift 的列索引 | `pqt.page` 的 min 与 max |
| 13 | **Lua 与 Python 差在哪** | —— | 量出来的：见下 |

**十二格全部落在 pqt 或 pqt+Lua 里** —— 06 要的那一个能力（读一页的字节）与
11 要的那一个能力（读者真要读的字节）都做进了工具里。

## 二 · 十三 · Lua 与 Python 到底差在哪（量出来的）

**主人的问题**：「lab 里的 Luau 怎么感觉 Python 更简单？**我们是效率更高，还是更简洁？**」
⇒ 第 13 格就是那个问题的答案（`lab/13-two-languages.luau`，两边跑**同一批数据**）：

| 那一格 | Python（代码行/总行 · 秒） | Lua（代码行/总行 · 秒） |
|---|---|---|
| 01 元数据的账 | 72/82 · 0.09 | **47**/93 · **0.02** |
| 02 逐列对账 | **39**/47 · 0.09 | 62/114 · 0.10 |
| 03 压缩级别的曲线 | **32**/42 · 1.25 | 55/100 · **0.67** |

（代码行 = 去掉空行、注释行、**整块注释与文档字符串**；秒 = 跑一遍的墙钟。）

⇒ **简洁不是，快一点**：
· **代码行：有的更长，有的更短**（01 那格 Lua 反而更短 ✓）⇒ 差的那几行来自
**那一格多做的事**（DuckDB 那一边 · 断言），不是来自语言 ✓；
· **总行明显更长**（93–114 对 42–82）⇒ 那是**头里的文档**
（原来的做法 · 那一格问什么 · 结论）⇒ 不是代码 ✓；
· **快 1.9–4.5 倍** —— 快的是那些**真在量东西**的格子（「量」从 Python 搬进了 Rust，Lua 只做编排）
⇒ **不是一个数量级** ✓。

⇒ **我们真正换来的不是快也不是短，是「不会烂」**：断言、旧做法在旁边、不用装环境。
（Python 那几份是 /tmp 里的一次性台架 ⇒ 会丢 ⇒ 它们现在是 `lab/python/` 里的原件。）

## 三 · `pqt page`：读一页的字节

**06「把数据页原样解出来看字节」** 要两样东西：**读某一页的原始字节** 与 **解 zstd**。
Luau 两样都没有 ⇒ 做在工具里（Rust），两边都能用：

```sh
pqt page file.parquet --column id --bytes 12
```

```lua
for _, page in ipairs(pqt.page("file.parquet", "id", 12).pages) do
  print(page.offset, page.compressed_bytes, page.uncompressed_bytes, page.compressed_head)
end
```

每一页给出：**偏移 · 压缩前后的大小 · 值的个数 · 编码 · 压缩字节的头几�� · 解开字节的头几个**。

**自己解 thrift 的页头**（arrow-rs 把它的 thrift 类型藏起来了 ⇒ `src/pages.rs` 里有一个
小读者，只够读页头）**与解开后的字节**（走 arrow-rs 的页读取器 ⇒ 每种压缩器都认）。
⇒ **没有页索引的文件也读得出每一页**（DuckDB 那种就不写页索引）。

**为什么值得做**：那一轮最要紧的一条发现就是靠它 ——
解出两边的页字节才发现**同一个压缩级别上两个 writer 压得不一样**
（级别 1 时我们压得更狠，级别 19 时才拉平）。

## 四 · 这一轮 pqt 自己长出来的能力

为了让上面的实验不必去外面做：

- **`pqt info` / `pqt.columns` 报出元数据那几项**：`data_bytes` · `dictionary_bytes` ·
  `page_index_bytes` · `bloom_filter_bytes` · `bloom_filter_count` · `page_count`。
- **读页索引用 `PageIndexPolicy::Optional`**（arrow-rs 默认 `Skip`，不读 ⇒ 页数与
  页索引的大小都是零）。
- **编码配错了列要说清楚，不许崩**：arrow-rs 遇到「byte-stream-split 用在字符串列」
  会 panic（写到一半才炸）⇒ 现在是 `encoding byte-stream-split does not fit the
  column note (Bytes)`。

## 五 · 纪律

- **比 writer 必须对齐行组大小**（不对齐 ⇒ 字典页重复的次数不同 ⇒ 假的「差 35%」）。
- **比大小还要对齐功能集**：bloom filter · 页索引 · 压缩级别 · 字典。
  DuckDB 默认写 bloom filter（源码里 `enable_bloom_filters = true`），我们默认不写
  ⇒ 拿两边的默认比是「我们小 2.4%」，按同样的功能集比是**我们大 0.8%**。
- **每一格只动一个变量**；数字之间要能比。
