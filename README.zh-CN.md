# parquet-cli

[English](README.md) | 简体中文

给 AI agent 用的 Parquet 命令行工具。

Parquet 是一种格式，**数据怎么摆有一定自由度**。DuckDB 自己做了取舍，取舍之间还有空位。
`pqt` 是那个空间的实验台：量一个文件，说出该改什么，再让你换个写法写一遍，看它多重。

要照顾两个方向，而它们互相拉扯：**compact**（文件小）与 **scanning**（取得省）。
`pqt` 不给一个「最佳」—— 它把这个取舍摆出来。

每条命令都不交互，每条命令都有 JSON 的形态，所以调用它的通常是一段脚本，不是一个人。

> 工具自己的话目前是中文（数字才是重点）。

## 装

```sh
cargo install parquet-cli
```

命令叫 `pqt`。

## 用

```sh
pqt info events.parquet          # 多大、多少行、多少行组、谁写的
pqt info events.parquet --lookup-cost  # 一次查找读多少
pqt info events.parquet --row-groups  # 每个行组多大
pqt schema events.parquet        # 有哪些列、什么类型
pqt columns events.parquet       # 每列的统计
pqt columns events.parquet --scan  # ... 以及准确的不同值个数
pqt advise events.parquet        # 这份文件该改什么
pqt compare shards/              # 几个文件之间哪里不一致
pqt bench events.parquet --with "zstd:19"  # 换个写法写出来会多重
pqt sort events.parquet --by id --out sorted.parquet  # 排过序再写一遍
pqt to events.parquet --out events.csv --format csv
pqt head events.parquet -n 5     # 前几行
pqt cat a.parquet b.parquet      # 几个文件的全部行
pqt validate events.parquet      # 这个文件本身对不对
pqt page events.parquet --column id  # 每一页：偏移 · 压缩前后的大小 · 头几个字节
pqt lookup events.parquet --column id --op ">" --value 100  # 点查要读多少字节
```

### JSON 的形态

每条命令都吃 `--json`，然后在 stdout 上输出一个对象：

```sh
pqt --json info events.parquet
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

`pqt head --format jsonl` 保值类型（数字还是数字），程序要的是这个；`--format csv` 与
`--format table` 是给人看的。

### 一次查找读多少

读者在读任何东西之前先付页脚，然后读一个行组。`pqt info --lookup-cost` 说的就是这笔账。

```sh
pqt info events.parquet --lookup-cost
```

```
file            /tmp/cols.parquet
size_bytes      1021553
rows            100000
row_groups      10
columns         4
footer_bytes    25830
metadata_bytes  4716

what one lookup reads:
  the footer      25830 bytes (every reader pays this first)
  one row group   99572 bytes (average), 102166 bytes (largest)
  ⇒ typical       125402 bytes, worst 127996 bytes
  rows per group  10000 (average), 7840 to 10240 (not even)
```

`--row-groups` 列出每个行组的大小；`pqt columns` 给每列在每个行组里的 min 与 max ——
那是读者用来跳过行组的数。

### 再写一遍，报它多重

压缩实验只有一个问题：**换成这么写，这个文件有多重？** `pqt bench` 答它。

```sh
pqt bench events.parquet --with "zstd:19" --with "row_group_size=1000"
```

```
the settings you asked for  (compression=zstd, compression_level=19, row_group_size=1000, …)
  rewritten     792550 bytes
  difference    -229003 bytes (-22.4%)
```

### 设置用 DuckDB 的词

选项的名字取自 DuckDB 的 `COPY ... TO` 选项 —— 认 DuckDB 的人就认这套。

```sh
pqt bench events.parquet --with "compression=zstd" --with "compression_level=19"
pqt bench events.parquet --with "row_group_size=1000"
pqt bench events.parquet --with "dictionary=off"
pqt bench events.parquet --with "write_bloom_filter=on"
```

短写法也认（`zstd:19`、`row-group:1000`、`dictionary:off`）。`--sweep` 是一次只动一个旋钮，
从文件自己的设置出发，把每一种都写一遍报大小。**被读的文件不会被碰。**

我们认的选项：

| 选项 | 意思 |
|---|---|
| `compression` / `codec` / `compression_level` | 压缩器（uncompressed · snappy · gzip · lzo · brotli · lz4 · zstd）与它的级别 |
| `row_group_size` / `row_group_size_bytes` | 一个行组多少行 / 多少字节 |
| `data_page_size_limit` / `dictionary_size_limit` | 数据页与字典页多大 |
| `write_bloom_filter` / `bloom_filter_false_positive_ratio` / `bloom_filter_max_ndv` | 点查用的 bloom filter |
| `write_page_index` | 写不写页索引（offset index 与每页统计） |
| `parquet_version` | v1 或 v2（数据页版本） |
| `kv_metadata` | key-value 元数据 |
| `statistics_truncate_length` / `column_index_truncate_length` | 统计能有多长（元数据因此变小） |
| `write_row_group_number_distinct_values` | 每个行组写不同值的个数（剪枝用） |
| `dictionary` / `dictionary.<列>` | 字典，全局或按列 |
| `encoding` / `encoding.<列>` | 编码（plain · delta · delta-length-bytes · delta-bytes · byte-stream-split） |
| `data_page_row_count_limit` | 一个数据页多少行 |
| `created_by` | 谁写的 |

其中两个是我们自己的。`dictionary=off` 把字典关掉（也可以只对某一列：`dictionary.id=off`）。
而 **`dictionary_compression_ratio_threshold`** 说：这一列自己的字节里，字典最多能占多少比例，
超过它字典就不划算，就不给它上字典。
DuckDB 现在自己判断这件事（而且把原来那个选项弃用了），这里可以由你说，
**而且它默认开着**（0.5）—— 一个不管三七二十一都上字典的 writer，只会让「值各不相同」的那一列**更大**。

它是**按字节**称的，不是按行数 —— 决定这件事的是字节：一列 16 字节的 id，
即使不到一半的行各不相同，字典也可能比它替掉的数据还贵。
真数据（290 万行 · 30 列）里有一列 16 字节的 id，47% 各不相同：
上字典时是 4,625,464 字节，**按 plain 写是 2,299,646**。

**delta 与 byte-stream-split 这两种编码只允许在 2.0 版的文件里**，
所以不写 `parquet_version=v2` 就点名它们，会把话说清楚，而不是写出一个别的读者会拒的文件。

### 能不能写得比 DuckDB 小

能 —— 差多少要看旋钮。真数据（2,892,125 行 · 30 列 · 行组 120,505 行）上：

| | 字节 | 对 DuckDB v1 级别 3 |
|---|---:|---:|
| DuckDB，v1，级别 3 | 64,724,232 | — |
| **我们，v1，级别 3** | **61,994,696** | **−4.2%** |
| 我们，v2，级别 3 | 62,651,931 | −3.2% |
| 我们，v2，级别 3，一个行组一页 | 60,662,633 | −6.3% |
| DuckDB，v2，级别 19 | 57,062,116 | −11.8% |
| 我们，v2，级别 19 | 58,015,865 | −10.4% |
| **我们，v2，级别 19，一个行组一页** | **55,679,782** | **−14.0%** |

最后一行看着比 DuckDB 自己最好的那份（v2 级别 19）还小 **2.4%** ——
**但这个比法不公平，而且原因很要紧**：**DuckDB 默认写 bloom filter**
（它自己的源码写着 `enable_bloom_filters = true`），我们不写；
在那份文件上这些 filter 是 1.8 MB。

**按同样的功能集比，图就变了**：

| | DuckDB | 我们 |
|---|---:|---:|
| 不写 bloom filter | 55,245,506 | 55,679,782（+0.8%） |
| 写 bloom filter | 57,062,116 | 60,547,232（+6.1%） |

⇒ **同样的功能集下我们大 0.8%，不是小。** 那 0.8% 在哪，逐列对过：

- 我们赢的：`event_id`（−1,708,013 字节）—— Arrow 的 v2 writer 默认给字节数组上
  DELTA_BYTE_ARRAY，DuckDB 写 PLAIN；
- 我们输的：页脚（+31,859）· **页索引（+122,499 —— 我们写，DuckDB 一个都不写）** ·
  字符串列（每列 +5–15%）· 差不多二十个近乎空的列（每列 +723 到 +1,320）。

还能更小的地方有三处，都量过了：

1. **bloom filter**：我们的 11.8 MB（1,475 个 —— 每列每行组一个）；DuckDB 的 1.8 MB（598 个）。
   **单个 filter 两边一样大**（32,785 字节）—— 差的是**写多少个**：DuckDB 的规矩是
   「一列的不同值超过行组大小的五分之一就放弃 filter 与字典」。我们还没有这一条；
   `bloom_filter_max_ndv` 能把 filter 缩小（11.8 MB → 4.9 MB），但还是一个不落地写。
2. **字符串列**：每列 5–15%。
3. **页脚**：27 KB。

把文件做小的三个旋钮，每一个都是一笔交换：

1. **编码**（`parquet_version=v2` + `encoding.<列>=delta`）：值有局部性的时候（排过序的 id、
   单调的时间戳），这不是几个百分点，是一个数量级 —— 20 万行排过序的 id：DuckDB 的 v1 writer
   给 502,675 字节，我们用 v2 加 delta 给 2,824（一个行组一页是 1,243）。
   DuckDB 自己的 v2 文件在那里只有 718 字节 —— **文件小到那个份上，元数据就是全部**，
   而我们的元数据更胖（页脚 784 对 468，页索引 196 对没有）。
2. **数据页多大**（`data_page_row_count_limit`）：Arrow 的默认是一个页放 20,000 行，
   而每一页都自带页头、自带压缩窗口。一个行组一页要小 1–6%。
3. **页索引**（`write_page_index=off`）：索引是每个读者先付的固定成本。
   关掉它文件更小，代价是页一级的剪枝没了（行组一级的统计还在）。

顺带量到两件事：**byte-stream-split 在 zstd 底下是亏的**（它把浮点的字节拆成流，
而那正是 zstd 喜欢跨着值做的事）：在一个测试文件上打开它，那份文件大了 **39%**。
DuckDB 在 v2 里默认用它 —— **在有真浮点列的数据上，那让它那份 v2 比 v1 还大 10%**
（1,915,298 → 2,107,554 字节）；浮点列全空时它不花钱，而整数列上的 delta 编码反而赢了。
**我们根本不用它**。还有：**两个 writer 在同一个级别上压得并不一样** —— 级别 1 时我们压得更狠，
级别 19 时两边才拉平 ⇒ **要按你真正用的级别比，不是按级别这个名字比**。

**名字写错会报错**（`unknown option: compresion`），**还没做的选项会明说**
（`field_ids is a DuckDB option we do not do yet`）—— 不会有哪个设置被静默忽略。

### 对一个文件给建议

`pqt advise` 看数据，说该改什么。它只读页脚，所以很便宜：

```sh
pqt advise events.parquet
```

```
column   type              bytes   share  distinct
id       int64             401360  39.3%  100000
country  utf8              3437    0.3%   7
score    decimal128(21,1)  525980  51.5%  100000

warning  type-too-wide        score: 精度 21 > 18 ⇒ 一个值 16 字节；用得着那么多位吗
warning  column-dominates     score: 这一列占了全文件的 51.5%（525980 字节）
```

它认的规则：类型比值需要的宽 · 值重复却没走字典的字符串列 · 占了大半个文件的列 · 大部分是空的列 ·
值都一样的列 · 行组区间互相重叠（说明没按序排）· 太小的行组 · 占了一块文件的页脚。

`--scan` 连数据一起读，建议就能用上不同值的个数。`--contrast N` 再进一步：把最大的 N 列各写一遍
常量版，比差值 ⇒ 这一列贵在**值**还是贵在**结构**。它要重写文件，所以按需才开。

### 几个文件之间比

一批片是会漂的：今天加一列，明天某列变大。`pqt compare` 说它们哪里不一致 ——
赶在某个查询静默丢掉一列之前。

```sh
pqt compare shards/
```

```
file                            rows    size_bytes  row_groups  columns
week=2026-06-01/events.parquet  50000   202291      1           2
week=2026-06-15/events.parquet  200000  1871596     2           4

column   week=2026-06-01/events.parquet  week=2026-06-15/events.parquet
id       200883                          801181
score    0                               1054732

  error  column-missing       week=2026-06-01/events.parquet: 少了列「score」，别的文件有
warning  size-jump            week=2026-06-15/events.parquet: 列「id」的字节从 200883 涨到 801181（4.0 倍）
```

**当尺子的是「多数片共有的那个形状」** ⇒ 一个跑偏的片不替别的片说话。它报：少了的列 · 多了的列 ·
类型变了 · 字节涨了很多的列。

### 三件值得做的事

**排一下序。** 行按你要查的键排过之后，每个行组的 min 与 max 才说得出话 ⇒ 读者能跳过用不上的行组。
它也值字节：同一批值打乱与排好，写出来差 **26.8%**。

```sh
pqt sort file.parquet --by id --out sorted.parquet
pqt sort file.parquet --by website_id,created_at --out sorted.parquet
pqt sort file.parquet --by id,-score --out sorted.parquet   # `-` 是降序
```

`pqt advise` 会告诉你文件有没有排过：`not-sorted` 就是行组区间互相重叠 ⇒ 谓词跳不过任何一个行组。

**只留你要读的列。**

```sh
pqt to file.parquet --out slim.parquet --format parquet --columns "id,country"
```

上面那个文件，四列留两列，省了 **67.2%**。

**盯住元数据。** 页脚是每个读者读任何东西之前先付的固定成本，它随行组数涨。
`write_bloom_filter` · `statistics_truncate_length` · `write_page_index` 每一个都要花钱 ——
**先量，再决定开哪个**。

### 检查一个文件

`pqt validate` 把页脚与文件自己的字节对一遍：行数要加得上、列块要在文件里、列块之间不能重叠。
不对时退出码是 1，所以能进流水线。

### 脚本

命令行的每个能力都在脚本里，用同一套词，而脚本可以把它们随便拼。脚本是 Luau。

```sh
pqt script experiment.luau file.parquet
```

```lua
local cost = pqt.lookup_cost("file.parquet")
print("a lookup reads " .. cost.lookup_reads_typical)

local bench = pqt.bench("file.parquet", { compression = "zstd", compression_level = 19 })
print("zstd:19 rewrites to " .. bench.runs[1].bytes)
```

API 是 `pqt.info` `pqt.schema` `pqt.columns` `pqt.advise` `pqt.compare` `pqt.bench`
`pqt.sort` `pqt.project` `pqt.list` `pqt.lookup_cost` `pqt.prune` `pqt.rows` `pqt.write`
与 `pqt.options`（我们认哪些设置）。**方案是一张表；翻译在 Rust 里**（一个 backend 一个函数）。

`pqt.prune` 是让它成为实验台而不只是读文件的那一条：它答的是
「**文件自己的统计说读者能跳过什么**」—— 与任何一个引擎实际读了多少是**两个数**，
而这两个数之间的差就是问题所在。

```lua
local stats = pqt.prune("events.parquet", { column = "id", op = ">", value = 90000 })
print(stats.groups_read, "of", stats.groups_total, "row groups have to be read")
```

`pqt.rows` 是**按批**给（不是一行一行）；`pqt.write` 把一张记录表写成 parquet。
脚本里还有 `io` · `json` · `csv` 与 `os` 的文件那几样（Luau 自带其余标准库）。

### 测试是 Lua 写的

[`test/`](test) 是测试集：一个实验一个文件，各自断言它量出来的东西。

```sh
cargo run --release -- test test/
```

```
7 passed, 0 failed
OK  基线：20000 行 · 57621 字节 · 页脚 6774 · 一次查找读 11858
OK  剪枝：谓词 id>19000 只读 1/10 个行组
OK  同样的行：排过序的跳 9 个行组，打乱的跳 0 个
OK  CSV → Lua 过滤 → parquet：20000 行里留下 2857
OK  两个片差在哪，compare 说得出来
OK  基线 57621 字节
    zstd:19                 58677 字节（+1.8%）
    snappy                 117291 字节（+103.6%）
    字典关掉            28742 字节（-50.1%）
    行组一千            64415 字节（+11.8%）
    写 bloom filter        79390 字节（+37.8%）
    统计截断到 16      57141 字节（-0.8%）
```

**一套参数，一套行，每个脚本只动一个变量** —— 这是这一套测试的纪律：
参数只在 `test/params.json` 里 ⇒ 各个脚本的数是同一把尺子量出来的；
每个脚本相对基线只动一个变量（顺序 · schema · 路径 · 一个设置）⇒
**差多少就是那个变量的功劳**（这正是 sumimi 那些实验的做法：同一批行，几种摆法摆在一起）。

[`script/`](script) 里有七个能直接跑的：
[`sort-and-prune.luau`](script/sort-and-prune.luau)（排序这一格）·
[`where-do-the-bytes-go.luau`](script/where-do-the-bytes-go.luau)（钱花在哪）·
[`tune-it.luau`](script/tune-it.luau)（调写法比大小）·
[`compact-vs-scannable.luau`](script/compact-vs-scannable.luau)（两个方向的取舍）·
[`write-only-what-you-read.luau`](script/write-only-what-you-read.luau)（只留要读的列）·
[`metadata-cost.luau`](script/metadata-cost.luau)（元数据的账）·
[`shard-check.luau`](script/shard-check.luau)（一批片之间对一遍）。

**[`lab/`](lab) 是实验台里的实验** —— 量一格，打印一行数，不断言。**十个实验**，
每个文件里都有两段代码：**原来的做法（Python / Rust）** 与 **用 pqt + Lua 怎么做**：

| # | 那一格 | # | 那一格 |
|---|---|---|---|
| 01 | [元数据的账](lab/01-metadata-cost.luau)（数据页 · 字典页 · 页索引 · bloom filter · 页脚） | 06 | [页的字节](lab/06-page-bytes.luau)（要 `pqt page` 那个能力） |
| 02 | [逐列对账](lab/02-column-diff.luau)（我们与 DuckDB 各写一份） | 07 | [那一段是什么](lab/07-thrift-sniff.luau)（不必猜字节） |
| 03 | [压缩级别的曲线](lab/03-level-curve.luau) | 08 | [逐列的账](lab/08-page-bloom-index.luau)（页数 · filter · 页索引） |
| 04 | [形状与编码](lab/04-shapes.luau) | 09 | [验数](lab/09-verify.luau)（更小的那一份是不是同一批数据） |
| 05 | [矩阵](lab/05-matrix.luau)（版本 × 编码 × 页行数 × bloom filter） | 10 | [DuckDB 写 bloom filter 的规矩](lab/10-bloom-rules.luau) |

[`lab/README.md`](lab/README.md) 是索引：每一格是什么、原来在外面怎么做、现在怎么在 pqt 里做。

[`skill/SKILL.md`](skill/SKILL.md) 是那份 skill：agent 该怎么驱动这个工具，写在里面。

## 它的来处

它答的问题来自 Sumimi 的冷层（一个网站分析库的 Parquet 归档）：Parquet 的一份比 DuckDB 的文件小多少、
哪几列最贵、行组是不是该那么大。

## 发版

版本在 `Cargo.toml` 里。发一版：

```sh
# 先把版本号改掉，然后：
git tag v0.1.8
git push origin v0.1.8
```

GitHub Actions 接着把 crate 发到 crates.io，为 macOS、Linux 与 Windows 编出二进制，
放进一个 GitHub Release。

## 许可

Apache-2.0，见 [LICENSE](LICENSE)。
