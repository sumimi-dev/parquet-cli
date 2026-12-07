# 实验 05 · 矩阵（版本 × 编码 × 页行数 × bloom filter）

量什么：把几个旋钮摆成一张矩阵，每一格写一遍报字节。
**每一格只动一两个旋钮**（相对基线），所以差多少就是那个旋钮的功劳。

**原来的做法**：`lab/python/final.py` —— for 每个设定调一次 `pqt bench` 与 DuckDB 的 `COPY`，把结果收成一张表。

**用 pqt + Lua 怎么做**：`pqt.write` 写每一格（DuckDB 那一边用 `dudb sql`），
Lua 把格子排成表。**同一批行、同一个行组大小**。

	pqt script lab/05-matrix.luau

## 量出来的数

条件：20,000 行 · 行组 2,000 行 · zstd 级别 1（基线那一格是 v1）。

| 写法 | 字节 | 相对基线 |
|---|---:|---:|
| 我们 v1（基线） | 30,417 | — |
| 我们 v1 + bloom filter | 52,195 | +71.6% |
| 我们 v2 | 8,970 | −70.5% |
| 我们 v2 + delta（只给整数列） | 8,970 | −70.5% |
| 我们 v2 + 无页索引 | 6,481 | −78.7% |

⇒ 每一格相对基线只动一两个旋钮 ⇒ **差多少就是那个旋钮的功劳**。
⇒ 有一格**写不了**：byte-stream-split 用在字符串列上 ⇒ 工具会明说
（`encoding byte-stream-split does not fit the column note (Bytes)`）而不是写到一半崩。
