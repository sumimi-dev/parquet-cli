---
name: parquet-cli
description: 用 pqt 看 Parquet 文件 —— 每列占多少字节、一次查找要读多少、这份文件该怎么写才更划算。什么时候用：有人问「这个 parquet 文件多大 / 为什么读它这么贵 / 怎么写才省」的时候；或者要量一组 parquet 文件之间的差别。
---

# pqt：看 Parquet 文件

`pqt` 是一个 Parquet 的命令行工具。两个方向：**文件多小**（compact）与
**取得多省**（scanning）—— 这两个方向互相拉扯，pqt 的活是把取舍量出来。

## 装

```sh
cargo install parquet-cli     # 命令叫 pqt
```

## 先看这三样

```sh
pqt info file.parquet --lookup-cost   # 页脚多大 · 一次查找读多少 · 行组怎么分
pqt columns file.parquet              # 每一列的值数、空值、上下界、字节
pqt advise file.parquet              # 该改什么（类型宽不宽、字典值不值、行组太小…）
```

`pqt info --lookup-cost` 答的是「取一次要多少字节」：

```
  the footer      25830 bytes (every reader pays this first)
  one row group   99572 bytes (average), 102166 bytes (largest)
  ⇒ typical       125402 bytes, worst 127996 bytes
  rows per group  10000 (average), 7840 to 10240 (not even)
```

**行组大小不均匀（`not even`）通常意味着剪枝用不上**：行组的 min/max 不相交，
读的人就没法跳过任何一个行组。

## 几组文件之间比

```sh
pqt compare shards/            # 目录会往下走（site/week=…/table.parquet 那种形状）
```

它会报：**少了列** · **多了列** · **类型变了**（这三个是 error）· 某一列的字节涨了两倍以上。
一个 glob 里的片必须 schema 完全一致，而跑偏的方式是**阴的**：多一列 ⇒ 那一列的值被静默丢掉。
所以这个命令是那个静默失败的前哨。

## 再写一遍，比大小

```sh
pqt bench file.parquet --with "compression=zstd" --with "compression_level=19"
pqt bench file.parquet --sweep          # 一次只动一个旋钮
pqt bench file.parquet --out other.parquet   # 把重写出来的那一份留下来
```

**设置的名字是 DuckDB 的**（`COPY ... TO` 的那些选项），短写法也认（`zstd:19`）：
`compression` `compression_level` `row_group_size` `row_group_size_bytes`
`data_page_size_limit` `dictionary_size_limit` `write_bloom_filter`
`bloom_filter_false_positive_ratio` `write_page_index` `parquet_version` `kv_metadata`。
按列给：`dictionary.id=off`。

我们自己的一个：**`dictionary_compression_ratio_threshold`** —— 一列的不同值超过行数的
这个比例，字典就不划算（值不重复 ⇒ 字典白占地方还多一次索引），就不给它上字典。
这一条常常就是「我们写的比 DuckDB 大的」的全部原因。

## 脚本（Luau）

命令行的每个能力都在脚本里，词表也是 DuckDB 的：

```sh
pqt script experiment.luau
```

```lua
local facts = pqt.info("events.parquet")
local cost = pqt.lookup_cost("events.parquet")
local columns = pqt.columns("events.parquet", true)     -- true = 读数据
local advice = pqt.advise("events.parquet", false, 1)  -- 第三个 = 常量对照几列
local bench = pqt.bench("events.parquet", { compression = "zstd", compression_level = 19 })
local options = pqt.options()                          -- 我们认哪些设置
```

`examples/` 里有三个可以直接改着跑的脚本：
`compact-vs-scannable.luau`（compact 与 scanning 的取舍）·
`where-do-the-bytes-go.luau`（钱花在哪）· `tune-it.luau`（调写法，比大小）。

## 注意

- `--json` 让每条命令输出一个对象（给程序读）；默认是给人看的表。
- `pqt validate` 检查文件本身（行数对不对、列块有没有重叠），不通过时退出码 1。
- 大文件上 `--scan` 与 `--contrast` 都要读数据，慢；不需要就别开。
