# 实验 04 · 形状与编码（同样的字节，摆法不同 ⇒ 差多少）

量什么：**值的局部性值多少**（v1 的 PLAIN 对 v2 的 delta），以及
**byte-stream-split 值不值**（zstd 底下它是亏的 —— 它把浮点的字节拆成流，
而那正是 zstd 喜欢跨着值做的事）。

**原来的做法**：`lab/python/shapes.py` —— 造几种形状的 CSV（顺序的 id · 打乱的 id · 稀疏的时间戳），再让两个 writer 各读 CSV 各写一份，然后比字节。

**用 pqt + Lua 怎么做**：造行是 Lua 的事（`pqt.write` 直接吃一张表），
DuckDB 那一边走 CSV（它的 COPY 从 CSV 读）。**每种形状只动一个变量**。

	pqt script lab/04-shapes.luau

## 量出来的数

条件：200,000 行 5 列（含一列随机的 double）· zstd 级别 3 · 行组 100,000 行。

| | 字节 |
|---|---:|
| v2，浮点列 plain | 1,505,040 |
| v2，浮点列 BYTE_STREAM_SPLIT | 2,092,729 |
| | **+39.0%** |

DuckDB 的 writer 在 v2 里默认给浮点列上 BYTE_STREAM_SPLIT：同一批数据
**v1 1,915,298 → v2 2,107,554（+10.0%）**。

⇒ **在 zstd 底下它是亏的**（它把浮点的字节拆成流，而那正是 zstd 喜欢跨着值做的事）。
⇒ 但**浮点列全空时它不花钱**，那时整数列上的 delta 反而赢（DuckDB 的 v2 小 0.3%）⇒
**这句话要带条件才成立**。
