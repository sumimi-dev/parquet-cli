# 实验 09 · 验数（两个 writer 写出来的值一样吗）

量什么：**更小的那一份，是不是同一批数据？** 写坏了、类型变了、有一列被静默丢掉 ——
这些都不会让文件变小这件事暴露出来。**小不等于对**，所以这一格是那一问的另一半。

```sql
-- 两份文件各跑一遍，结果要一样
SELECT count(*), sum(hash(city)), sum(hash(user_agent)),
       sum(octet_length(session_id)), min(created_at), max(created_at)
FROM read_parquet('ours.parquet');
```

**用 pqt + Lua 怎么做**：**逐行比**（比散列更直接：散列要 SQL，这是 pqt 自己的事）。
`pqt.rows` 按批给行，两边对着走，一行一行比列的值；**第一个不一样的��报出来**。
（这是 SQL 不方便做的一格 —— 它要一个引擎，而这里只要两个读文件的迭代器。）

	pqt script lab/09-verify.luau

## 量出来的数

条件：同一批 20,000 行，两份文件写法不同（v2 + delta 对 snappy）⇒
**2,897 字节对 90,144 字节** ⇒ 逐行逐列比：**20,000 行全一样**。

⇒ **小不等于对** ⇒ 任何「我们更小」的结论都要配一个这样的验数。
