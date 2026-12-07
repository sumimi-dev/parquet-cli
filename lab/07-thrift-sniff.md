# 实验 07 · 从字节认出 thrift（那 1.81 MB 到底是什么）

量什么：**文件里有一段没人告诉你的字节，它是什么？**
2026-12-07 的那一段：DuckDB 写的文件，数据与页脚之间有 1,812,057 字节，
pyarrow 说「没有页索引」，源码里也没有写页索引的代码 ⇒ 只能去看那些字节。

**原来的做法**：`lab/python/rawpage.py` —— 把数据与页脚之间那段字节倒出来，按 thrift compact protocol 认结构 —— 认出那是 BloomFilterHeader。

**用 pqt + Lua 怎么做：不必猜了。** arrow-rs 直接知道每个列块的 bloom filter 在哪儿、
多长 ⇒ **pqt 现在自己报得出**：`pqt info` 的 `bloom_filter_bytes` 与 `bloom_filter_count`。
（数出来 DuckDB 那份是 598 个、共 1,812,057 字节；我们那份 1,475 个、共 11,836,137 字节。）

**这一格在 pqt 里的样子**：把「那一段是什么」问出来，而不是去猜字节。

	pqt script lab/07-thrift-sniff.luau

## 量出来的数

条件：真数据（DuckDB v2 级别 19 写的那份）。

- 数据与页脚之间有 **1,812,057 字节**，pyarrow 说「没有页索引」，源码里也没有写页索引的代码；
- 认出那是 **598 个 bloom filter**（每个 32,785 字节）—— 靠 thrift compact protocol 解出来的：
  字段 1 是 `numBytes`（zigzag），后面跟着算法、压缩方式与散列。

⇒ 现在不必猜了：`pqt info` 直接报 `bloom_filter_bytes` 与 `bloom_filter_count` ✓
⇒ **598 对我们的 1,475** ⇒ 差的是写多少个（DuckDB 会放弃那些不该写的列）。
