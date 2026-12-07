--[[
实验 11 · 点查要读多少字节（读者那一侧的账）
=============================================

量什么：**一个读者为了回答一个谓词，要读多少字节**。
`pqt.prune` 说的是「文件自己说的」（按统计能跳过几个行组）；
这一格是另一笔账：**读数据之前先付多少（页脚、页索引）+ 可能命中的那些行组多少字节**。

这一格以前做不出来（要一个真去读的 reader）⇒ 现在 `pqt.lookup` 直接算：
它按行组的 min/max 判断哪些行组可能有命中（有列索引时还能按**页**判），
再把那些列块的字节加起来 —— **读者真的要去取的那些字节**。

**原来的做法**：在引擎里跑一次带谓词的查询，看它读了多少（IO 计数），
或者按页索引自己算一遍（Python 里读元数据 + 列索引 + offset index）。

```python
# 外面算的版本：读元数据，按行组统计挑出可能有命中的，再加字节
md = pq.ParquetFile(path).metadata
fixed = md.serialized_size            # 页脚
data = 0
for i in range(md.num_row_groups):
    rg = md.row_group(i)
    stats = rg.column(0).statistics
    if stats.min <= value <= stats.max:      # 可能有命中
        data += sum(rg.column(j).total_compressed_size for j in range(rg.num_columns))
print("读", fixed + data, "字节")
```

**用 pqt + Lua 怎么做**：一行 `pqt.lookup` ✓。

	pqt script lab/11-lookup-bytes.luau
]]

local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local directory = (os.getenv("TMPDIR") or "/tmp") .. "/pqt-lab"
os.mkdir(directory)

local f = loadstring(io.read(here .. "/../test/fixture.luau"), here .. "/../test/fixture.luau")()
local condition = { column = "id", op = ">", value = f.params.rows - 1000 }

--- 一个文件，点查要读多少字节。
local function cost(label, path)
	local facts = pqt.lookup(path, condition)
	print(string.format(
		"%-22s 先付 %6d  行组 %d/%d  读 %7d  合计 %7d 字节",
		label, facts.fixed_bytes, facts.row_groups_read, facts.row_groups_total,
		facts.row_group_bytes, facts.bytes_read))
	if facts.pages_read then
		print(string.format(
			"%-22s 页一级：%d/%d 页可能要读 ⇒ %d 字节，%d 行",
			"", facts.pages_read, facts.pages_total, facts.page_bytes, facts.rows_read))
	end
	return facts
end

-- 排过序的：行组的区间互不相交 ⇒ 谓词只能命中一个行组
local sorted_path = directory .. "/lookup-sorted.parquet"
pqt.write(sorted_path, f.rows("sorted"), {
	compression = "zstd",
	row_group_size = f.params.row_group_size,
})

-- 打乱的：每个行组的区间都很大 ⇒ 全部行组都得读
local shuffled_path = directory .. "/lookup-shuffled.parquet"
pqt.write(shuffled_path, f.rows("shuffled"), {
	compression = "zstd",
	row_group_size = f.params.row_group_size,
})

print(string.format("点查：id > %d（%d 行，行组 %d 行）",
	condition.value, f.params.rows, f.params.row_group_size))
cost("排过序", sorted_path)
cost("打乱的", shuffled_path)

print("")
print("⇒ 排过序与打乱的差别，就是「排序」在取得那一侧的价值：")
print("   行组的区间互不相交 ⇒ 读者只碰一个行组；打乱了 ⇒ 每个行组都可能命中。")

print("")
print("另外两笔固定成本（读数据之前就得付）：")
for _, path in ipairs({ sorted_path, shuffled_path }) do
	local facts = pqt.info(path)
	print(string.format("  %-14s 页脚 %6d  页索引 %6d  bloom filter %6d 字节",
		path:match("([^/]+)$") or path, facts.metadata_bytes, facts.page_index_bytes,
		facts.bloom_filter_bytes))
end
