---
name: parquet-cli
description: 用 pqt 看 Parquet 文件 —— 每列占多少字节、一次查找要读多少、这份文件该怎么写才更划算。什么时候用：有人问「这个 parquet 文件多大 / 为什么读它这么贵 / 怎么写才省 / 这个文件能不能剪枝」的时候；或者要量一组 parquet 文件之间的差别。
---

# pqt：Parquet 的实验台

`pqt` 有两个方向要照顾：**文件多小**（compact）与 **取得多省**（scanning）。
这两个方向**互相拉扯**：页脚小了剪枝就弱，元数据大了每次查找的固定成本就高。
pqt 的活不是给一个「最佳」，是**把取舍量出来**。

## 装

```sh
cargo install parquet-cli     # 命令叫 pqt
```

## 一 · 先量，别猜

```sh
pqt info file.parquet --lookup-cost   # 页脚多大 · 一次查找读多少 · 行组怎么分
pqt columns file.parquet              # 每一列的值数、空值、上下界、字节、占比
pqt advise file.parquet              # 该改什么
pqt compare shards/                  # 几个文件之间哪里不一致
```

**每条命令都有 `--json`**（给程序读一个对象）；默认给人看的是表。
**`pqt bench`** 是那一支：把文件再写一遍，报它多重。

## 二 · 用 pqt 加速 Parquet 的实验

**这一节只是摘要** —— 下面每条给一个能直接抄的最小例子；
**细节与可跑的完整版在 `lab/`**（那一处在长，条目会一直加）。
`lab/README.md` 是它的索引。

**pqt 是 Parquet 的原语 + 一套 Lua**：量一件事要写的代码，从「读文件、切字节、猜格式」
变成「调一个函数、比两个数」。

**1 · 钱花在哪（不用切字节）** —— `pqt info` 报得出文件的几处：

```lua
local facts = pqt.info("file.parquet")
print(facts.data_bytes, facts.dictionary_bytes, facts.page_index_bytes,
      facts.bloom_filter_bytes, facts.footer_bytes)
```

⇒ `lab/01-metadata-cost.luau`

**2 · 逐列比两个文件** —— 两边各读一遍，按列名对齐：

```lua
local a = pqt.columns("ours.parquet").columns
local b = pqt.columns("theirs.parquet").columns
```

⇒ `lab/02-column-diff.luau`

**3 · 换个写法会多重** —— `bench` 就是「再写一遍，报它多重」：

```lua
local run = pqt.bench("file.parquet", { compression = "zstd", compression_level = 19 })
print(run.runs[1].bytes)
```

⇒ `lab/05-matrix.luau`

**4 · 自己写一份** —— 造一张表，`write` 吃它（方案用 DuckDB 的词）：

```lua
pqt.write("out.parquet", { { id = 1, country = "US" } },
          { compression = "zstd", parquet_version = "v2" })
```

⇒ `lab/04-shapes.luau`（造几种形状各写一遍）

**5 · 排过序再写** —— 排序是两头都赚的那一格：

```lua
pqt.sort("file.parquet", "id", "sorted.parquet", { compression = "zstd" })
```

⇒ `lab/04-shapes.luau`

**6 · 一个谓词要读几个行组** —— 按文件自己的统计（不读数据，很便宜）：

```lua
local stats = pqt.prune("file.parquet", { column = "id", op = ">", value = 90000 })
print(stats.groups_read, "of", stats.groups_total)
```

⇒ `test/02-prune-by-statistics.luau`（那一格的断言在测试集里）

**7 · 验数（更小的那一份是不是同一批数据）** —— 逐行逐列比，不用 SQL：

```lua
for batch in pqt.rows("ours.parquet", 1024) do
  for _, row in batch do print(row.id) end
end
```

⇒ `lab/09-verify.luau`（两边对着走，第一个不一样的报出来）

**8 · 与 DuckDB 比大小** —— 用 `os.execute` 叫 `dudb` 写它那一份，**行组大小要对齐**：

```lua
os.execute('dudb sql "COPY (SELECT * FROM read_csv(\'rows.csv\')) TO \'theirs.parquet\' '
  .. '(FORMAT PARQUET, COMPRESSION ZSTD, ROW_GROUP_SIZE 2000)"')
```

⇒ `lab/02-column-diff.luau`、`lab/10-bloom-rules.luau`

**9 · 量 DuckDB 的规矩** —— 不用读它的源码：写几份，看数怎么变：

```lua
local facts = pqt.info("theirs.parquet")
print(facts.bloom_filter_count, facts.bloom_filter_bytes)
```

⇒ `lab/07-thrift-sniff.luau`、`lab/10-bloom-rules.luau`

**10 · 元数据的账要算齐** —— 页脚 + 页索引 + bloom filter 是读者**读数据之前**先付的：

```lua
local facts = pqt.info("file.parquet")
print(facts.footer_bytes + facts.page_index_bytes + facts.bloom_filter_bytes)
```

⇒ `lab/01-metadata-cost.luau`

**11 · 看一页的字节** —— 页的偏移、压缩前后的大小、头几��字节的十六进制：

```lua
for _, page in ipairs(pqt.page("file.parquet", "id", 12).pages) do
  print(page.offset, page.compressed_bytes, page.uncompressed_bytes, page.compressed_head)
end
```

（工具自己解 thrift 的页头、自己解 zstd ⇒ **没有页索引的文件也读得出每一页**。）

⇒ `lab/06-page-bytes.luau`

**12 · 点查要读多少字节** —— 读者那一侧的账（`prune` 是「文件自己说的」，这是「真要读的」）：

```lua
local cost = pqt.lookup("file.parquet", { column = "id", op = ">", value = 15000 })
print(cost.fixed_bytes, cost.row_groups_read, cost.bytes_read)
```

⇒ `lab/11-lookup-bytes.luau`（排过序对打乱：读 8,737 对 42,516 字节）

**13 · 每页的值范围** —— 读者拿它决定要不要读这一页：

```lua
for _, page in ipairs(pqt.page("file.parquet", "id").pages) do
  print(page.row_group, page.page, page.min, page.max)
end
```

⇒ `lab/12-page-stats.luau`

**做实验的三条纪律**（每一格都适用）：
**行组大小对齐**（否则量到的是行组数，不是 writer）· **功能集对齐**
（bloom filter · 页索引 · 压缩级别 · 字典）· **一格只动一个变量**。

## 三 · 词表是 DuckDB 的

`pqt bench --with "compression=zstd" --with "compression_level=19"` —— 名字取自 DuckDB 的
`COPY ... TO` 选项（`parquet_extension.cpp` 的 `copy_options`），短写法也认（`zstd:19`）。

常用的：

| 选项 | 意思 |
|---|---|
| `compression` / `codec` / `compression_level` | 压缩器与级别（uncompressed · snappy · gzip · lzo · brotli · lz4 · zstd） |
| `row_group_size` / `row_group_size_bytes` | 一个行组多少行 / 多少字节 |
| `data_page_size_limit` / `dictionary_size_limit` | 数据页与字典页多大 |
| `write_bloom_filter` / `bloom_filter_false_positive_ratio` | 点查用的 bloom filter |
| `write_page_index` | 写不写页索引（拆成「offset index」与「每页统计」两个旋钮） |
| `parquet_version` | v1 / v2（数据页版本） |
| `kv_metadata` | key-value 元数据 |
| `statistics_truncate_length` / `column_index_truncate_length` | 统计截断（元数据因此变小） |
| `write_row_group_number_distinct_values` | 每个行组写不同值的个数（剪枝用） |
| `dictionary` / `dictionary.<列>` | 字典开或关 |
| `encoding` / `encoding.<列>` | 编码（plain · delta · delta-length-bytes · delta-bytes · byte-stream-split） |

**我们自己的一个**：`dictionary_compression_ratio_threshold` —— 两条判据，都要过：
**重复够不够**（不同的值占行数的比例）与**字节值不值**（字典要占的字节不超过这一列自己的这个比例，
默认 0.5）。**是按字节称的，不是按行数**：决定这件事的是字节（一列 16 字节的 id，
即使不到一半的行各不相同，字典也可能比它替掉的数据还贵）。
真数据里有一列这样的 id：上字典 4,625,464 字节，按 plain 写 2,299,646 字节。

**delta 与 byte-stream-split 只允许在 2.0 版的文件里** ⇒ 不写 `parquet_version=v2` 就点名它们，
会明说（`encoding DELTA_BINARY_PACKED is only allowed in a version 2.0 file`），
而不是写出一个别的读者会拒的文件。

### 想写得更小：三个旋钮，每一个都是交换

| 旋钮 | 值多少 | 代价 |
|---|---|---|
| `parquet_version=v2` + `encoding.<列>=delta` | 值有局部性时不是一个数量级就是几个百分点（20 万行排过序的 id：502,675 → 2,824 字节） | 文件是 2.0 版的 |
| `data_page_row_count_limit`（Arrow 默认一个页 20,000 行） | 一个行组一页要小 1–6% | 页一级的剪枝变粗 |
| `write_page_index=off` | 索引是每个读者先付的固定成本 | 页一级的剪枝没了（行组一级的还在） |

**byte-stream-split 在 zstd 底下是亏的**（它把浮点的字节拆成流，而那正是 zstd 喜欢跨着值做的事）
⇒ 别顺手打开它（在��个测试文件上打开它，那份文件大了 **39%**）。
（DuckDB 在 v2 里默认打开：浮点列有数据时，那让它那份 v2 比 v1 还大 10%；浮点列全空时不花钱。）

**文件小到几 KB 时，元数据就是全部**：那时候页脚与页索引的差别比数据的差别更显眼
（20 万行两个整数列：我们 2,824 字节对 DuckDB 的 718 —— 差的 2,100 字节全在元数据上）。

**「比 DuckDB 小」这件事的真话**（真数据：290 万行 30 列）：
按同样的功能集比，**我们大 0.8%**（不写 bloom filter：55,679,782 对 55,245,506）。
看着小 2.4% 是因为 DuckDB 默认写 bloom filter（1.8 MB）而我们不写。
**要更小，三处可做**：① 照 DuckDB 的规矩跳过那些不该写 filter 的列（值 6.98 MB 那一格）
② 字符串列（每列 5–15%）③ 页脚（27 KB）。

**名字写错会报错**（`unknown option: compresion`），**还没做的选项会明说**
（`field_ids is a DuckDB option we do not do yet`）—— 不会静默无效。

## 四 · 三个最值钱的玩法

### 1 · 排序（compact 与 scanning 两头都赚）

```sh
pqt sort file.parquet --by id --out sorted.parquet
```

按查询键排过之后：行组的 min/max 才互不相交 ⇒ 带谓词的查找能跳过行组；
同一批值压得也更好（实测打乱与排序差 26.8%）。

**`pqt advise` 会告诉你有没有这一层**：列 `not-sorted` ⇒ 「行组区间互相重叠（9/10）⇒
带谓词的查找读不了几个行组」。

### 2 · 只写要读的那几列

```sh
pqt to file.parquet --out slim.parquet --format parquet --columns "id,country"
```

没人读的列，写它就是白占地方（实测那个 10 万行的文件，四列留两列：省 67.2%）。

### 3 · 元数据的账

页脚是每个读者先付的固定成本，它随行组数涨。`write_bloom_filter`、
`statistics_truncate_length`、`write_page_index` 每一个都要花钱：
**先量，再决定开哪个**（`script/metadata-cost.luau` 就是量这个的）。

## 五 · 脚本（Luau）：这一套的正面

命令行的每个能力都在脚本里（`pqt.info` `pqt.schema` `pqt.columns` `pqt.advise`
`pqt.compare` `pqt.bench` `pqt.sort` `pqt.prune` `pqt.lookup` `pqt.page` `pqt.rows`
`pqt.write` `pqt.validate` `pqt.to` `pqt.list` `pqt.options`），
**方案是一张表**，**翻译在 Rust 里**（一个 backend 一个函数）。

```sh
pqt script experiment.luau file.parquet
```

```lua
local facts = pqt.info("file.parquet")
local cost = pqt.lookup_cost("file.parquet")
local columns = pqt.columns("file.parquet", true)     -- true = 读数据
local advice = pqt.advise("file.parquet", false, 1)  -- 第三个 = 常量对照几列
local bench = pqt.bench("file.parquet", { compression = "zstd", compression_level = 19 })
local sorted = pqt.sort("file.parquet", "id", "sorted.parquet", false, nil)
local slim = pqt.project("file.parquet", "slim.parquet", { "id", "country" })
local names = pqt.list("shards/")
local options = pqt.options()                          -- 我们认哪些设置
```

**三个做实验要用的原语**：

```lua
-- 按文件自己的统计：一个谓词要读几个行组、几个字节
local stats = pqt.prune("file.parquet", { column = "id", op = ">", value = 90000 })
print(stats.groups_read, "of", stats.groups_total, "row groups")

-- 按批读行（不是一行一行）
for batch in pqt.rows("file.parquet", 4096) do
	for _, row in batch do
		print(row.id)
	end
end

-- 从一张记录表写出 parquet
pqt.write("out.parquet", { { id = 1, country = "US" } }, { compression = "zstd" })
```

**`pqt.prune` 是「实验台」与「读文件」的分界**：它给的是「**文件自己说的**」那个数
（按统计能跳过几个行组），与任何一个引擎**实际**读了多少是两个数 ⇒ **两个数之间的差就是问题**。

脚本里还有 `io` · `json` · `csv` 与 `os` 的文件那几样（Luau 自带其余标准库）。
**要什么再加**：`re` · `http` · `datetime` 这些还没做。

`script/` 里有七个能直接跑的（改着跑也行）：
`sort-and-prune`（排序这一格）· `where-do-the-bytes-go`（钱花在哪）·
`tune-it`（调写法比大小）· `compact-vs-scannable`（两个方向的取舍）·
`write-only-what-you-read`（只留要读的列）· `metadata-cost`（元数据的账）·
`shard-check`（一批片之间对一遍）。

**写脚本时记住三件事**：
- **Luau 没有 `string.trim`**（用 `string.match(name, "^%s*(.-)%s*$")`）；
- 传给脚本的参数在 `arg[1]` 起（`arg[0]` 是脚本自己）；
- **量出来的数才是结论** —— 别用「应该会」代替 `pqt bench` 的一次。

## 六 · 测试集（Lua 写的）

`test/` 是测试集：**一个实验一个文件**，各自断言它量出来的东西。

```sh
cargo run --release -- test test/
```

**`lab/` 是实验台里的实验**（量一格，打印一行数，不断言）：`lab/01-metadata-cost.luau`
（元数据的账）· `lab/02-column-diff.luau`（逐列对账）· `lab/03-level-curve.luau`（压缩级别的曲线）·
`lab/04-shapes.luau`（形状与编码）。`lab/README.md` 记着每一格是什么、原来在外面怎么做、
现在怎么在 pqt 里做。

**一套参数，一套行，每个脚本只动一个变量** —— 这是这一套测试的纪律：

- `test/params.json` 是**统一参数的唯一出处**（行数 · 行组大小 · 压缩器与级别 · 形状）；
  `test/fixture.luau` 是共享的那些东西（Luau 没有 `require`，用 `loadstring` 加载）。
- 每个脚本相对基线**只动一个变量**：顺序 · schema · 路径 · 一个设置。
  ⇒ **数字之间能比**，差多少就是那个变量的功劳。
  （这正是 sumimi 那些实验的做法：同一批行，几种摆法摆在一起。）

写新的实验就照着那个样子写：一个文件、一件事、只动一个变量、断言完打印一行 OK。
CI 也会跑它（`cargo run --release -- test test/`）。

## 七 · 几条容易搞错的

- **`pqt info --lookup-cost` 的「一次查找读多少」假设文件按查询键排过**；没排过的话，
  一个谓词要读很多个行组（看 `advise` 的 `not-sorted`）。
- **一个 glob 里的片必须 schema 完全一致**，而跑偏的方式是**阴的**：多一列 ⇒ 那一列的值被
  **静默丢掉**（第一个片的 schema 说了算）；类型不同才报错。⇒ `pqt compare` 是那个静默失败的前哨。
- **`pqt bench` 报的是「用我们的 writer 写会多重」**，不是「DuckDB 的 writer 写会多重」——
  设置之间可比，跟别的 writer 不可比。
- **`pqt sort` 在内存里排** ⇒ 大文件要小心。
- **比 writer 必须对齐行组大小**（不对齐 ⇒ 字典页重复的次数不同 ⇒ 出现假的「差 35%」）。
  DuckDB 的 `COPY ... TO` 有 `ROW_GROUP_SIZE`，给它同一个数。
- **比大小还要对齐功能集**：**DuckDB 默认写 bloom filter**（源码里 `enable_bloom_filters = true`，
  `write_bloom_filter=false` 才关），而我们默认不写 ⇒ 拿两边的默认比，是我们小 2.4%；
  按同样的功能集比，**我们大 0.8%**（真数据：55,679,782 对 55,245,506 字节）。
  **页索引**也一样：我们写，MouseDB 一个都不写。
- **DuckDB 放弃 bloom filter 的规矩**（源码注释）：**一列的不同值超过行组大小的五分之一，
  就放弃 bloom filter 与字典**。单个 filter 两边一样大（32,785 字节），
  差的是写多少个（我们 1,475 个共 11.8 MB，它 598 个共 1.8 MB）——
  ⇒ 这一条是我们还欠的（`bloom_filter_max_ndv` 能缩小 filter，但不跳过）。
- **两个 writer 在同一个压缩级别上压得不一样**：级别 1 时我们压得更狠，级别 19 时才拉平
  ⇒ **按你真正用的级别比，不是按级别这个名字比**。
- **Arrow 的扩展类型（`arrow.uuid`）会丢**：arrow-rs 60 不认识它，读进来是 `fixed_size_binary[16]`
  ⇒ 值一样（字节一样），**类型标注没了**。要保类型得升 arrow-rs。

## 八 · 相关

- 词表与来历：<https://github.com/sumimi-dev/mneme/issues/320>
- 主人开的那四条（页脚多大 · 一次查找读多少 · 每行组的统计 · 再写一遍比大小）：
  <https://github.com/sumimi-dev/parquet-cli/issues/1>
